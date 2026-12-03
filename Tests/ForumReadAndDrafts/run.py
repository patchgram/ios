from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[2]
def read(path): return (root/path).read_text()
def function(source, name):
    start=source.index('func '+name+'(')
    opening=source.index('{', start)
    depth=1
    end=opening+1
    while depth:
        if source[end]=='{': depth+=1
        if source[end]=='}': depth-=1
        end+=1
    return source[start:end]
helpers=read('submodules/TelegramCore/Sources/ForumTopicDrafts.swift').replace('import Postbox', '')
input_state=function(read('submodules/TelegramCore/Sources/SyncCore/SyncCore_SynchronizeableChatInputState.swift'), '_internal_updateChatInputState')
mark_read=function(read('submodules/TelegramCore/Sources/TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift'), '_internal_markForumThreadAsReadInteractively')
reconcile=read('submodules/TelegramCore/Sources/ForumMentionReadState.swift').replace('import Postbox', '')
operation=read('submodules/TelegramCore/Sources/SyncCore/SyncCore_SynchronizeMarkAllUnseenPersonalMessagesOperation.swift').replace('import Postbox', '')
coalesce=function(read('submodules/TelegramCore/Sources/State/SynchronizeMarkAllUnseenPersonalMessagesOperation.swift'), 'addSynchronizeMarkAllUnseenPersonalMessagesOperation')
worker=read('submodules/TelegramCore/Sources/State/ManagedSynchronizeMarkAllUnseenPersonalMessagesOperations.swift')
start=worker.index('Api.functions.messages.getUnreadMentions(')
end=start+len('Api.functions.messages.getUnreadMentions(')
depth=1
while depth:
    if worker[end]=='(': depth+=1
    if worker[end]==')': depth-=1
    end+=1
query='func mentionRequest(_ operation: SynchronizeMarkAllUnseenPersonalMessagesOperation) -> MentionRequest { let inputPeer=1; let maxId: Int32=0; let limit: Int32=100; return '+worker[start:end]+' }'
pending_counts=function(read('submodules/Postbox/Sources/MessageHistoryThreadIndexView.swift'), 'pendingMessageActionCountsByThread')
entries_source=read('submodules/ChatListUI/Sources/Node/ChatListNodeEntries.swift')
reveal_expression=next(line.strip().removeprefix('revealed: ').removesuffix(',') for line in entries_source.splitlines() if 'revealed: threadId == 1' in line)
reveal='func revealGeneral(_ threadId: Int64, state: RevealState, entry: RevealEntry) -> Bool { '+reveal_expression+' }'
menu_source=read('submodules/ChatListUI/Sources/ChatContextMenus.swift')
read_expression=next(line.strip().removeprefix('if ').removesuffix(' {') for line in menu_source.splitlines() if 'if isUnread || (unseenMentionCount' in line)
read_menu='func offersMarkAsRead(isUnread: Bool, unseenMentionCount: Int?) -> Bool { '+read_expression+' }'
with tempfile.TemporaryDirectory(prefix='forum-read-drafts-') as directory:
    path=Path(directory)
    (path/'Production.swift').write_text(helpers+'\n'+input_state+'\n'+mark_read+'\n'+reconcile+'\n'+operation+'\n'+coalesce+'\n'+query+'\n'+pending_counts+'\n'+reveal+'\n'+read_menu)
    subprocess.run(['swiftc', str(root/'Tests/ForumReadAndDrafts/Support.swift'), str(path/'Production.swift'), str(root/'Tests/ForumReadAndDrafts/main.swift'), '-o', str(path/'tests')], check=True)
    subprocess.run([str(path/'tests')], check=True)
