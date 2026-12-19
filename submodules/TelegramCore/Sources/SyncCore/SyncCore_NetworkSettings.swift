import Postbox

public struct NetworkSettings: Codable {
    public var reducedBackupDiscoveryTimeout: Bool
    public var applicationUpdateUrlPrefix: String?
    public var backupHostOverride: String?
    public var useNetworkFramework: Bool?
    public var useExperimentalDownload: Bool?
    /// The device name this account's session reports instead of the device's own (`PatchgramDeviceName`). It is kept in
    /// the account's database because every process that connects reads it: an extension that reported the default name
    /// would put it back on the server.
    public var deviceName: String?
    /// The revision of Device Name for All Sessions (`PatchgramSettings.globalDeviceNameRevision`) this account last
    /// took the shared name from; nil while the function is off. A name set by hand leaves it alone, so the account
    /// keeps that name until the shared one changes.
    public var globalDeviceNameRevision: Int32?
    
    public static var defaultSettings: NetworkSettings {
        return NetworkSettings(reducedBackupDiscoveryTimeout: false, applicationUpdateUrlPrefix: nil, backupHostOverride: nil, useNetworkFramework: nil, useExperimentalDownload: nil)
    }
    
    public init(reducedBackupDiscoveryTimeout: Bool, applicationUpdateUrlPrefix: String?, backupHostOverride: String?, useNetworkFramework: Bool?, useExperimentalDownload: Bool?, deviceName: String? = nil) {
        self.reducedBackupDiscoveryTimeout = reducedBackupDiscoveryTimeout
        self.applicationUpdateUrlPrefix = applicationUpdateUrlPrefix
        self.backupHostOverride = backupHostOverride
        self.useNetworkFramework = useNetworkFramework
        self.useExperimentalDownload = useExperimentalDownload
        self.deviceName = deviceName
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.reducedBackupDiscoveryTimeout = ((try? container.decode(Int32.self, forKey: "reducedBackupDiscoveryTimeout")) ?? 0) != 0
        self.applicationUpdateUrlPrefix = try? container.decodeIfPresent(String.self, forKey: "applicationUpdateUrlPrefix")
        self.backupHostOverride = try? container.decodeIfPresent(String.self, forKey: "backupHostOverride")
        self.useNetworkFramework = try container.decodeIfPresent(Bool.self, forKey: "useNetworkFramework_v2")
        self.useExperimentalDownload = try container.decodeIfPresent(Bool.self, forKey: "useExperimentalDownload_v2")
        self.deviceName = try? container.decodeIfPresent(String.self, forKey: "patchgramDeviceName")
        self.globalDeviceNameRevision = try? container.decodeIfPresent(Int32.self, forKey: "patchgramGlobalDeviceNameRevision")
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode((self.reducedBackupDiscoveryTimeout ? 1 : 0) as Int32, forKey: "reducedBackupDiscoveryTimeout")
        try container.encodeIfPresent(self.applicationUpdateUrlPrefix, forKey: "applicationUpdateUrlPrefix")
        try container.encodeIfPresent(self.backupHostOverride, forKey: "backupHostOverride")
        try container.encodeIfPresent(self.useNetworkFramework, forKey: "useNetworkFramework_v2")
        try container.encodeIfPresent(self.useExperimentalDownload, forKey: "useExperimentalDownload_v2")
        try container.encodeIfPresent(self.deviceName, forKey: "patchgramDeviceName")
        try container.encodeIfPresent(self.globalDeviceNameRevision, forKey: "patchgramGlobalDeviceNameRevision")
    }
}
