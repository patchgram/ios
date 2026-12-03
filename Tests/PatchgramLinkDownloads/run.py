"""Run production link matching, caption construction, preview resolution and enqueue policy.

Only storage, network and account boundaries are replaced; the outgoing-message
builders and the hide-preview policy are compiled from their production sources.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "submodules/PatchgramChatFeatures/Sources/PatchgramLinkDownloadManager.swift").read_text()
matcher = source[source.index("    public static func matchLinkOnlyMessage("):source.index("\nprivate func patchgramHost(")]
utilities = source[source.index("private func patchgramValidatedHTTPSURL("):source.index("private func patchgramSafeFilename(")]
builders = source[source.index("private func patchgramEnqueueDownloadedMedia("):source.index("private func patchgramCleanOldLinkDownloads(")]
enqueue = (root / "submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift").read_text()
enqueue = enqueue[enqueue.index("public enum EnqueueMessage {"):enqueue.index("    public func withUpdatedReplyToMessageId(")] + "}\n"
flags = (root / "submodules/TelegramCore/Sources/SyncCore/SyncCore_OutgoingContentInfoMessageAttribute.swift").read_text().replace("import Postbox\n", "")
host = source[source.index("private func patchgramHost("):source.index("private func patchgramIsCobaltURL(")]
with tempfile.TemporaryDirectory(prefix="patchgram-link-downloads-") as directory:
    directory = Path(directory)
    production = directory / "Production.swift"
    production.write_text("import Foundation\n" + flags + enqueue.replace("fileprivate func ", "func ") + "enum PatchgramLinkDownloadManager {\n" + (matcher + host + utilities + builders).replace("private func ", "func "))
    subprocess.run(["xcrun", "swiftc", str(root / "Tests/PatchgramLinkDownloads/Stubs.swift"), str(production), str(root / "Tests/PatchgramLinkDownloads/main.swift"), "-o", str(directory / "test")], check=True)
    subprocess.run([str(directory / "test")], check=True)
