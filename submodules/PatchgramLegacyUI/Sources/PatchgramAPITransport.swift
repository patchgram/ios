import Foundation
import Network
import TelegramCore

/// A resumable, cancellable API request. Cancellation completes the callback once.
public final class PatchgramAPIDataTask {
    private let start: () -> Void
    private let stop: () -> Void

    fileprivate init(start: @escaping () -> Void, stop: @escaping () -> Void) {
        self.start = start
        self.stop = stop
    }

    public func resume() { self.start() }
    public func cancel() { self.stop() }
}

/// Preserves the HTTP API contract over a shared WSS connection when HTTPS is unavailable.
/// Only health probes race. Once submitted, a write is never replayed on another route.
public final class PatchgramAPITransport {
    private enum Route: Hashable { case https, webSocket }
    private enum Phase { case suspended, queued, selecting, https, webSocket, finished }
    private final class Operation {
        let id = UUID().uuidString.lowercased()
        let request: URLRequest
        var completion: ((Data?, URLResponse?, Error?) -> Void)?
        var phase: Phase = .suspended
        var attempted = Set<Route>()
        var candidates = Set<Route>()
        var failedCandidates = Set<Route>()
        var httpTask: URLSessionDataTask?
        var httpDeadline: DispatchWorkItem?
        var deadline: DispatchWorkItem?
        var expiresAt: DispatchTime = .now()
        var selectionDeadline: DispatchWorkItem?
        var preferenceGrace: DispatchWorkItem?
        var waitingForPreferredWebSocket = false
        var heldHTTPReady = false
        var alternateStart: DispatchWorkItem?

        init(request: URLRequest, completion: @escaping (Data?, URLResponse?, Error?) -> Void) {
            self.request = request
            self.completion = completion
        }
    }

    private struct Ready: Decodable { let v: Int; let type: String }
    private struct Reply: Decodable {
        let v: Int
        let id: String
        let status: Int
        let headers: [String: String]
        let body: String
    }

    private static let maxBody = 256 * 1024
    private static let maxResponse = 8 * 1024 * 1024
    private let queue = DispatchQueue(label: "Patchgram.APITransport")
    private let callbacks = DispatchQueue(label: "Patchgram.APITransport.Callbacks")
    private let origin: URL
    private let session: URLSession
    private let headers: [String: String]
    private let directSocketFactory: ((URLRequest, DispatchQueue) -> PatchgramAPIWebSocketConnection?)?
    private var monitor: NWPathMonitor?
    private var lastNetworkPath: NWPath?
    private var invalidated = false
    private var resetting = false
    private var preferWebSocket = false
    private var preferredRoute: Route?
    private var httpHealthyUntil = Date.distantPast
    private var socketRetryAfter = Date.distantPast
    private var operations: [String: Operation] = [:]
    private var pending: [Operation] = []
    private var activeCount = 0
    private var httpProbe: URLSessionDataTask?
    private var httpProbeGeneration: UUID?
    private var httpProbeDeadline: DispatchWorkItem?
    private var httpWaiters: [String: (Bool) -> Void] = [:]
    private var socket: PatchgramAPIWebSocketConnection?
    private var directSocket: PatchgramAPIWebSocketConnection?
    private var socketRequest: URLRequest?
    private var directSocketAttempted = false
    private var directSocketStart: DispatchWorkItem?
    private var socketReady = false
    // Submitted work remains on the server after local cancellation. Retain its permit until
    // its reply or socket teardown; otherwise a replacement could exceed server concurrency.
    private var socketRequestIds = Set<String>()
    private var socketRequestCount = 0
    private var socketDeadline: DispatchWorkItem?
    private var socketIdle: DispatchWorkItem?
    private var socketWaiters: [String: (Bool) -> Void] = [:]

    /// DEBUG diagnostics stay in the app sandbox; two 32 KiB files bound total storage to 64 KiB.
    /// Call only from `queue`, and pass fixed labels, generated ids, counts and redacted errors.
    private func diagnostic(_ message: @autoclosure () -> String) {
        #if DEBUG
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let current = directory.appendingPathComponent("patchgram-api-transport.log")
        let rotated = directory.appendingPathComponent("patchgram-api-transport.log.1")
        let limit = 32 * 1024
        let line = String(format: "%.3f %@\n", Date().timeIntervalSince1970, message())
        let data = Data(line.utf8.prefix(1024))
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let currentSize = (try? manager.attributesOfItem(atPath: current.path)[.size] as? NSNumber)?.intValue ?? 0
            let rotatedSize = (try? manager.attributesOfItem(atPath: rotated.path)[.size] as? NSNumber)?.intValue ?? 0
            if rotatedSize > limit { try manager.removeItem(at: rotated) }
            if currentSize + data.count > limit {
                if manager.fileExists(atPath: rotated.path) { try manager.removeItem(at: rotated) }
                if currentSize <= limit {
                    try manager.moveItem(at: current, to: rotated)
                } else {
                    try manager.removeItem(at: current)
                }
            }
            if !manager.fileExists(atPath: current.path) {
                guard manager.createFile(atPath: current.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
            }
            let file = try FileHandle(forWritingTo: current)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: data)
        } catch {
            // Diagnostic I/O must never affect a request's result.
        }
        #endif
    }

    private static func diagnosticError(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "error=none" }
        var current: NSError? = error
        var parts: [String] = []
        for _ in 0 ..< 3 {
            guard let value = current else { break }
            let domain = String(value.domain.prefix(96).map { character in
                character.isASCII && (character.isLetter || character.isNumber || ".-_".contains(character)) ? character : "_"
            })
            var part = "\(domain):\(value.code)"
            if let stream = value.userInfo["_kCFStreamErrorCodeKey"] as? NSNumber { part += "/stream=\(stream.intValue)" }
            parts.append(part)
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return "error=\(parts.joined(separator: ">"))"
    }

    init(origin: URL, session: URLSession, headers: [String: String], monitorNetwork: Bool = true, directSocketFactory: ((URLRequest, DispatchQueue) -> PatchgramAPIWebSocketConnection?)? = nil) {
        self.origin = origin
        self.session = session
        self.headers = headers
        self.directSocketFactory = directSocketFactory
        #if DEBUG
        self.queue.async {
            self.diagnostic("init host=\(self.origin.host ?? "none") monitor=\(monitorNetwork)")
        }
        #endif
        if monitorNetwork {
            let monitor = NWPathMonitor()
            self.monitor = monitor
            monitor.pathUpdateHandler = { [weak self] path in
                self?.networkPathDidChange(path)
            }
            monitor.start(queue: self.queue)
        }
    }

    deinit {
        self.monitor?.cancel()
        self.httpProbe?.cancel()
        self.socket?.cancel(with: .goingAway, reason: nil)
        self.directSocket?.cancel(with: .goingAway, reason: nil)
    }

    /// Prefer WSS while the user has enabled Telegram's WebSocket proxy mode.
    public func setPreferWebSocket(_ enabled: Bool) {
        self.queue.async {
            self.diagnostic("preferWS enabled=\(enabled)")
            guard self.preferWebSocket != enabled else { return }
            self.preferWebSocket = enabled
            self.preferredRoute = nil
            self.socketRetryAfter = .distantPast
        }
    }

    public func networkDidChange() {
        self.queue.async { self.resetNetwork() }
    }

    func networkPathDidChange(_ path: NWPath) {
        self.queue.async {
            guard !self.invalidated else { return }
            let previous = self.lastNetworkPath
            // NWPath equality includes route identity; interface/status summaries cannot
            // distinguish two networks. Duplicate monitor notifications must not cancel work.
            if let previous, previous == path {
                self.diagnostic("network-path unchanged=true")
                return
            }
            self.lastNetworkPath = path
            self.diagnostic("network-path status=\(path.status) interfaces=\(path.availableInterfaces.filter { path.usesInterfaceType($0.type) }.map { "\($0.type):\($0.index)" }.sorted().joined(separator: ",")) ipv4=\(path.supportsIPv4) ipv6=\(path.supportsIPv6) dns=\(path.supportsDNS) expensive=\(path.isExpensive) constrained=\(path.isConstrained)")
            if previous != nil {
                self.resetNetwork()
            }
        }
    }

    public func invalidate() {
        self.queue.async {
            self.invalidated = true
            self.monitor?.cancel()
            for operation in Array(self.operations.values) {
                self.finish(operation, error: URLError(.cancelled))
            }
            self.closeSocket()
            self.cancelHTTPProbe()
        }
    }

    public func dataTask(with request: URLRequest, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> PatchgramAPIDataTask {
        let operation = Operation(request: request, completion: completionHandler)
        return PatchgramAPIDataTask(start: {
            self.queue.async { self.start(operation) }
        }, stop: {
            self.queue.async { self.finish(operation, error: URLError(.cancelled)) }
        })
    }

    private func start(_ operation: Operation) {
        guard operation.phase == .suspended else { return }
        guard !self.invalidated else {
            self.finish(operation, error: URLError(.cancelled)); return
        }
        guard self.operations.count < 128 else {
            self.finish(operation, error: URLError(.resourceUnavailable)); return
        }
        if self.isAPI(operation.request), (operation.request.httpBody?.count ?? 0) > Self.maxBody {
            self.finish(operation, error: URLError(.dataLengthExceedsMaximum)); return
        }
        self.operations[operation.id] = operation
        operation.phase = .queued
        let timeout = DispatchWorkItem { [weak self, weak operation] in
            guard let self, let operation else { return }
            self.finish(operation, error: URLError(.timedOut))
        }
        operation.deadline = timeout
        operation.expiresAt = .now() + min(60, max(1, operation.request.timeoutInterval))
        self.queue.asyncAfter(deadline: operation.expiresAt, execute: timeout)
        self.pending.append(operation)
        self.pump()
    }

    private func isAPI(_ request: URLRequest) -> Bool {
        guard let url = request.url, url.scheme == self.origin.scheme, url.host == self.origin.host,
              url.port == self.origin.port, url.user == nil, url.password == nil, url.fragment == nil,
              !url.path.hasPrefix(PatchgramConst.API.transportPrefix),
              !url.path.hasPrefix(PatchgramConst.API.reviewPrefix), request.httpBodyStream == nil else { return false }
        let method = request.httpMethod ?? "GET"
        if URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath == PatchgramConst.API.feedSnapshotSuffix {
            return method == "GET"
        }
        return url.path.hasPrefix("/v1/") && ["GET", "HEAD", "POST"].contains(method)
    }

    private func pump() {
        guard !self.invalidated && !self.resetting else { return }
        while self.activeCount + self.socketRequestIds.filter({ self.operations[$0] == nil }).count < 4, !self.pending.isEmpty {
            if self.socketRequestCount >= 1000 && !self.socketRequestIds.isEmpty { break }
            let operation = self.pending.removeFirst()
            guard operation.phase == .queued else { continue }
            self.activeCount += 1
            operation.phase = .selecting
            if self.isAPI(operation.request) {
                self.selectRoute(operation)
            } else {
                self.submit(operation, route: .https)
            }
        }
    }

    private func selectRoute(_ operation: Operation) {
        operation.candidates = Set([Route.https, .webSocket]).subtracting(operation.attempted)
        operation.failedCandidates.removeAll()
        guard !operation.candidates.isEmpty else {
            self.finish(operation, error: URLError(.cannotConnectToHost)); return
        }
        let initial: Route
        if operation.candidates.count == 1 {
            initial = operation.candidates.first!
        } else if self.socketRetryAfter > Date() {
            initial = .https
        } else {
            initial = self.preferWebSocket ? .webSocket : (self.preferredRoute ?? .https)
        }
        operation.heldHTTPReady = false
        operation.waitingForPreferredWebSocket = self.preferWebSocket && initial == .webSocket && operation.candidates.count == 2
        self.diagnostic("select id=\(operation.id.prefix(8)) initial=\(initial) preferWS=\(self.preferWebSocket) wsBackoff=\(self.socketRetryAfter > Date()) attempts=\(operation.attempted.count)")
        let deadline = DispatchWorkItem { [weak self, weak operation] in
            guard let self, let operation, operation.phase == .selecting else { return }
            if operation.heldHTTPReady {
                self.submit(operation, route: .https)
            } else {
                self.finish(operation, error: URLError(.timedOut))
            }
        }
        operation.selectionDeadline = deadline
        self.queue.asyncAfter(deadline: .now() + 6, execute: deadline)
        if operation.waitingForPreferredWebSocket {
            let now = DispatchTime.now().uptimeNanoseconds
            let remaining = operation.expiresAt.uptimeNanoseconds > now ? Double(operation.expiresAt.uptimeNanoseconds - now) / 1_000_000_000 : 0
            let grace = DispatchWorkItem { [weak self, weak operation] in
                guard let self, let operation, operation.phase == .selecting else { return }
                operation.waitingForPreferredWebSocket = false
                self.diagnostic("preference-grace id=\(operation.id.prefix(8)) httpReady=\(operation.heldHTTPReady)")
                if operation.heldHTTPReady { self.submit(operation, route: .https) }
            }
            operation.preferenceGrace = grace
            // Probe HTTPS concurrently, but let the preferred WSS handshake finish first. Expiry
            // releases an available HTTPS route; it does not fail probes that are still running.
            self.queue.asyncAfter(deadline: .now() + min(6, remaining / 2), execute: grace)
        }
        let alternate = DispatchWorkItem { [weak self, weak operation] in
            guard let self, let operation, operation.phase == .selecting else { return }
            self.tryRoute(operation, route: initial == .https ? .webSocket : .https)
        }
        operation.alternateStart = alternate
        self.queue.asyncAfter(deadline: .now() + 0.75, execute: alternate)
        self.tryRoute(operation, route: initial)
    }

    private func tryRoute(_ operation: Operation, route: Route) {
        guard operation.phase == .selecting, operation.candidates.contains(route),
              !operation.failedCandidates.contains(route) else { return }
        let completed: (Bool) -> Void = { [weak self, weak operation] success in
            guard let self, let operation, operation.phase == .selecting else { return }
            if success {
                if route == .https {
                    operation.heldHTTPReady = true
                    if operation.waitingForPreferredWebSocket && !operation.failedCandidates.contains(.webSocket) {
                        self.diagnostic("hold-http id=\(operation.id.prefix(8))")
                        return
                    }
                }
                self.submit(operation, route: route)
            } else {
                operation.failedCandidates.insert(route)
                if route == .webSocket && operation.heldHTTPReady {
                    self.submit(operation, route: .https)
                } else if operation.failedCandidates == operation.candidates {
                    self.finish(operation, error: URLError(.cannotConnectToHost))
                } else {
                    self.tryRoute(operation, route: route == .https ? .webSocket : .https)
                }
            }
        }
        switch route {
        case .https: self.probeHTTP(id: operation.id, completion: completed)
        case .webSocket: self.connectSocket(id: operation.id, completion: completed)
        }
    }

    private func probeHTTP(id: String, completion: @escaping (Bool) -> Void) {
        if self.httpHealthyUntil > Date() { completion(true); return }
        self.httpWaiters[id] = completion
        guard self.httpProbe == nil else { return }
        self.diagnostic("http-health start")
        var request = URLRequest(url: self.origin.appendingPathComponent("healthz"))
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let generation = UUID()
        self.httpProbeGeneration = generation
        let task = self.session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                guard self.httpProbeGeneration == generation else { return }
                let health = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                self.diagnostic("http-health status=\((response as? HTTPURLResponse)?.statusCode ?? 0) bytes=\(data?.count ?? 0) ok=\(health?["ok"] as? Bool == true) \(Self.diagnosticError(error))")
                self.completeHTTPProbe(error == nil && (response as? HTTPURLResponse)?.statusCode == 200 && health?["ok"] as? Bool == true)
            }
        }
        self.httpProbe = task
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.httpProbeGeneration == generation else { return }
            self.diagnostic("http-health timeout \(Self.diagnosticError(URLError(.timedOut)))")
            self.completeHTTPProbe(false)
        }
        self.httpProbeDeadline = deadline
        self.queue.asyncAfter(deadline: .now() + 3, execute: deadline)
        task.resume()
    }

    private func completeHTTPProbe(_ success: Bool) {
        let waiters = self.httpWaiters.values.map { $0 }
        self.httpWaiters.removeAll()
        self.cancelHTTPProbe()
        if success { self.httpHealthyUntil = Date().addingTimeInterval(15) }
        for waiter in waiters { waiter(success) }
    }

    private func cancelHTTPProbe() {
        self.httpProbeGeneration = nil
        self.httpProbeDeadline?.cancel()
        self.httpProbeDeadline = nil
        self.httpProbe?.cancel()
        self.httpProbe = nil
    }

    private func connectSocket(id: String, completion: @escaping (Bool) -> Void) {
        if self.socketRequestCount >= 1000 && self.socketRequestIds.isEmpty { self.closeSocket() }
        self.socketIdle?.cancel()
        self.socketIdle = nil
        if self.socketReady { completion(true); return }
        guard self.socketRetryAfter <= Date() else { completion(false); return }
        self.socketWaiters[id] = completion
        guard self.socket == nil && self.directSocket == nil else { return }
        self.diagnostic("ws-connect host=\(self.origin.host ?? "none")")
        var components = URLComponents(url: self.origin, resolvingAgainstBaseURL: false)!
        components.scheme = "wss"
        components.path = PatchgramConst.API.transportSocketPath
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 6
        for (key, value) in self.headers { request.setValue(value, forHTTPHeaderField: key) }
        self.socketRequest = request
        self.directSocketAttempted = false
        let socket = self.session.webSocketTask(with: request)
        socket.maximumMessageSize = 12 * 1024 * 1024
        self.socket = socket
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, !self.socketReady, self.socket != nil || self.directSocket != nil else { return }
            self.failSocket(URLError(.timedOut))
        }
        self.socketDeadline = deadline
        self.queue.asyncAfter(deadline: .now() + 6, execute: deadline)
        socket.resume()
        self.receive(socket)
        if self.directSocketFactory != nil {
            let start = DispatchWorkItem { [weak self] in _ = self?.startDirectSocket() }
            self.directSocketStart = start
            self.queue.asyncAfter(deadline: .now() + 0.75, execute: start)
        }
    }

    @discardableResult
    private func startDirectSocket() -> Bool {
        guard !self.socketReady, !self.socketWaiters.isEmpty,
              !self.directSocketAttempted, let request = self.socketRequest,
              let factory = self.directSocketFactory else { return self.directSocket != nil }
        self.directSocketAttempted = true
        guard let socket = factory(request, self.queue) else { return false }
        self.diagnostic("ws-connect route=origin host=\(self.origin.host ?? "none")")
        socket.maximumMessageSize = 12 * 1024 * 1024
        self.directSocket = socket
        socket.resume()
        self.receive(socket)
        return true
    }

    private func candidateFailed(_ socket: PatchgramAPIWebSocketConnection, error: Error) {
        guard !self.socketReady else { self.failSocket(error); return }
        let isDirect = self.directSocket === socket
        self.diagnostic("ws-candidate-fail route=\(isDirect ? "origin" : "cloudflare") \(Self.diagnosticError(error))")
        if isDirect { self.directSocket = nil } else { self.socket = nil }
        socket.cancel(with: .goingAway, reason: nil)
        if !isDirect { _ = self.startDirectSocket() }
        if self.socket == nil && self.directSocket == nil { self.failSocket(error) }
    }

    private func receive(_ socket: PatchgramAPIWebSocketConnection) {
        socket.receive { [weak self, weak socket] result in
            guard let self, let socket else { return }
            self.queue.async {
                guard self.socket === socket || self.directSocket === socket else { return }
                switch result {
                case let .failure(error):
                    if socket.closeCode == .normalClosure && self.socketRequestIds.isEmpty && self.socketWaiters.isEmpty {
                        self.diagnostic("ws-idle-close status=\((socket.response as? HTTPURLResponse)?.statusCode ?? 0) close=\(socket.closeCode.rawValue) \(Self.diagnosticError(error))")
                        self.closeSocket()
                        self.socketRetryAfter = .distantPast
                    } else {
                        self.candidateFailed(socket, error: error)
                    }
                case let .success(message):
                    self.handle(message, from: socket)
                    if self.socket === socket || self.directSocket === socket { self.receive(socket) }
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message, from socket: PatchgramAPIWebSocketConnection) {
        guard case let .string(string) = message, let data = string.data(using: .utf8) else {
            self.candidateFailed(socket, error: URLError(.badServerResponse)); return
        }
        if !self.socketReady {
            guard let ready = try? JSONDecoder().decode(Ready.self, from: data), ready.v == 1, ready.type == "ready" else {
                self.candidateFailed(socket, error: URLError(.badServerResponse)); return
            }
            let isDirect = self.directSocket === socket
            let unused = isDirect ? self.socket : self.directSocket
            self.socket = socket
            self.directSocket = nil
            self.directSocketStart?.cancel()
            self.directSocketStart = nil
            self.socketRequest = nil
            unused?.cancel(with: .goingAway, reason: nil)
            self.socketReady = true
            self.diagnostic("ws-ready route=\(isDirect ? "origin" : "cloudflare") status=\((self.socket?.response as? HTTPURLResponse)?.statusCode ?? 0)")
            self.socketDeadline?.cancel()
            self.socketDeadline = nil
            let waiters = self.socketWaiters.values.map { $0 }
            self.socketWaiters.removeAll()
            for waiter in waiters { waiter(true) }
            self.scheduleIdleClose()
            return
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.v == 1,
              UUID(uuidString: reply.id) != nil, (200 ... 599).contains(reply.status), reply.headers.count <= 32,
              reply.headers.allSatisfy({ !$0.key.contains("\r") && !$0.key.contains("\n") && !$0.value.contains("\r") && !$0.value.contains("\n") }),
              reply.body.utf8.count <= ((Self.maxResponse + 2) / 3) * 4,
              let body = Data(base64Encoded: reply.body), body.count <= Self.maxResponse else {
            self.failSocket(URLError(.badServerResponse)); return
        }
        // A cancelled request can still finish on the server; its reply must not affect newer work.
        self.socketRequestIds.remove(reply.id)
        guard let operation = self.operations[reply.id], operation.phase == .webSocket,
              let url = operation.request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            self.scheduleIdleClose()
            self.pump()
            return
        }
        self.finish(operation, data: body, response: response)
    }

    private func submit(_ operation: Operation, route: Route) {
        guard operation.phase == .selecting else { return }
        operation.selectionDeadline?.cancel()
        operation.preferenceGrace?.cancel()
        operation.alternateStart?.cancel()
        self.httpWaiters.removeValue(forKey: operation.id)
        self.socketWaiters.removeValue(forKey: operation.id)
        operation.attempted.insert(route)
        self.preferredRoute = route
        self.diagnostic("submit id=\(operation.id.prefix(8)) route=\(route) bytes=\(operation.request.httpBody?.count ?? 0)")
        switch route {
        case .https:
            operation.phase = .https
            let task = self.session.dataTask(with: operation.request) { [weak self, weak operation] data, response, error in
                guard let self, let operation else { return }
                self.queue.async {
                    guard operation.phase == .https else { return }
                    operation.httpDeadline?.cancel()
                    operation.httpDeadline = nil
                    if let error {
                        self.transportFailed(operation, route: .https, error: error)
                    } else if self.isAPI(operation.request) && (data?.count ?? 0) > Self.maxResponse {
                        self.finish(operation, error: URLError(.dataLengthExceedsMaximum))
                    } else {
                        self.httpHealthyUntil = Date().addingTimeInterval(15)
                        self.finish(operation, data: data, response: response)
                    }
                }
            }
            operation.httpTask = task
            if self.isAPI(operation.request), ["GET", "HEAD"].contains(operation.request.httpMethod ?? "GET"), operation.attempted.count < 2 {
                // A small health response can succeed while a larger HTTPS response stalls.
                // Reserve time for an alternate read within the caller's total deadline.
                let deadline = DispatchWorkItem { [weak self, weak operation] in
                    guard let self, let operation, operation.phase == .https else { return }
                    // Keep a slow but usable HTTPS response alive when WSS is unavailable.
                    // This alternate probe is harmless; switch the read only after ready.
                    self.connectSocket(id: operation.id) { [weak self, weak operation] ready in
                        guard let self, let operation, operation.phase == .https, ready else { return }
                        operation.httpTask?.cancel()
                        operation.httpTask = nil
                        self.transportFailed(operation, route: .https, error: URLError(.timedOut))
                    }
                }
                operation.httpDeadline = deadline
                self.queue.asyncAfter(deadline: .now() + min(6, max(1, operation.request.timeoutInterval / 2)), execute: deadline)
            }
            task.resume()
        case .webSocket:
            guard let socket = self.socket, self.socketReady, let url = operation.request.url,
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                self.finish(operation, error: URLError(.networkConnectionLost)); return
            }
            let path = components.percentEncodedPath + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
            let payload: [String: Any] = ["v": 1, "id": operation.id, "method": operation.request.httpMethod ?? "GET",
                                          "path": path, "headers": operation.request.allHTTPHeaderFields ?? [:],
                                          "body": (operation.request.httpBody ?? Data()).base64EncodedString()]
            guard let data = try? JSONSerialization.data(withJSONObject: payload), data.count <= 512 * 1024,
                  let string = String(data: data, encoding: .utf8) else {
                self.finish(operation, error: URLError(.dataLengthExceedsMaximum)); return
            }
            operation.phase = .webSocket
            self.socketRequestIds.insert(operation.id)
            self.socketRequestCount += 1
            socket.send(.string(string)) { [weak self, weak socket] error in
                guard let self, let socket, let error else { return }
                self.queue.async {
                    guard self.socket === socket else { return }
                    self.failSocket(error)
                }
            }
        }
        self.stopUnusedProbes()
    }

    private func transportFailed(_ operation: Operation, route: Route, error: Error) {
        if route == .https { self.httpHealthyUntil = .distantPast }
        if self.preferredRoute == route { self.preferredRoute = nil }
        let method = operation.request.httpMethod ?? "GET"
        if self.isAPI(operation.request), ["GET", "HEAD"].contains(method), operation.attempted.count < 2 {
            operation.httpTask = nil
            operation.phase = .queued
            self.activeCount -= 1
            self.pending.append(operation)
            self.pump()
        } else {
            self.finish(operation, error: error)
        }
    }

    private func failSocket(_ error: Error) {
        self.diagnostic("ws-fail ready=\(self.socketReady) status=\((self.socket?.response as? HTTPURLResponse)?.statusCode ?? 0) close=\(self.socket?.closeCode.rawValue ?? -1) \(Self.diagnosticError(error))")
        self.socketRetryAfter = Date().addingTimeInterval(Double.random(in: 10 ... 25))
        if self.preferredRoute == .webSocket { self.preferredRoute = nil }
        let waiters = self.socketWaiters.values.map { $0 }
        self.socketWaiters.removeAll()
        let active = self.operations.values.filter { $0.phase == .webSocket }
        self.closeSocket()
        for waiter in waiters { waiter(false) }
        for operation in active where operation.phase == .webSocket {
            self.transportFailed(operation, route: .webSocket, error: error)
        }
    }

    private func closeSocket() {
        self.socketIdle?.cancel()
        self.socketIdle = nil
        self.socketDeadline?.cancel()
        self.socketDeadline = nil
        self.directSocketStart?.cancel()
        self.directSocketStart = nil
        self.socketRequest = nil
        self.directSocketAttempted = false
        let socket = self.socket
        let directSocket = self.directSocket
        self.socket = nil
        self.directSocket = nil
        self.socketReady = false
        self.socketRequestIds.removeAll()
        self.socketRequestCount = 0
        socket?.cancel(with: .goingAway, reason: nil)
        directSocket?.cancel(with: .goingAway, reason: nil)
    }

    private func scheduleIdleClose() {
        guard self.socketReady, self.socketWaiters.isEmpty, self.socketRequestIds.isEmpty else { return }
        self.socketIdle?.cancel()
        let idle = DispatchWorkItem { [weak self] in self?.closeSocket() }
        self.socketIdle = idle
        self.queue.asyncAfter(deadline: .now() + Double.random(in: 40 ... 50), execute: idle)
    }

    private func stopUnusedProbes() {
        if self.httpWaiters.isEmpty { self.cancelHTTPProbe() }
        if self.socketWaiters.isEmpty && !self.socketReady { self.closeSocket() }
        self.scheduleIdleClose()
    }

    private func resetNetwork() {
        guard !self.invalidated else { return }
        self.diagnostic("network-reset active=\(self.activeCount) queued=\(self.pending.count)")
        self.resetting = true
        self.preferredRoute = nil
        self.httpHealthyUntil = .distantPast
        self.socketRetryAfter = .distantPast
        self.httpWaiters.removeAll()
        self.socketWaiters.removeAll()
        self.cancelHTTPProbe()
        self.closeSocket()
        for operation in Array(self.operations.values) {
            if operation.phase == .selecting {
                operation.selectionDeadline?.cancel()
                operation.preferenceGrace?.cancel()
                operation.heldHTTPReady = false
                operation.waitingForPreferredWebSocket = false
                operation.alternateStart?.cancel()
                operation.phase = .queued
                self.activeCount -= 1
                self.pending.append(operation)
            } else if operation.phase == .webSocket {
                self.transportFailed(operation, route: .webSocket, error: URLError(.networkConnectionLost))
            }
        }
        self.resetting = false
        self.pump()
    }

    private func finish(_ operation: Operation, data: Data? = nil, response: URLResponse? = nil, error: Error? = nil) {
        guard operation.phase != .finished else { return }
        self.diagnostic("complete id=\(operation.id.prefix(8)) phase=\(operation.phase) status=\((response as? HTTPURLResponse)?.statusCode ?? 0) bytes=\(data?.count ?? 0) \(Self.diagnosticError(error))")
        if operation.phase == .selecting || operation.phase == .https || operation.phase == .webSocket { self.activeCount -= 1 }
        operation.phase = .finished
        self.operations.removeValue(forKey: operation.id)
        self.pending.removeAll { $0 === operation }
        self.httpWaiters.removeValue(forKey: operation.id)
        self.socketWaiters.removeValue(forKey: operation.id)
        operation.httpTask?.cancel()
        operation.httpTask = nil
        operation.httpDeadline?.cancel()
        operation.httpDeadline = nil
        operation.deadline?.cancel()
        operation.selectionDeadline?.cancel()
        operation.preferenceGrace?.cancel()
        operation.alternateStart?.cancel()
        let completion = operation.completion
        operation.completion = nil
        if let completion { self.callbacks.async { completion(data, response, error) } }
        self.stopUnusedProbes()
        self.pump()
    }
}
