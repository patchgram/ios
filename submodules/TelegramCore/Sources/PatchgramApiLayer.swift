import Foundation
import MtProtoKit
import SwiftSignalKit
internal import TelegramApi

/// The API layer the client asks the server for (`invokeWithLayer`, `initConnection`).
///
/// Layer 236 by default. Patchgram ▸ Settings ▸ "Experimental Layer 240" switches every network of the process to 240.
/// The choice is kept in the app's own defaults (not in `PatchgramSettings`, so no settings profile carries it) and
/// read before the first network asks for the layer; extensions have defaults of their own and stay on 236. The schema is
/// 240's, and it reads 236 answers too: the constructors 240 only extended read under their 236 ids, and the few it
/// changed otherwise have their 236 version in the schema (`TLEngine.m`, "Layer 236"). While on 236, objects are also
/// written with their 236 ids (`tlWritesLayer236ConstructorIds`), as a 236 client writes them.
public enum PatchgramApiLayer {
    public static let defaultLayer: Int32 = 236
    public static let experimentalLayer: Int32 = 240

    private final class NetworkReference {
        weak var network: Network?

        init(_ network: Network) {
            self.network = network
        }
    }

    private struct State {
        var experimentalLayerEnabled: Bool
        var networks: [NetworkReference] = []
    }

    private static let storedEnabledKey = "PatchgramExperimentalLayer240"
    private static let storedEnabled = UserDefaults.standard.bool(forKey: storedEnabledKey)

    private static let state = Atomic<State>(value: State(experimentalLayerEnabled: storedEnabled))
    private static let experimentalLayerEnabledPromise = ValuePromise<Bool>(storedEnabled, ignoreRepeated: true)

    /// Puts the TL engine in step with the stored layer once, before the first network asks for it.
    private static let engineConfigured: Void = {
        tlWritesLayer236ConstructorIds = !storedEnabled
    }()

    public static var isExperimentalLayerEnabled: Bool {
        return self.state.with { $0.experimentalLayerEnabled }
    }

    public static var experimentalLayerEnabledSignal: Signal<Bool, NoError> {
        return self.experimentalLayerEnabledPromise.get()
    }

    /// The layer every network of the process asks for now.
    public static var currentLayer: Int32 {
        let _ = self.engineConfigured
        return self.isExperimentalLayerEnabled ? self.experimentalLayer : self.defaultLayer
    }

    /// Stores the choice and switches every network of the process, signed in or signing in, to the layer: each
    /// session reconnects and sends the layer in its next `initConnection`.
    public static func setExperimentalLayerEnabled(_ value: Bool) {
        let _ = self.engineConfigured
        UserDefaults.standard.set(value, forKey: self.storedEnabledKey)
        let networks = self.state.modify { state -> State in
            var state = state
            state.experimentalLayerEnabled = value
            state.networks = state.networks.filter { $0.network != nil }
            return state
        }.networks.compactMap(\.network)
        // The engine first: a request built after the reconnect must carry the new layer's ids.
        tlWritesLayer236ConstructorIds = !value
        self.experimentalLayerEnabledPromise.set(value)
        Logger.shared.log("PatchgramApiLayer", "layer \(self.currentLayer), \(networks.count) networks reconnect")
        let layer = self.currentLayer
        for network in networks {
            network.updateApiLayer(layer)
        }
    }

    /// Called once per network as it is made, so a later switch reaches it.
    static func register(_ network: Network) {
        let _ = self.engineConfigured
        self.state.modify { state -> State in
            var state = state
            state.networks = state.networks.filter { $0.network != nil }
            state.networks.append(NetworkReference(network))
            return state
        }
    }
}
