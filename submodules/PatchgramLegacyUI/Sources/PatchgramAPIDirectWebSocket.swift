import Foundation
import Network
import Security

protocol PatchgramAPIWebSocketConnection: AnyObject {
    var response: URLResponse? { get }
    var closeCode: URLSessionWebSocketTask.CloseCode { get }
    var maximumMessageSize: Int { get set }
    func resume()
    @preconcurrency func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void)
    @preconcurrency func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

extension URLSessionWebSocketTask: PatchgramAPIWebSocketConnection {}

/// Connects to a supplied IP while keeping the request hostname in both TLS SNI and HTTP Host.
/// The caller's trust policy is mandatory and must enforce its configured certificate pins.
/// Network state and completions run on `queue`; a lock protects the three exposed properties.
final class PatchgramAPIDirectWebSocket: PatchgramAPIWebSocketConnection {
    private typealias ReceiveCompletion = @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void
    private typealias SendCompletion = @Sendable (Error?) -> Void
    private enum State { case suspended, connecting, ready, finished }
    private struct PendingSend {
        let id: UUID
        let data: Data
        let opcode: NWProtocolWebSocket.Opcode
        let completion: SendCompletion
        var started = false
    }
    private static let limit = 12 * 1024 * 1024
    // SecTrust evaluation can fetch certificates/revocation data. Keep the complete verifier off
    // transport queues so a slow trust decision cannot delay cancellation or request deadlines.
    private static let trustQueue = DispatchQueue(label: "Patchgram.APITransport.Trust", qos: .utility)
    private let request: URLRequest
    private let canonicalHost: String
    private let dialURL: URL
    private let handshakeHeaders: [(name: String, value: String)]
    private let queue: DispatchQueue
    private let verifyTrust: (SecTrust, String) -> Bool
    private let propertyLock = NSLock()
    private var responseValue: URLResponse?
    private var closeCodeValue: URLSessionWebSocketTask.CloseCode = .invalid
    private var messageLimit = PatchgramAPIDirectWebSocket.limit
    private var state: State = .suspended
    private var connection: NWConnection?
    private var deadline: DispatchWorkItem?
    private var terminalError: Error?
    private var receivers: [ReceiveCompletion] = []
    private var receiving = false
    private var replyingToPing = false
    private var fragments = Data()
    private var fragmentOpcode: NWProtocolWebSocket.Opcode?
    private var sends: [PendingSend] = []
    private var sendBytes = 0

    var response: URLResponse? {
        self.propertyLock.lock(); defer { self.propertyLock.unlock() }
        return self.responseValue
    }
    var closeCode: URLSessionWebSocketTask.CloseCode {
        self.propertyLock.lock(); defer { self.propertyLock.unlock() }
        return self.closeCodeValue
    }
    var maximumMessageSize: Int {
        get {
            self.propertyLock.lock(); defer { self.propertyLock.unlock() }
            return self.messageLimit
        }
        set {
            self.propertyLock.lock(); defer { self.propertyLock.unlock() }
            self.messageLimit = min(Self.limit, max(1, newValue))
        }
    }

    init?(request: URLRequest, address: String, queue: DispatchQueue, verifyTrust: @escaping (SecTrust, String) -> Bool) {
        guard let url = request.url, url.scheme == "wss", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              (request.httpMethod ?? "GET") == "GET", request.httpBody == nil, request.httpBodyStream == nil,
              IPv4Address(address) != nil || IPv6Address(address) != nil,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.percentEncodedPath.utf8.count + (components.percentEncodedQuery?.utf8.count ?? 0) <= 8192,
              (1 ... 65535).contains(url.port ?? 443) else { return nil }
        let canonicalAuthority = host + (url.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? "")
        components.host = address
        guard let dialURL = components.url else { return nil }
        var headers: [(name: String, value: String)] = []
        var headerBytes = 0
        let reserved: Set<String> = ["host", "connection", "upgrade", "content-length", "transfer-encoding"]
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            let lower = name.lowercased()
            if reserved.contains(lower) || lower.hasPrefix("sec-websocket-") { continue }
            guard !name.isEmpty, name.utf8.allSatisfy({ (33 ... 126).contains($0) && $0 != 58 }),
                  value.utf8.allSatisfy({ (32 ... 126).contains($0) || $0 == 9 }) else { return nil }
            headerBytes += name.utf8.count + value.utf8.count
            guard headers.count < 32, headerBytes <= 16 * 1024 else { return nil }
            headers.append((name: name, value: value))
        }
        // NWProtocolWebSocket replaces its default Host rather than appending a duplicate.
        headers.append((name: "Host", value: canonicalAuthority))
        self.request = request
        self.canonicalHost = host
        self.dialURL = dialURL
        self.handshakeHeaders = headers
        self.queue = queue
        self.verifyTrust = verifyTrust
    }

    deinit {
        self.deadline?.cancel()
        self.connection?.stateUpdateHandler = nil
        self.connection?.cancel()
        let receivers = self.receivers
        let sends = self.sends
        self.queue.async {
            for receiver in receivers { receiver(.failure(URLError(.cancelled))) }
            for send in sends { send.completion(URLError(.cancelled)) }
        }
    }

    func resume() {
        self.queue.async { [self] in
            guard self.state == .suspended else { return }
            self.state = .connecting
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, self.canonicalHost)
            let host = self.canonicalHost
            let verifyTrust = self.verifyTrust
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, protocolTrust, complete in
                let trust = sec_trust_copy_ref(protocolTrust).takeRetainedValue()
                SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
                guard verifyTrust(trust, host) else { complete(false); return }
                // Preserve hostname/system-chain validation even if the injected pin check only
                // compares keys. Test trust policies may explicitly install their fixture anchor.
                SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
                complete(SecTrustEvaluateWithError(trust, nil))
            }, Self.trustQueue)
            let websocket = NWProtocolWebSocket.Options()
            websocket.maximumMessageSize = self.maximumMessageSize
            websocket.autoReplyPing = false
            websocket.setAdditionalHeaders(self.handshakeHeaders)
            let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
            let connection = NWConnection(to: .url(self.dialURL), using: parameters)
            self.connection = connection
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard let self, let connection, self.connection === connection else { return }
                switch state {
                case .ready:
                    self.state = .ready
                    self.deadline?.cancel()
                    self.deadline = nil
                    let metadata = connection.metadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                    var fields: [String: String] = [:]
                    for (name, value) in metadata?.additionalServerHeaders ?? [] { fields[name] = value }
                    self.propertyLock.lock()
                    self.responseValue = HTTPURLResponse(url: self.request.url!, statusCode: 101, httpVersion: "HTTP/1.1", headerFields: fields)
                    self.propertyLock.unlock()
                    self.pumpSends()
                    self.pumpReceive()
                case let .failed(error): self.finish(error)
                case .cancelled: self.finish(URLError(.cancelled))
                default: break
                }
            }
            let deadline = DispatchWorkItem { [weak self] in
                guard let self, self.state == .connecting else { return }
                self.finish(URLError(.timedOut))
            }
            self.deadline = deadline
            self.queue.asyncAfter(deadline: .now() + min(10, max(1, self.request.timeoutInterval)), execute: deadline)
            connection.start(queue: self.queue)
        }
    }

    @preconcurrency func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void) {
        self.queue.async {
            guard self.state != .finished else { completionHandler(self.terminalError ?? URLError(.cancelled)); return }
            let data: Data
            let opcode: NWProtocolWebSocket.Opcode
            switch message {
            case let .string(text): data = Data(text.utf8); opcode = .text
            case let .data(bytes): data = bytes; opcode = .binary
            @unknown default: completionHandler(URLError(.unsupportedURL)); return
            }
            guard data.count <= self.maximumMessageSize else { completionHandler(URLError(.dataLengthExceedsMaximum)); return }
            guard self.sends.count < 8, self.sendBytes + data.count <= Self.limit else { completionHandler(URLError(.resourceUnavailable)); return }
            self.sendBytes += data.count
            self.sends.append(PendingSend(id: UUID(), data: data, opcode: opcode, completion: completionHandler))
            self.pumpSends()
        }
    }

    private func pumpSends() {
        guard self.state == .ready, let connection = self.connection else { return }
        for index in self.sends.indices where !self.sends[index].started {
            self.sends[index].started = true
            let send = self.sends[index]
            let context = NWConnection.ContentContext(identifier: send.id.uuidString, metadata: [NWProtocolWebSocket.Metadata(opcode: send.opcode)])
            connection.send(content: send.data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
                guard let self, let index = self.sends.firstIndex(where: { $0.id == send.id }) else { return }
                let completed = self.sends.remove(at: index)
                self.sendBytes -= completed.data.count
                completed.completion(error)
                if let error { self.finish(error) }
            })
        }
    }

    @preconcurrency func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        self.queue.async {
            guard self.state != .finished else { completionHandler(.failure(self.terminalError ?? URLError(.cancelled))); return }
            guard self.receivers.count < 8 else { completionHandler(.failure(URLError(.resourceUnavailable))); return }
            self.receivers.append(completionHandler)
            self.pumpReceive()
        }
    }

    private func pumpReceive() {
        guard self.state == .ready, !self.receiving, !self.replyingToPing, !self.receivers.isEmpty, let connection = self.connection else { return }
        self.receiving = true
        connection.receiveMessage { [weak self, weak connection] data, context, complete, error in
            guard let self, let connection, self.connection === connection else { return }
            self.receiving = false
            if let error { self.finish(error); return }
            guard let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata else {
                self.finish(URLError(.networkConnectionLost)); return
            }
            let bytes = data ?? Data()
            switch metadata.opcode {
            case .ping, .pong:
                guard complete, bytes.count <= 125 else { self.finish(URLError(.badServerResponse), code: .protocolError); return }
                if metadata.opcode == .ping {
                    self.replyingToPing = true
                    let context = NWConnection.ContentContext(identifier: "pong", metadata: [NWProtocolWebSocket.Metadata(opcode: .pong)])
                    connection.send(content: bytes, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self, weak connection] error in
                        guard let self, let connection, self.connection === connection else { return }
                        self.replyingToPing = false
                        if let error { self.finish(error) } else { self.pumpReceive() }
                    })
                    return
                }
            case .close:
                guard complete, bytes.count <= 125 else { self.finish(URLError(.badServerResponse), code: .protocolError); return }
                let code: UInt16
                switch metadata.closeCode {
                case let .protocolCode(value): code = value.rawValue
                case let .applicationCode(value), let .privateCode(value): code = value
                @unknown default: code = 1006
                }
                self.finish(URLError(.networkConnectionLost), code: URLSessionWebSocketTask.CloseCode(rawValue: Int(code)) ?? .abnormalClosure, closeFrame: Self.closeFrame(for: Int(code)))
                return
            case .text, .binary, .cont:
                guard bytes.count <= self.maximumMessageSize - self.fragments.count else { self.finish(URLError(.dataLengthExceedsMaximum), code: .messageTooBig); return }
                if metadata.opcode != .cont {
                    guard self.fragmentOpcode == nil else { self.finish(URLError(.badServerResponse), code: .protocolError); return }
                    self.fragmentOpcode = metadata.opcode
                } else if self.fragmentOpcode == nil {
                    self.finish(URLError(.badServerResponse), code: .protocolError); return
                }
                self.fragments.append(bytes)
                if complete {
                    let message: URLSessionWebSocketTask.Message
                    if self.fragmentOpcode == .text {
                        guard let text = String(data: self.fragments, encoding: .utf8) else { self.finish(URLError(.badServerResponse), code: .invalidFramePayloadData); return }
                        message = .string(text)
                    } else {
                        message = .data(self.fragments)
                    }
                    self.fragments = Data()
                    self.fragmentOpcode = nil
                    self.receivers.removeFirst()(.success(message))
                }
            @unknown default: self.finish(URLError(.badServerResponse)); return
            }
            self.pumpReceive()
        }
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        self.queue.async {
            let frame = Self.closeFrame(for: closeCode.rawValue)
            let reason = reason.flatMap { $0.count <= 123 && String(data: $0, encoding: .utf8) != nil ? $0 : nil }
            self.finish(URLError(.cancelled), code: closeCode, closeFrame: self.state == .ready ? frame : nil, reason: reason)
        }
    }

    private static func closeFrame(for rawValue: Int) -> NWProtocolWebSocket.CloseCode? {
        guard (1000 ... 4999).contains(rawValue), ![1004, 1005, 1006, 1015].contains(rawValue),
              rawValue <= 1014 || rawValue >= 3000 else { return nil }
        return try? NWProtocolWebSocket.CloseCode(rawValue: UInt16(rawValue))
    }

    private func finish(_ error: Error, code: URLSessionWebSocketTask.CloseCode = .abnormalClosure, closeFrame: NWProtocolWebSocket.CloseCode? = nil, reason: Data? = nil) {
        guard self.state != .finished else { return }
        self.state = .finished
        self.terminalError = error
        self.deadline?.cancel()
        self.deadline = nil
        self.propertyLock.lock()
        self.closeCodeValue = code
        self.propertyLock.unlock()
        let connection = self.connection
        self.connection = nil
        connection?.stateUpdateHandler = nil
        self.receiving = false
        self.replyingToPing = false
        self.fragments = Data()
        self.fragmentOpcode = nil
        let receivers = self.receivers
        let sends = self.sends
        self.receivers.removeAll()
        self.sends.removeAll()
        self.sendBytes = 0
        for receiver in receivers { receiver(.failure(error)) }
        for send in sends { send.completion(error) }
        if let connection, let closeFrame {
            let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
            metadata.closeCode = closeFrame
            connection.send(content: reason, contentContext: NWConnection.ContentContext(identifier: "close", metadata: [metadata]), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            self.queue.asyncAfter(deadline: .now() + 0.25) { connection.cancel() }
        } else {
            connection?.cancel()
        }
    }
}
