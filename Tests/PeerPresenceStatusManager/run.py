#!/usr/bin/env python3
"""Run the production timeout helper against deterministic presence boundaries.

Only the TelegramCore data model is replaced; the private helper is extracted
verbatim so this regression can run without the full iOS application build.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "submodules/PeerPresenceStatusManager/Sources/PeerPresenceStatusManager.swift").read_text()
start = source.index("private func suggestedUserPresenceStringRefreshTimeout(")
end = source.index("public final class PeerPresenceStatusManager", start)
model = """
import Foundation
struct EnginePeer {
    struct Presence {
        enum Status {
            case present(Int32), recently, longTimeAgo, lastWeek, lastMonth
        }
        let status: Status
        let lastActivity: Int32
    }
}
"""
with tempfile.TemporaryDirectory(prefix="patchgram-presence-") as directory:
    directory = Path(directory)
    main = directory / "main.swift"
    main.write_text(model + source[start:end] + (Path(__file__).parent / "main.swift").read_text())
    binary = directory / "tests"
    subprocess.run(["xcrun", "swiftc", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=5)
