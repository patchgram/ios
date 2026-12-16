import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit

/// The name the current session shows in the list of devices (`initConnection`'s `device_model`), which the user can
/// replace from the session's sheet in Settings > Devices.
public enum PatchgramDeviceName {
    public static let maximumLength = 64

    /// This device's own name, such as "iPhone 13 Pro Max".
    public static let systemName: String = MTApiEnvironment(deviceModelName: nil).deviceModel ?? ""

    /// The name to store for what the user typed; nil restores the device's own.
    public static func normalized(_ value: String) -> String? {
        let name = value.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let limitedName = String(name.prefix(self.maximumLength))
        if limitedName.isEmpty || limitedName == self.systemName {
            return nil
        }
        return limitedName
    }
}

/// Stores the session's name and reconnects, so that the server gets it right away. `name` is nil for the default one.
func _internal_updateDeviceName(account: Account, name: String?) -> Signal<Never, NoError> {
    return updateNetworkSettingsInteractively(postbox: account.postbox, network: account.network, { settings in
        var settings = settings
        settings.deviceName = name
        return settings
    })
    |> afterNext { _ in
        account.network.updateDeviceModelName(name ?? account.networkArguments.deviceModelName)
    }
    |> ignoreValues
}
