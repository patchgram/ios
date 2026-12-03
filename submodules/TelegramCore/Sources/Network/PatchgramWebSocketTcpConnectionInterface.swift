import Foundation
import Network
import Security

import MtProtoKit
import SwiftSignalKit

func patchgramWebSocketProxyLog(_ message: String) {
    Logger.shared.log("PatchgramWSProxy", message)
    print("[PatchgramWSProxy] \(message)")
}

// Cloudflare-fronted fallback domains (decoded from Flowseal/tg-ws-proxy's default set). When
// Telegram's own `kws{dc}.web.telegram.org` WebSocket endpoints are blocked, the client connects to
// `kws{dc}.<domain>` instead: Cloudflare's edge — which the censor does not block — routes the
// `/apiws` WebSocket to a Worker that relays it to Telegram DC {dc}. The `{dc}` subdomain tells the
// Worker which datacenter to reach. The MTProto payload stays end-to-end encrypted, so the relay
// only ever sees obfuscated transport bytes.
//
// The domain list is no longer hardcoded here: it lives in `PatchgramRuntime.wsProxyCloudflareDomains`
// (built-in defaults, overridable by the list fetched from the Patchgram backend), so dead domains can
// be swapped from the bot admin panel without shipping a new build.

// WebSocket transport behavior is adapted from Flowseal/tg-ws-proxy (MIT):
// /apiws binary framing, per-packet MTProto messages and direct TCP fallback.
@available(iOS 13.0, macOS 10.15, *)
final class PatchgramWebSocketTcpConnectionInterface: NSObject, MTTcpConnectionInterface, MTTcpConnectionInterfaceDelegate {
    private struct ConnectionArguments {
        let host: String
        let port: UInt16
        let interface: String?
        let timeout: TimeInterval
    }

    private struct WebSocketTarget {
        let datacenterId: Int
        let isMedia: Bool
    }

    // Cooldown on a *WebSocket host* that could not be established — never on the datacenter. A
    // datacenter address is not something that can be "bad": it is the destination, and taking it
    // out of the WebSocket path just sends the connection straight at the block it is there to get
    // around. See `connectionInterfaceDidDisconnectWithError`.
    private static let cooldownLock = NSLock()
    private static var cooldownUntil: [String: TimeInterval] = [:]

    // Per-DC memory of the last WebSocket host that connected. Tried first on the next connection so
    // reconnects don't repeatedly stall on the blocked Telegram endpoints before reaching a working
    // Cloudflare fallback.
    private static let preferredHostLock = NSLock()
    private static var preferredHostByDc: [Int: String] = [:]

    private weak var delegate: MTTcpConnectionInterfaceDelegate?
    private let delegateQueue: DispatchQueue
    private weak var context: MTContext?

    private var connectionArguments: ConnectionArguments?
    private var webSocketTarget: WebSocketTarget?
    private var webSocketHosts: [String] = []
    private var webSocketHostIndex = 0
    private var activeInterface: MTTcpConnectionInterface?
    private var isUsingWebSocket = false
    private var didConnect = false
    private var isDisconnected = false
    private var getLogPrefix: (() -> String)?
    private var usageCalculationInfo: MTNetworkUsageCalculationInfo?

    init(delegate: MTTcpConnectionInterfaceDelegate, delegateQueue: DispatchQueue, context: MTContext) {
        self.delegate = delegate
        self.delegateQueue = delegateQueue
        self.context = context
    }

    func setGetLogPrefix(_ getLogPrefix: (() -> String)?) {
        self.getLogPrefix = getLogPrefix
        self.activeInterface?.setGetLogPrefix(getLogPrefix)
    }

    func setUsageCalculationInfo(_ usageCalculationInfo: MTNetworkUsageCalculationInfo?) {
        self.usageCalculationInfo = usageCalculationInfo
        self.activeInterface?.setUsageCalculationInfo(usageCalculationInfo)
    }

    func connect(toHost inHost: String, onPort port: UInt16, viaInterface inInterface: String?, withTimeout timeout: TimeInterval, error errPtr: NSErrorPointer) -> Bool {
        let arguments = ConnectionArguments(host: inHost, port: port, interface: inInterface, timeout: timeout)
        self.connectionArguments = arguments

        if let target = self.resolveWebSocketTarget(host: inHost, port: port) {
            // Endpoints that just failed to come up are skipped, but their absence never demotes the
            // whole connection to direct TCP: as long as one endpoint is left, it is tried.
            let hosts = Self.webSocketHostList(datacenterId: target.datacenterId, isMedia: target.isMedia)
                .filter { !Self.isCoolingDown(host: $0) }
            if let firstHost = hosts.first {
                self.webSocketTarget = target
                self.webSocketHosts = hosts
                self.webSocketHostIndex = 0
                return self.connectWebSocket(host: firstHost, arguments: arguments, error: errPtr)
            }
        }
        return self.connectDirect(arguments: arguments, error: errPtr)
    }

    // Ordered list of WebSocket hosts to try for a datacenter: a previously-successful host first
    // (fast reconnects), then Telegram's own endpoints, then the Cloudflare-fronted fallbacks. The
    // fallback set is shuffled and capped so a fully-blocked network can't stall on every domain in one
    // connection attempt.
    private static func webSocketHostList(datacenterId: Int, isMedia: Bool) -> [String] {
        let dc = datacenterId == 203 ? 2 : datacenterId
        let telegramPrimary = isMedia ? "kws\(dc)-1.web.telegram.org" : "kws\(dc).web.telegram.org"
        let telegramAlternate = isMedia ? "kws\(dc).web.telegram.org" : "kws\(dc)-1.web.telegram.org"
        let telegramHosts = [telegramPrimary, telegramAlternate]
        let cloudflareHosts = PatchgramRuntime.wsProxyCloudflareDomains.shuffled().prefix(8).map { "kws\(dc).\($0)" }

        // With "Prefer Cloudflare" on, lead with the Cloudflare fallbacks (the blocked Telegram
        // endpoints are still kept as a last resort); otherwise keep Telegram's own endpoints first.
        let ordered = PatchgramRuntime.wsProxyPreferCloudflare
            ? cloudflareHosts + telegramHosts
            : telegramHosts + cloudflareHosts

        var hosts: [String] = []
        if let preferred = Self.preferredHost(dc: dc) {
            hosts.append(preferred)
        }
        for host in ordered where !hosts.contains(host) {
            hosts.append(host)
        }
        return hosts
    }

    func write(_ data: Data) {
        self.activeInterface?.write(data)
    }

    func readData(toLength length: UInt, withTimeout timeout: TimeInterval, tag: Int) {
        self.activeInterface?.readData(toLength: length, withTimeout: timeout, tag: tag)
    }

    func disconnect() {
        self.isDisconnected = true
        self.activeInterface?.disconnect()
    }

    func resetDelegate() {
        self.delegate = nil
        self.activeInterface?.resetDelegate()
    }

    func connectionInterfaceDidReadPartialData(ofLength partialLength: UInt, tag: Int) {
        self.delegate?.connectionInterfaceDidReadPartialData(ofLength: partialLength, tag: tag)
    }

    func connectionInterfaceDidRead(_ rawData: Data, withTag tag: Int, networkType: Int32) {
        self.delegate?.connectionInterfaceDidRead(rawData, withTag: tag, networkType: networkType)
    }

    func connectionInterfaceDidConnect() {
        self.didConnect = true
        if self.isUsingWebSocket, let target = self.webSocketTarget, self.webSocketHostIndex < self.webSocketHosts.count {
            let dc = target.datacenterId == 203 ? 2 : target.datacenterId
            let host = self.webSocketHosts[self.webSocketHostIndex]
            Self.setPreferredHost(dc: dc, host: host)
            patchgramWebSocketProxyLog("Connected via \(host)")
        }
        self.delegate?.connectionInterfaceDidConnect()
    }

    func connectionInterfaceDidDisconnectWithError(_ error: Error?) {
        guard !self.isDisconnected else {
            self.delegate?.connectionInterfaceDidDisconnectWithError(error)
            return
        }

        if self.isUsingWebSocket, !self.didConnect, let arguments = self.connectionArguments {
            // The endpoint never came up, so it is the endpoint that is penalised.
            let failedHost = self.webSocketHosts[self.webSocketHostIndex]
            Self.markCoolingDown(host: failedHost)
            Self.forgetPreferredHost(failedHost)

            self.activeInterface?.resetDelegate()
            var directError: NSError?
            let nextIndex = self.webSocketHostIndex + 1
            if nextIndex < self.webSocketHosts.count {
                let nextHost = self.webSocketHosts[nextIndex]
                self.webSocketHostIndex = nextIndex
                patchgramWebSocketProxyLog("WebSocket endpoint \(failedHost) failed, trying \(nextHost)")
                if !self.connectWebSocket(host: nextHost, arguments: arguments, error: &directError) {
                    if !self.connectDirect(arguments: arguments, error: &directError) {
                        self.delegate?.connectionInterfaceDidDisconnectWithError(directError ?? error)
                    }
                }
            } else {
                patchgramWebSocketProxyLog("All WebSocket endpoints failed, falling back to direct TCP")
                if !self.connectDirect(arguments: arguments, error: &directError) {
                    self.delegate?.connectionInterfaceDidDisconnectWithError(directError ?? error)
                }
            }
        } else {
            // An established connection ending is not a failure of anything: MTProto opens and
            // closes these constantly, and a media download is nothing but a burst of short-lived
            // connections. Penalising the endpoint here is what used to leave every media
            // datacenter permanently sidelined onto direct TCP — which on a network that needs the
            // proxy at all is exactly the traffic that never arrives.
            self.delegate?.connectionInterfaceDidDisconnectWithError(error)
        }
    }

    private func connectDirect(arguments: ConnectionArguments, error errPtr: NSErrorPointer) -> Bool {
        self.isUsingWebSocket = false
        let direct = NetworkFrameworkTcpConnectionInterface(delegate: self, delegateQueue: self.delegateQueue)
        self.activeInterface = direct
        direct.setGetLogPrefix(self.getLogPrefix)
        direct.setUsageCalculationInfo(self.usageCalculationInfo)
        return direct.connect(toHost: arguments.host, onPort: arguments.port, viaInterface: arguments.interface, withTimeout: arguments.timeout, error: errPtr)
    }

    private func connectWebSocket(host: String, arguments: ConnectionArguments, error errPtr: NSErrorPointer) -> Bool {
        self.isUsingWebSocket = true
        let webSocket = PatchgramWebSocketConnectionInterface(delegate: self, delegateQueue: self.delegateQueue, host: host)
        self.activeInterface = webSocket
        webSocket.setGetLogPrefix(self.getLogPrefix)
        webSocket.setUsageCalculationInfo(self.usageCalculationInfo)
        return webSocket.connect(toHost: arguments.host, onPort: arguments.port, viaInterface: arguments.interface, withTimeout: arguments.timeout, error: errPtr)
    }

    /// Which datacenter a connection is headed for, worked out from the address it was asked to
    /// reach. A match on both address and port wins over one on the address alone: the same IP can
    /// appear in more than one datacenter's address set, and relaying to the wrong datacenter gets
    /// the connection dropped as soon as MTProto presents an auth key the server does not know.
    private func resolveWebSocketTarget(host: String, port: UInt16) -> WebSocketTarget? {
        guard let context = self.context, context.apiEnvironment.socksProxySettings == nil else {
            return nil
        }

        var exactMatch: WebSocketTarget?
        var addressMatch: WebSocketTarget?
        context.enumerateAddressSets(forDatacenters: { datacenterId, addressSet, _ in
            guard exactMatch == nil else {
                return
            }
            for case let address as MTDatacenterAddress in addressSet.addressList {
                guard address.secret == nil, address.ip == host || address.host == host else {
                    continue
                }
                let target = WebSocketTarget(datacenterId: datacenterId, isMedia: address.preferForMedia)
                if address.port == port {
                    exactMatch = target
                    break
                } else if addressMatch == nil {
                    addressMatch = target
                }
            }
        })
        guard let result = exactMatch ?? addressMatch, (1 ... 5).contains(result.datacenterId) || result.datacenterId == 203 else {
            return nil
        }
        return result
    }

    private static func isCoolingDown(host: String) -> Bool {
        self.cooldownLock.lock()
        defer {
            self.cooldownLock.unlock()
        }
        if let until = self.cooldownUntil[host], until > CFAbsoluteTimeGetCurrent() {
            return true
        }
        self.cooldownUntil.removeValue(forKey: host)
        return false
    }

    private static func markCoolingDown(host: String) {
        self.cooldownLock.lock()
        self.cooldownUntil[host] = CFAbsoluteTimeGetCurrent() + 60.0
        self.cooldownLock.unlock()
    }

    private static func preferredHost(dc: Int) -> String? {
        self.preferredHostLock.lock()
        defer {
            self.preferredHostLock.unlock()
        }
        return self.preferredHostByDc[dc]
    }

    private static func setPreferredHost(dc: Int, host: String) {
        self.preferredHostLock.lock()
        self.preferredHostByDc[dc] = host
        self.preferredHostLock.unlock()
    }

    /// Drops a host that stopped working from every datacenter that had settled on it, so the next
    /// connection does not lead with an endpoint that is now in cooldown.
    private static func forgetPreferredHost(_ host: String) {
        self.preferredHostLock.lock()
        for (dc, preferred) in self.preferredHostByDc where preferred == host {
            self.preferredHostByDc.removeValue(forKey: dc)
        }
        self.preferredHostLock.unlock()
    }
}

private final class PatchgramAbridgedPacketSplitter {
    private let decryptor: MTAesCtr
    private var encryptedData = Data()
    private var decryptedData = Data()

    init?(handshake: Data) {
        guard handshake.count == 64 else {
            return nil
        }
        let key = handshake.subdata(in: 8 ..< 40)
        let iv = handshake.subdata(in: 40 ..< 56)
        guard let decryptor = key.withUnsafeBytes({ keyBytes in
            return iv.withUnsafeBytes { ivBytes in
                return MTAesCtr(key: keyBytes.baseAddress!, keyLength: 32, iv: ivBytes.baseAddress!, decrypt: false)
            }
        }) else {
            return nil
        }
        self.decryptor = decryptor

        let zeroData = Data(count: 64)
        var ignoredData = Data(count: 64)
        zeroData.withUnsafeBytes { inputBytes in
            ignoredData.withUnsafeMutableBytes { outputBytes in
                self.decryptor.encrypt(in: inputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), out: outputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), len: 64)
            }
        }
    }

    func append(_ data: Data) -> [Data] {
        guard !data.isEmpty else {
            return []
        }

        var decrypted = Data(count: data.count)
        data.withUnsafeBytes { inputBytes in
            decrypted.withUnsafeMutableBytes { outputBytes in
                self.decryptor.encrypt(in: inputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), out: outputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), len: data.count)
            }
        }
        self.encryptedData.append(data)
        self.decryptedData.append(decrypted)

        var result: [Data] = []
        while !self.decryptedData.isEmpty {
            let startIndex = self.decryptedData.startIndex
            let first = self.decryptedData[startIndex]
            let headerLength: Int
            let payloadLength: Int
            if first & 0x7f == 0x7f {
                guard self.decryptedData.count >= 4 else {
                    break
                }
                headerLength = 4
                payloadLength = Int(self.decryptedData[self.decryptedData.index(startIndex, offsetBy: 1)])
                    | (Int(self.decryptedData[self.decryptedData.index(startIndex, offsetBy: 2)]) << 8)
                    | (Int(self.decryptedData[self.decryptedData.index(startIndex, offsetBy: 3)]) << 16)
            } else {
                headerLength = 1
                payloadLength = Int(first & 0x7f)
            }

            let packetLength = headerLength + payloadLength * 4
            guard payloadLength > 0, self.encryptedData.count >= packetLength else {
                break
            }
            result.append(Data(self.encryptedData.prefix(packetLength)))
            self.encryptedData.removeFirst(packetLength)
            self.decryptedData.removeFirst(packetLength)
        }
        return result
    }
}

@available(iOS 13.0, macOS 10.15, *)
private final class PatchgramWebSocketConnectionInterface: NSObject, MTTcpConnectionInterface {
    private struct ReadRequest {
        let length: Int
        let tag: Int
        var data = Data()
    }

    private static let sharedQueue = DispatchQueue(label: "org.patchgram.webSocketProxy")

    private weak var delegate: MTTcpConnectionInterfaceDelegate?
    private let delegateQueue: DispatchQueue
    private let host: String

    private var connection: NWConnection?
    private var connectTimeoutWorkItem: DispatchWorkItem?
    private var reportedDisconnection = false
    private var currentInterfaceIsWifi = true

    private var usageCalculationInfo: MTNetworkUsageCalculationInfo?
    private var networkUsageManager: MTNetworkUsageManager?

    private var receivedData = Data()
    private var rawReceivedData = Data()
    private var readRequests: [ReadRequest] = []
    private var currentReadRequest: ReadRequest?
    private var handshakeData = Data()
    private var packetSplitter: PatchgramAbridgedPacketSplitter?
    private var webSocketKey: String?
    private var fragmentedOpcode: UInt8?
    private var fragmentedPayload = Data()

    init(delegate: MTTcpConnectionInterfaceDelegate, delegateQueue: DispatchQueue, host: String) {
        self.delegate = delegate
        self.delegateQueue = delegateQueue
        self.host = host
    }

    deinit {
        self.connectTimeoutWorkItem?.cancel()
        self.connection?.stateUpdateHandler = nil
        self.connection?.cancel()
    }

    func setGetLogPrefix(_ getLogPrefix: (() -> String)?) {
    }

    func setUsageCalculationInfo(_ usageCalculationInfo: MTNetworkUsageCalculationInfo?) {
        Self.sharedQueue.async { [weak self] in
            guard let self else {
                return
            }
            if self.usageCalculationInfo !== usageCalculationInfo {
                self.usageCalculationInfo = usageCalculationInfo
                if let usageCalculationInfo {
                    self.networkUsageManager = MTNetworkUsageManager(info: usageCalculationInfo)
                } else {
                    self.networkUsageManager = nil
                }
            }
        }
    }

    func connect(toHost inHost: String, onPort port: UInt16, viaInterface inInterface: String?, withTimeout timeout: TimeInterval, error errPtr: NSErrorPointer) -> Bool {
        Self.sharedQueue.async { [weak self] in
            self?.connect(timeout: timeout)
        }
        return true
    }

    func write(_ data: Data) {
        Self.sharedQueue.async { [weak self] in
            guard let self, let connection = self.connection else {
                return
            }

            var messages: [Data] = []
            if self.packetSplitter == nil {
                self.handshakeData.append(data)
                guard self.handshakeData.count >= 64 else {
                    return
                }
                let handshake = Data(self.handshakeData.prefix(64))
                self.handshakeData.removeFirst(64)
                guard let packetSplitter = PatchgramAbridgedPacketSplitter(handshake: handshake) else {
                    self.cancelWithError(nil)
                    return
                }
                self.packetSplitter = packetSplitter
                messages.append(handshake)
                if !self.handshakeData.isEmpty {
                    messages.append(contentsOf: packetSplitter.append(self.handshakeData))
                    self.handshakeData.removeAll(keepingCapacity: false)
                }
            } else if let packetSplitter = self.packetSplitter {
                messages = packetSplitter.append(data)
            }

            connection.batch {
                for message in messages {
                    self.sendWebSocketFrame(opcode: 0x2, payload: message)
                }
            }
            self.networkUsageManager?.addOutgoingBytes(UInt(data.count), interface: self.currentInterfaceIsWifi ? MTNetworkUsageManagerInterfaceOther : MTNetworkUsageManagerInterfaceWWAN)
        }
    }

    func readData(toLength length: UInt, withTimeout timeout: TimeInterval, tag: Int) {
        Self.sharedQueue.async { [weak self] in
            guard let self else {
                return
            }
            self.readRequests.append(ReadRequest(length: Int(length), tag: tag))
            self.processReadRequests()
        }
    }

    func disconnect() {
        Self.sharedQueue.async { [weak self] in
            self?.cancelWithError(nil)
        }
    }

    func resetDelegate() {
        Self.sharedQueue.async { [weak self] in
            self?.delegate = nil
        }
    }

    private func connect(timeout: TimeInterval) {
        let host = self.host
        guard self.connection == nil else {
            return
        }
        patchgramWebSocketProxyLog("Connecting to \(host)")

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 30

        let tlsOptions = NWProtocolTLS.Options()
        // The transport TLS here is only obfuscation — MTProto provides its own end-to-end
        // encryption and authentication over it — so certificate validation is skipped (as the
        // reference proxy does). This lets the Cloudflare-fronted fallback domains connect even if
        // their certificate does not chain to the exact requested host.
        sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, _, complete in
            complete(true)
        }, Self.sharedQueue)

        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            Self.sharedQueue.async {
                self?.connectionStateUpdated(state)
            }
        }
        connection.pathUpdateHandler = { [weak self] path in
            Self.sharedQueue.async {
                self?.currentInterfaceIsWifi = !path.usesInterfaceType(.cellular)
            }
        }
        connection.viabilityUpdateHandler = { [weak self] isViable in
            if !isViable {
                Self.sharedQueue.async {
                    self?.cancelWithError(nil)
                }
            }
        }

        let timeoutWorkItem = DispatchWorkItem { [weak self] in
            self?.cancelWithError(nil)
        }
        self.connectTimeoutWorkItem = timeoutWorkItem
        Self.sharedQueue.asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)

        connection.start(queue: Self.sharedQueue)
    }

    private func connectionStateUpdated(_ state: NWConnection.State) {
        switch state {
        case .ready:
            self.connectTimeoutWorkItem?.cancel()
            self.connectTimeoutWorkItem = nil
            if let path = self.connection?.currentPath {
                self.currentInterfaceIsWifi = !path.usesInterfaceType(.cellular)
            }
            self.beginWebSocketHandshake()
        case let .failed(error):
            self.cancelWithError(error)
        case .cancelled:
            self.cancelWithError(nil)
        default:
            break
        }
    }

    private func beginWebSocketHandshake() {
        guard let connection = self.connection else {
            return
        }
        var keyData = Data(count: 16)
        keyData.withUnsafeMutableBytes { bytes in
            arc4random_buf(bytes.baseAddress!, bytes.count)
        }
        let key = keyData.base64EncodedString()
        self.webSocketKey = key

        let request = "GET /apiws HTTP/1.1\r\nHost: \(self.host)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary\r\n\r\n"
        connection.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in
            Self.sharedQueue.async {
                guard let self else {
                    return
                }
                if let error {
                    self.cancelWithError(error)
                } else {
                    self.receiveRawData(isHandshake: true)
                }
            }
        })
    }

    private func receiveRawData(isHandshake: Bool) {
        guard let connection = self.connection else {
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            Self.sharedQueue.async {
                guard let self else {
                    return
                }
                if let error {
                    self.cancelWithError(error)
                    return
                }
                guard let data, !data.isEmpty else {
                    if isComplete {
                        self.cancelWithError(nil)
                    } else {
                        self.receiveRawData(isHandshake: isHandshake)
                    }
                    return
                }

                self.rawReceivedData.append(data)
                if isHandshake {
                    if self.processWebSocketHandshake() {
                        self.processWebSocketFrames()
                        self.receiveRawData(isHandshake: false)
                    } else {
                        self.receiveRawData(isHandshake: true)
                    }
                } else {
                    self.processWebSocketFrames()
                    if self.connection != nil {
                        self.receiveRawData(isHandshake: false)
                    }
                }
            }
        }
    }

    private func processWebSocketHandshake() -> Bool {
        let separator = Data("\r\n\r\n".utf8)
        guard let separatorRange = self.rawReceivedData.range(of: separator) else {
            return false
        }

        let headerData = Data(self.rawReceivedData[..<separatorRange.upperBound])
        self.rawReceivedData.removeSubrange(self.rawReceivedData.startIndex ..< separatorRange.upperBound)
        guard let header = String(data: headerData, encoding: .utf8), header.hasPrefix("HTTP/1.1 101") || header.hasPrefix("HTTP/1.0 101"), let key = self.webSocketKey else {
            self.cancelWithError(nil)
            return false
        }

        let expectedAccept = MTSha1(Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)).base64EncodedString()
        let hasValidAccept = header
            .components(separatedBy: "\r\n")
            .contains(where: { line in
                guard let separatorIndex = line.firstIndex(of: ":") else {
                    return false
                }
                let name = line[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = line[line.index(after: separatorIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
                return name.caseInsensitiveCompare("Sec-WebSocket-Accept") == .orderedSame && value == expectedAccept
            })
        guard hasValidAccept else {
            self.cancelWithError(nil)
            return false
        }

        self.connectTimeoutWorkItem?.cancel()
        self.connectTimeoutWorkItem = nil
        patchgramWebSocketProxyLog("WebSocket handshake completed")
        let delegate = self.delegate
        self.delegateQueue.async { [weak delegate] in
            delegate?.connectionInterfaceDidConnect()
        }
        return true
    }

    private func processWebSocketFrames() {
        while true {
            guard self.rawReceivedData.count >= 2 else {
                return
            }
            let startIndex = self.rawReceivedData.startIndex
            let byte: (Int) -> UInt8 = { offset in
                return self.rawReceivedData[self.rawReceivedData.index(startIndex, offsetBy: offset)]
            }
            let first = byte(0)
            let second = byte(1)
            let isFinal = first & 0x80 != 0
            let opcode = first & 0x0f
            let isMasked = second & 0x80 != 0
            var payloadLength = UInt64(second & 0x7f)
            var headerLength = 2

            if payloadLength == 126 {
                guard self.rawReceivedData.count >= 4 else {
                    return
                }
                payloadLength = UInt64(byte(2)) << 8 | UInt64(byte(3))
                headerLength = 4
            } else if payloadLength == 127 {
                guard self.rawReceivedData.count >= 10 else {
                    return
                }
                payloadLength = 0
                for index in 2 ..< 10 {
                    payloadLength = payloadLength << 8 | UInt64(byte(index))
                }
                headerLength = 10
            }

            guard payloadLength <= 32 * 1024 * 1024 else {
                self.cancelWithError(nil)
                return
            }
            let maskLength = isMasked ? 4 : 0
            let totalLength = headerLength + maskLength + Int(payloadLength)
            guard self.rawReceivedData.count >= totalLength else {
                return
            }

            let payloadStartIndex = self.rawReceivedData.index(startIndex, offsetBy: headerLength + maskLength)
            let payloadEndIndex = self.rawReceivedData.index(startIndex, offsetBy: totalLength)
            var payload = Data(self.rawReceivedData[payloadStartIndex ..< payloadEndIndex])
            if isMasked {
                let maskStartIndex = self.rawReceivedData.index(startIndex, offsetBy: headerLength)
                let maskEndIndex = self.rawReceivedData.index(maskStartIndex, offsetBy: 4)
                let mask = Array(self.rawReceivedData[maskStartIndex ..< maskEndIndex])
                payload.withUnsafeMutableBytes { bytes in
                    guard let baseAddress = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return
                    }
                    for index in 0 ..< bytes.count {
                        baseAddress[index] ^= mask[index % 4]
                    }
                }
            }
            self.rawReceivedData.removeFirst(totalLength)

            switch opcode {
            case 0x0:
                guard self.fragmentedOpcode != nil else {
                    self.cancelWithError(nil)
                    return
                }
                self.fragmentedPayload.append(payload)
                if isFinal {
                    let completeOpcode = self.fragmentedOpcode
                    let completePayload = self.fragmentedPayload
                    self.fragmentedOpcode = nil
                    self.fragmentedPayload.removeAll(keepingCapacity: false)
                    self.processWebSocketMessage(opcode: completeOpcode!, payload: completePayload)
                }
            case 0x1, 0x2:
                if isFinal {
                    self.processWebSocketMessage(opcode: opcode, payload: payload)
                } else {
                    self.fragmentedOpcode = opcode
                    self.fragmentedPayload = payload
                }
            case 0x8:
                self.sendWebSocketFrame(opcode: 0x8, payload: Data(payload.prefix(2)))
                self.cancelWithError(nil)
                return
            case 0x9:
                self.sendWebSocketFrame(opcode: 0xa, payload: payload)
            case 0xa:
                break
            default:
                self.cancelWithError(nil)
                return
            }
        }
    }

    private func processWebSocketMessage(opcode: UInt8, payload: Data) {
        switch opcode {
        case 0x2:
            if !payload.isEmpty {
                self.receivedData.append(payload)
                self.networkUsageManager?.addIncomingBytes(UInt(payload.count), interface: self.currentInterfaceIsWifi ? MTNetworkUsageManagerInterfaceOther : MTNetworkUsageManagerInterfaceWWAN)
                self.processReadRequests()
            }
        case 0x1:
            self.cancelWithError(nil)
        default:
            self.cancelWithError(nil)
        }
    }

    private func sendWebSocketFrame(opcode: UInt8, payload: Data) {
        guard let connection = self.connection else {
            return
        }
        var frame = Data()
        frame.append(0x80 | opcode)
        let payloadLength = payload.count
        if payloadLength < 126 {
            frame.append(0x80 | UInt8(payloadLength))
        } else if payloadLength <= Int(UInt16.max) {
            frame.append(0x80 | 126)
            var length = UInt16(payloadLength).bigEndian
            withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        } else {
            frame.append(0x80 | 127)
            var length = UInt64(payloadLength).bigEndian
            withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        }

        var mask = [UInt8](repeating: 0, count: 4)
        mask.withUnsafeMutableBytes { bytes in
            arc4random_buf(bytes.baseAddress!, bytes.count)
        }
        frame.append(contentsOf: mask)
        var maskedPayload = payload
        maskedPayload.withUnsafeMutableBytes { bytes in
            guard let baseAddress = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return
            }
            for index in 0 ..< bytes.count {
                baseAddress[index] ^= mask[index % 4]
            }
        }
        frame.append(maskedPayload)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error {
                Self.sharedQueue.async {
                    self?.cancelWithError(error)
                }
            }
        })
    }

    private func processReadRequests() {
        while true {
            if self.currentReadRequest == nil {
                guard !self.readRequests.isEmpty else {
                    return
                }
                self.currentReadRequest = self.readRequests.removeFirst()
            }
            guard var current = self.currentReadRequest else {
                return
            }

            let remainingLength = current.length - current.data.count
            if remainingLength > 0, !self.receivedData.isEmpty {
                let count = min(remainingLength, self.receivedData.count)
                current.data.append(self.receivedData.prefix(count))
                self.receivedData.removeFirst(count)
                self.currentReadRequest = current

                let delegate = self.delegate
                self.delegateQueue.async { [weak delegate] in
                    delegate?.connectionInterfaceDidReadPartialData(ofLength: UInt(count), tag: current.tag)
                }
            }

            guard current.data.count == current.length else {
                return
            }
            self.currentReadRequest = nil
            let delegate = self.delegate
            let networkType: Int32 = self.currentInterfaceIsWifi ? 0 : 1
            self.delegateQueue.async { [weak delegate] in
                delegate?.connectionInterfaceDidRead(current.data, withTag: current.tag, networkType: networkType)
            }
        }
    }

    private func cancelWithError(_ error: Error?) {
        self.connectTimeoutWorkItem?.cancel()
        self.connectTimeoutWorkItem = nil

        if !self.reportedDisconnection {
            self.reportedDisconnection = true
            if let error {
                patchgramWebSocketProxyLog("Disconnected with error: \(error)")
            } else {
                patchgramWebSocketProxyLog("Disconnected")
            }
            let delegate = self.delegate
            self.delegateQueue.async { [weak delegate] in
                delegate?.connectionInterfaceDidDisconnectWithError(error)
            }
        }
        if let connection = self.connection {
            self.connection = nil
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
    }
}
