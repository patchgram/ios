import Foundation

/// How a session's `app_version` is shown in Settings > Devices. The field is whatever the other client sent in
/// `initConnection`, so every string must come out as text: nothing here may assume the version's shape.
enum RecentSessionAppVersion {
    /// The version as the session's sheet shows it: "APPSTORE" dropped, "BETA" as "Beta", trailing spaces trimmed.
    static func cleaned(_ appVersion: String) -> String {
        var result = appVersion.replacingOccurrences(of: "APPSTORE", with: "").replacingOccurrences(of: "BETA", with: "Beta")
        while result.hasSuffix(" ") {
            result.removeLast()
        }
        return result
    }

    /// The version as the list of sessions shows it: `cleaned`, without the build number in parentheses
    /// ("10.2 (1234) APPSTORE" -> "10.2"). The parentheses removed are the first " (" and the first ")" after it; a
    /// version without such a pair is shown as it is.
    ///
    /// This used to take the first ")" anywhere in the string, and a ")" before the " (" (") а (") made a range whose
    /// lower bound was above its upper bound, which traps.
    static func withoutBuildNumber(_ appVersion: String) -> String {
        let version = self.cleaned(appVersion)
        // Whole characters, so that a parenthesis carrying a combining mark is not one and no mark is left on its own.
        let characters = Array(version)
        guard let open = self.firstIndex(of: [" ", "("], in: characters, from: 0), let close = self.firstIndex(of: [")"], in: characters, from: open + 2) else {
            return version
        }
        return String(characters[..<open]) + String(characters[(close + 1)...])
    }

    private static func firstIndex(of pattern: [Character], in characters: [Character], from start: Int) -> Int? {
        if pattern.isEmpty || start < 0 || characters.count - pattern.count < start {
            return nil
        }
        for index in start ... (characters.count - pattern.count) {
            if characters[index ..< index + pattern.count].elementsEqual(pattern) {
                return index
            }
        }
        return nil
    }
}
