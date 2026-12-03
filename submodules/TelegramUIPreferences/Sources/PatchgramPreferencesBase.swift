import Foundation
import DeviceModel

// The two Patchgram settings values the foundation layers read (the menu language for
// localization, the tab-name default for the tab bar). They stay here, in a module that rarely
// changes, so that Display and the other low modules never depend on `PatchgramSettings`, which
// lives in PatchgramPreferences and changes with almost every new function.

public enum PatchgramMenuLanguage: Int32, Codable, CaseIterable {
    case english = 0
    case russian = 1
}

/// Device-specific fallback only; an explicitly saved preference always takes priority.
public let patchgramDefaultShowTabNames: Bool = {
    var modelIdentifier = DeviceModel.currentModelCode()
    #if targetEnvironment(simulator)
    modelIdentifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? modelIdentifier
    #endif
    return !modelIdentifier.hasPrefix("iPad") && !DeviceModel.iPhoneDuo.modelId.contains(modelIdentifier)
}()
