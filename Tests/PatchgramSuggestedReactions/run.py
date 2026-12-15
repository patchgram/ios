from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="patchgram-suggested-reactions-") as d:
    build = Path(d)
    signal_sources = sorted((root / "submodules/SSignalKit/SwiftSignalKit/Source").glob("*.swift"))
    subprocess.run(["swiftc", "-emit-library", "-emit-module", "-module-name", "SwiftSignalKit", *map(str, signal_sources), "-o", str(build / "libSwiftSignalKit.dylib"), "-emit-module-path", str(build / "SwiftSignalKit.swiftmodule")], check=True)
    production = (root / "submodules/TelegramUI/Components/Chat/TopMessageReactions/Sources/TopMessageReactions.swift").read_text()
    start = production.index("private func patchgramApplySuggestedReactions(")
    end = production.index("\npublic func effectMessageReactions", start)
    helper = build / "ReactionOrdering.swift"
    helper.write_text(production[start:end].replace("private func", "func", 1))
    configuration = build / "PatchgramBuildConfiguration.swift"
    subprocess.run(["python3", str(root / "build-system/Make/PatchgramConfiguration.py"), str(root / "build-system/template_minimal_development_configuration.json"), str(configuration)], check=True)
    sources = [
        str(configuration),
        "submodules/TelegramCore/Sources/PatchgramConst.swift",
        "submodules/TelegramCore/Sources/PatchgramPremiumLease.swift",
        "submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift",
        "submodules/TelegramCore/Sources/PatchgramRuntime.swift",
        "submodules/TelegramCore/Sources/PatchgramPremiumOperationScope.swift",
        "Tests/PatchgramPremiumLease/TelegramTypesStub.swift",
        "Tests/PatchgramSuggestedReactions/ReactionItemsStub.swift",
        "Tests/PatchgramSuggestedReactions/main.swift",
    ]
    subprocess.run(["swiftc", "-I", d, "-L", d, "-lSwiftSignalKit", *[str(root / s) for s in sources], str(helper), "-o", str(build / "test")], check=True)
    subprocess.run([str(build / "test"), str(root)], check=True)

# Message reactions may update Telegram's recent history, but may not author Patchgram settings.
shared = (root / "submodules/TelegramUI/Sources/SharedAccountContext.swift").read_text()
updates = (root / "submodules/TelegramCore/Sources/State/MessageReactions.swift").read_text()
assert "withUpdatedSuggestReactions" not in shared
assert "recordSuggestedReactionSelection" not in updates
editor = (root / "submodules/PatchgramSettingsUI/Sources/PatchgramSuggestReactionController.swift").read_text()
assert "withUpdatedSuggestReactions" in editor
print("PASS: message selections have no settings writer; explicit settings editor remains writable")
