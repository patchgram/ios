"""Compile actual settings/profile sources without their account-storage adapter.

The premium entitlement service and a minimal collectible gift payload are stubbed. All settings state,
Codable, profile validation and migration code comes from production sources.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="patchgram-settings-") as directory:
    directory = Path(directory)
    settings = (root / "submodules/PatchgramPreferences/Sources/PatchgramSettings.swift").read_text()
    settings = settings.split("public func updatePatchgramSettingsInteractively(")[0]
    settings = settings.replace("import TelegramCore\n", "").replace("import SwiftSignalKit\n", "").replace("import DeviceModel\n", "").replace("import TelegramUIPreferences\n", "")
    # The menu language and the tab-name default stay in TelegramUIPreferences, the rest of the settings moved out.
    base = (root / "submodules/TelegramUIPreferences/Sources/PatchgramPreferencesBase.swift").read_text()
    settings += "\n" + base.replace("import Foundation\n", "").replace("import DeviceModel\n", "")
    (directory / "Settings.swift").write_text(settings)
    profile = (root / "submodules/PatchgramPreferences/Sources/PatchgramSettingsProfile.swift").read_text()
    (directory / "Profile.swift").write_text(profile.replace("import TelegramCore\n", "").replace("import TelegramUIPreferences\n", ""))
    scope = (root / "submodules/TelegramCore/Sources/PatchgramRuntime.swift").read_text()
    scope = scope.split("// Patchgram runtime feature flags.")[0].replace("import SwiftSignalKit\n", "")
    guard = (root / "submodules/TelegramCore/Sources/PatchgramGiftGuardPasscode.swift").read_text()
    guard = guard[guard.index("public enum PatchgramGiftGuardMethod:"):guard.index("// Local passcode")]
    (directory / "Dependencies.swift").write_text(scope + guard + """
// Unrelated logging and buffer ordering boundaries; production Codable is compiled below.
func postboxLog(_ what: @autoclosure () -> String) { print(what()) }
func mdb_cmp_memn(_ a: UnsafeMutableRawPointer, _ aLength: Int, _ b: UnsafeMutableRawPointer, _ bLength: Int) -> Int {
    let result = memcmp(a, b, min(aLength, bLength))
    return result == 0 ? aLength - bLength : Int(result)
}
public struct PeerEmojiStatus {
    public enum Content {
        case emoji(Int64)
        case starGift(Int64, Int64, String, String, Int64, Int32, Int32, Int32, Int32)
    }
    public var content: Content
    public var expirationDate: Int32?
}
public enum StarGift {
    public struct UniqueGift: Codable, Equatable {
        public var id: Int64
        public var title: String
    }
}
public enum PatchgramRuntime {
    public enum PremiumFeature { case extended, accounts, calls, export, ads, protectedContent }
    public static func hasPremiumFeature(_ feature: PremiumFeature) -> Bool { true }
    public static var roundVideoOriginTargetId: String = ""
}
""")
    money = (root / "submodules/PatchgramPreferences/Sources/PatchgramMoneyAppearance.swift").read_text()
    (directory / "Money.swift").write_text(money.replace("import TelegramCore\n", ""))
    status = (root / "submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletGiftAppearance.swift").read_text()
    status = "import Foundation\n" + status[status.index("public enum WalletGiftStatus {"):]
    (directory / "Status.swift").write_text(status)
    sources = [directory / "Status.swift", directory / "Settings.swift", directory / "Profile.swift", directory / "Dependencies.swift", directory / "Money.swift"]
    sources += [root / path for path in [
        "submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift",
        "submodules/TelegramCore/Sources/PatchgramChatBackgroundEffect.swift",
        "submodules/TelegramCore/Sources/PatchgramTabIcon.swift",
        "submodules/TelegramCore/Sources/PatchgramVoiceOrigin.swift",
        "submodules/TelegramCore/Sources/PatchgramRoundVideoOrigin.swift",
        "submodules/TelegramCore/Sources/PatchgramRoundVideoSpoof.swift",
        "submodules/PatchgramPreferences/Sources/PatchgramProfileAppearance.swift",
        "submodules/PatchgramPreferences/Sources/PatchgramRecentChatsSettings.swift",
        "submodules/PatchgramPreferences/Sources/PatchgramContextMenuAction.swift",
        "submodules/PatchgramPreferences/Sources/PatchgramAccountHiding.swift",
        "Tests/PatchgramSettings/LegacyProfilePayload.swift",
        "Tests/PatchgramSettings/main.swift",
    ]]
    icons = directory / "ProfileFieldIcons.swift"
    icons.write_text((root / "submodules/PatchgramSettingsUI/Sources/PatchgramProfileFieldIcons.swift").read_text().replace("import PatchgramPreferences\n", ""))
    sources.append(icons)
    for name in ["PatchgramShotSettings", "PatchgramMultipanelSettings", "PatchgramReadActionsSettings"]:
        part = directory / (name + ".swift")
        part.write_text((root / "submodules/PatchgramPreferences/Sources" / part.name).read_text().replace("import TelegramCore\n", ""))
        sources.append(part)
    # Exercise the actual Postbox adapter, whose allKeys getter traps on dictionaries.
    hashDirectory = directory / "MurMurHash32"
    hashDirectory.mkdir()
    (hashDirectory / "module.modulemap").write_text('module MurMurHash32 { header "' + str(root / "submodules/MurMurHash32/PublicHeaders/MurMurHash32/MurMurHash32.h") + '" export * }\n')
    hashObject = directory / "hash.o"
    subprocess.run(["xcrun", "clang", "-c", "-I", str(root / "submodules/MurMurHash32/PublicHeaders"), str(root / "submodules/MurMurHash32/Sources/MurMurHash32.m"), "-o", str(hashObject)], check=True)
    sources += [root / "submodules/Utils/DeviceModel/Sources/DeviceModel.swift", root / "submodules/Postbox/Sources/Coding.swift"]
    sources += sorted((root / "submodules/Postbox/Sources/Utils/Encoder").glob("*.swift"))
    sources += sorted((root / "submodules/Postbox/Sources/Utils/Decoder").glob("*.swift"))
    executable = directory / "test"
    subprocess.run(["swiftc", "-I", str(directory), *map(str, sources), str(hashObject), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)

subprocess.run([sys.executable, str(root / "Tests/PatchgramSettings/visual_balance_ui.py")], check=True)
