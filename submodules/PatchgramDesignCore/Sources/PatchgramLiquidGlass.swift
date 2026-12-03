import Foundation

/// Startup-safe mirror of the Liquid Glass preferences for low-level rendering components.
/// PatchgramSettings remains the source of truth and account contexts refresh this mirror.
public final class PatchgramLiquidGlass {
    private static let syncKey = "patchgram.appearance.newDesignGlassSyncSystem"
    private static let levelKey = "patchgram.appearance.newDesignGlassLevel"

    /// Posted on the main queue when either mirrored preference changes.
    public static let notificationName = Notification.Name("PatchgramLiquidGlassDidChange")

    public private(set) static var syncWithSystem: Bool = {
        guard #available(iOS 26.0, *) else { return true }
        return (UserDefaults.standard.object(forKey: syncKey) as? NSNumber)?.boolValue ?? true
    }()

    public private(set) static var level: Double = {
        guard #available(iOS 26.0, *) else { return 0.5 }
        let value = (UserDefaults.standard.object(forKey: levelKey) as? NSNumber)?.doubleValue ?? 0.5
        return normalizedLevel(value)
    }()

    private static func normalizedLevel(_ value: Double) -> Double {
        return value.isFinite ? min(1.0, max(0.0, value)) : 0.5
    }

    /// Updates the persisted mirror and refreshes existing glass surfaces when values change.
    public static func set(syncWithSystem: Bool, level: Double) {
        guard #available(iOS 26.0, *) else { return }
        let level = normalizedLevel(level)
        guard self.syncWithSystem != syncWithSystem || self.level != level else {
            return
        }
        self.syncWithSystem = syncWithSystem
        self.level = level
        UserDefaults.standard.set(syncWithSystem, forKey: syncKey)
        UserDefaults.standard.set(level, forKey: levelKey)
        self.refreshAppearance()
    }

    static func refreshAppearance() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: notificationName, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: notificationName, object: nil)
            }
        }
    }
}
