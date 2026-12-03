public enum MessageReaction { public enum Reaction: Equatable { case builtin(String); case custom(Int64); case stars } }
public enum PatchgramGiftGuardMethod { case twoStep }
public func patchgramResolveVerificationAlias(_ value: Int64) -> Int64 { value }

public enum Namespaces {
    public enum Peer { public static let CloudUser: Int32 = 0 }
}
public enum EnginePeer {
    public struct Id: Equatable {
        public struct Id: Equatable {
            let value: Int64
            public static func _internalFromInt64Value(_ value: Int64) -> Self { Self(value: value) }
        }
        let namespace: Int32
        let id: Id
        public init(namespace: Int32, id: Id) { self.namespace = namespace; self.id = id }
    }
}
public struct PeerVerification {
    public let botId: EnginePeer.Id
    public let description: String
}
