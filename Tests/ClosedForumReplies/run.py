from pathlib import Path
import tempfile, subprocess
root=Path(__file__).resolve().parents[2]
source=(root/'submodules/TelegramUI/Sources/Chat/ChatReplyAvailability.swift').read_text().replace('import TelegramCore', '')
menu=(root/'submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift').read_text()
expression=next(line.strip().removeprefix('let effectiveCanReply = ') for line in menu.splitlines() if 'let effectiveCanReply =' in line)
source+='\nfunc menuAllowsReply(canReply: Bool, topicAllowsWriting: Bool, chatPresentationInterfaceState: CopyState, message: CopyMessage) -> Bool { '+expression+' }\n'
with tempfile.TemporaryDirectory(prefix='closed-forum-replies-') as directory:
    path=Path(directory)
    (path/'Production.swift').write_text(source)
    subprocess.run(['swiftc', str(path/'Production.swift'), str(root/'Tests/ClosedForumReplies/main.swift'), '-o', str(path/'tests')], check=True)
    subprocess.run([str(path/'tests')], check=True)
