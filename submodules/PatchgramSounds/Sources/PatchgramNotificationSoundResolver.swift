import Foundation
import AudioToolbox
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences

// The app-process mirror of the Patchgram notification-sound selection, fed from the settings
// bulk-sync so the foreground sound path can resolve without touching the account manager. The
// Notification Service Extension does not use this — it hydrates the same fields directly from
// shared data on every push.
public enum PatchgramNotificationSoundResolver {
    private static let lock = NSLock()
    private static var globalSound: PatchgramNotificationSound?
    private static var peerSounds: [String: PatchgramNotificationSound] = [:]

    public static func update(globalSound: PatchgramNotificationSound?, peerSounds: [String: PatchgramNotificationSound]) {
        self.lock.lock()
        self.globalSound = globalSound
        self.peerSounds = peerSounds
        self.lock.unlock()
    }

    /// Forwards to the canonical key builder next to the map definition, so the app-side writer
    /// and the NSE reader can never drift.
    public static func key(accountId: Int64, peerId: Int64) -> String {
        return PatchgramNotificationSound.peerKey(accountId: accountId, peerId: peerId)
    }

    public static func resolve(accountId: Int64, peerId: Int64) -> PatchgramNotificationSound? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.peerSounds[self.key(accountId: accountId, peerId: peerId)] ?? self.globalSound
    }

    /// The per-chat override alone, without the global fallback — what a picker shows as the
    /// chat's current choice.
    public static func peerOverride(accountId: Int64, peerId: Int64) -> PatchgramNotificationSound? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.peerSounds[self.key(accountId: accountId, peerId: peerId)]
    }

    public static func currentGlobalSound() -> PatchgramNotificationSound? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.globalSound
    }

    /// Every file name a current selection points at — the orphan sweep must never touch these,
    /// registry entry or not.
    public static func referencedFileNames() -> Set<String> {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        var names = Set(self.peerSounds.values.map { $0.fileName })
        if let globalSound = self.globalSound {
            names.insert(globalSound.fileName)
        }
        return names
    }

    public static func setPeerOverride(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: Int64, peerId: Int64, sound: PatchgramNotificationSound?) {
        let key = self.key(accountId: accountId, peerId: peerId)
        let _ = updatePatchgramSettingsInteractively(accountManager: accountManager, { settings in
            var settings = settings
            var sounds = settings.peerNotificationSounds
            if let sound {
                sounds[key] = sound
            } else {
                sounds.removeValue(forKey: key)
            }
            settings.peerNotificationSounds = sounds
            return settings
        }).start()
    }

    public static func setGlobalSound(accountManager: AccountManager<TelegramAccountManagerTypes>, sound: PatchgramNotificationSound?) {
        let _ = updatePatchgramSettingsInteractively(accountManager: accountManager, { settings in
            return settings.withUpdatedNotificationSound(sound)
        }).start()
    }
}

// Plays a staged Patchgram sound for a message that arrives while the app is in the foreground —
// the stock path plays a bundled mp3 through AudioServices, which cannot point at our files. The
// system-sound route is kept deliberately: it respects the ringer switch the same way the stock
// sound does.
public final class PatchgramForegroundSoundPlayer {
    public static let shared = PatchgramForegroundSoundPlayer()

    private let lock = NSLock()
    // AudioServices snapshots the file at creation, so each cached id remembers the file's
    // modification date: a re-staged sound (same name, new bytes — e.g. a pack re-download)
    // invalidates its entry instead of playing the old audio for the rest of the process.
    private var soundIds: [String: (id: SystemSoundID, modificationDate: Date?)] = [:]

    private init() {
    }

    /// Plays the resolved override for the peer, if any. Returns false when there is nothing to
    /// play — the caller falls through to the stock incoming-message sound.
    public func playIncomingMessageSound(accountId: Int64, peerId: Int64) -> Bool {
        guard let sound = PatchgramNotificationSoundResolver.resolve(accountId: accountId, peerId: peerId) else {
            return false
        }
        guard let url = PatchgramNotificationSoundStore.fileURL(fileName: sound.fileName), FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        let modificationDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        self.lock.lock()
        var soundId: SystemSoundID?
        if let cached = self.soundIds[sound.fileName] {
            if cached.modificationDate == modificationDate {
                soundId = cached.id
            } else {
                AudioServicesDisposeSystemSoundID(cached.id)
                self.soundIds.removeValue(forKey: sound.fileName)
            }
        }
        if soundId == nil {
            var created: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &created) == noErr {
                self.soundIds[sound.fileName] = (created, modificationDate)
                soundId = created
            }
        }
        self.lock.unlock()
        guard let soundId else {
            return false
        }
        AudioServicesPlaySystemSound(soundId)
        return true
    }
}
