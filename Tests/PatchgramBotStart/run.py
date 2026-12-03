#!/usr/bin/env python3
"""Run the production bot-start policy against primary and alternate usernames."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
path = root / 'submodules/TelegramUI/Sources/PatchgramBotStart.swift'
source = '\n'.join(line for line in path.read_text().splitlines() if not line.startswith('import '))
fixture = '''import Foundation
struct TelegramPeerUsername {
 struct Flags: OptionSet { let rawValue: Int; static let isActive = Self(rawValue: 1) }
 let flags: Flags
 let username: String
}
struct EnginePeer { let id: Int; let addressName: String?; let usernames: [TelegramPeerUsername] }
enum ChatControllerInitialBotStartBehavior {
 case interactive
 case automatic(returnToPeerId: Int, returnToThreadId: Int?, scheduled: Bool)
}
enum PatchgramVerificationConfiguration { static let botUsername = "patchgrambot" }
''' + source + '''
func check(_ name: String?, _ aliases: [(String, Bool)], automatic: Bool) {
 let peer = EnginePeer(id: 42, addressName: name, usernames: aliases.map { TelegramPeerUsername(flags: $0.1 ? .isActive : [], username: $0.0) })
 let actual: Bool
 switch patchgramBotStartBehavior(peer: peer) {
 case .interactive: actual = false
 case let .automatic(id, thread, scheduled):
  precondition(id == 42 && thread == nil && !scheduled)
  actual = true
 }
 if actual != automatic { print("FAIL: \\(name ?? "nil") aliases=\\(aliases)"); exit(1) }
}
check("patchgrambot", [], automatic: true)
check("PATCHGRAMBOT", [], automatic: true)
check("otherbot", [("patchgrambot", true)], automatic: true)
check(nil, [("PatchgramBot", true)], automatic: true)
check("patchgrambot", [], automatic: true)
check("otherbot", [("patchgrambot", true)], automatic: true)
check("otherbot", [("patchgrambot", false)], automatic: false)
check("benzinogrambot", [], automatic: true)
check("BenzinogramBot", [], automatic: true)
check("otherbot", [("benzinogrambot", true)], automatic: true)
check("otherbot", [("benzinogrambot", false)], automatic: false)
check("benzinogrambot_fake", [], automatic: false)
check("patchgrambot_fake", [], automatic: false)
check("otherbot", [], automatic: false)
check(nil, [], automatic: false)
print("PASS: 15 bot start cases")
'''
with tempfile.TemporaryDirectory(prefix='patchgram-bot-start-') as directory:
 file = Path(directory) / 'main.swift'
 file.write_text(fixture)
 subprocess.run(['swift', str(file)], check=True)
subprocess.run(['swiftc', '-frontend', '-parse', str(path)], check=True)
