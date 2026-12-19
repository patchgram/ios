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

/// Device Name for All Sessions (`PatchgramSettings.globalDeviceName`): this account takes the shared name once per
/// revision and reconnects when its name changed, so the server gets it at once; an account that is not connected
/// sends it with its next `initConnection`. With the function off, an account still carrying the shared name it was
/// given gets the device's own back, and one renamed by hand keeps its name. `name` is nil for the device's own.
func _internal_applyGlobalDeviceName(account: Account, enabled: Bool, name: String?, revision: Int32) -> Signal<Never, NoError> {
    return patchgramApplyGlobalDeviceName(postbox: account.postbox, network: account.network, defaultName: account.networkArguments.deviceModelName, enabled: enabled, name: name, revision: revision)
}

public extension UnauthorizedAccount {
    /// Device Name for All Sessions while signing in: stored in the account being signed in to, so the session the
    /// sign-in creates carries the shared name from its first connection.
    func applyGlobalDeviceName(enabled: Bool, name: String?, revision: Int32) -> Signal<Never, NoError> {
        return patchgramApplyGlobalDeviceName(postbox: self.postbox, network: self.network, defaultName: self.networkArguments.deviceModelName, enabled: enabled, name: name, revision: revision)
    }
}

private func patchgramApplyGlobalDeviceName(postbox: Postbox, network: Network, defaultName: String?, enabled: Bool, name: String?, revision: Int32) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> String? in
        var storedName: String?
        updateNetworkSettingsInteractively(transaction: transaction, network: nil, { settings in
            var settings = settings
            if enabled {
                if settings.globalDeviceNameRevision != revision {
                    settings.globalDeviceNameRevision = revision
                    settings.deviceName = name
                }
            } else if settings.globalDeviceNameRevision != nil {
                settings.globalDeviceNameRevision = nil
                if settings.deviceName == name {
                    settings.deviceName = nil
                }
            }
            storedName = settings.deviceName
            return settings
        })
        return storedName
    }
    |> afterNext { storedName in
        // A no-op while the connection already reports this name.
        network.updateDeviceModelName(storedName ?? defaultName)
    }
    |> ignoreValues
}
