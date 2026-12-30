import Foundation
import SwiftSignalKit
import MtProtoKit

/// One request's record in the diagnostic log (`PatchgramDiagnostics`), made by `NetworkRequestGate` while the log is on:
/// `net`/`send` when the request goes to the engine (method, redacted arguments, size) and `net`/`done`, `net`/`fail` or
/// `net`/`cancel` when it ends (time in the client and on the wire, the answer's size, constructor and redacted
/// description, or the error). Descriptions are made on the diagnostics queue, never on the engine's.
final class PatchgramNetworkRequestDiagnostics {
    private let account: String
    private let requestId: Int64
    private let method: String
    private let start = CFAbsoluteTimeGetCurrent()
    private let lock = NSLock()
    private var responseBytes = 0

    init(request: NetworkEngineRequest, account: String) {
        self.account = account
        self.requestId = request.metadata.requestId.value
        self.method = request.shortMetadata.functionName ?? "?"
        let payloadBytes = request.payload.count
        let method = self.method
        let metadata = request.metadata
        let fields: [String: Any] = [
            "acc": account,
            "id": self.requestId,
            "method": method,
            "bytes": payloadBytes
        ]
        PatchgramDiagnostics.async {
            var fields = fields
            if !PatchgramNetworkRequestDiagnostics.carriesFileData(method) {
                fields["req"] = PatchgramDiagnostics.truncated(metadata.description)
            }
            PatchgramDiagnostics.log("net", "send", fields)
        }
    }

    private static func carriesFileData(_ method: String) -> Bool {
        return method.hasPrefix("upload.")
    }

    /// `parse` that also notes how many bytes the answer had.
    func wrapParse(_ parse: @escaping (Data) -> Any?) -> (Data) -> Any? {
        return { [weak self] data in
            if let self {
                self.lock.lock()
                self.responseBytes = data.count
                self.lock.unlock()
            }
            return parse(data)
        }
    }

    func completed(_ result: Result<NetworkEngineResponse, NetworkEngineRequestFailure>) {
        let elapsed = CFAbsoluteTimeGetCurrent() - self.start
        self.lock.lock()
        let responseBytes = self.responseBytes
        self.lock.unlock()
        var fields: [String: Any] = [
            "acc": self.account,
            "id": self.requestId,
            "method": self.method,
            "ms": PatchgramDiagnostics.milliseconds(elapsed)
        ]
        let method = self.method
        switch result {
        case let .success(response):
            fields["bytes"] = responseBytes
            fields["netMs"] = PatchgramDiagnostics.milliseconds(response.info.duration)
            if response.info.transmissions > 1 {
                fields["sends"] = response.info.transmissions
            }
            let body = (response.result as? BoxedMessage)?.body ?? response.result
            let boxed = response.result
            PatchgramDiagnostics.async {
                var fields = fields
                fields["res"] = String("\(body)".prefix(200))
                if !PatchgramNetworkRequestDiagnostics.carriesFileData(method) {
                    fields["desc"] = PatchgramDiagnostics.truncated("\(boxed)")
                }
                PatchgramDiagnostics.log("net", "done", fields)
            }
        case let .failure(failure):
            fields["code"] = Int(failure.error.errorCode)
            fields["error"] = failure.error.errorDescription ?? ""
            PatchgramDiagnostics.log("net", "fail", fields)
        }
    }

    func cancelled() {
        let elapsed = CFAbsoluteTimeGetCurrent() - self.start
        PatchgramDiagnostics.log("net", "cancel", [
            "acc": self.account,
            "id": self.requestId,
            "method": self.method,
            "ms": PatchgramDiagnostics.milliseconds(elapsed)
        ])
    }
}
