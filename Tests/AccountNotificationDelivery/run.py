"""Exercise the production foreground presentation callback with deterministic accounts/settings."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Sources/AppDelegate.swift').read_text()
start = source.index('    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent')
end = source.index('    @available(iOS 12.0, *)', start)
method = source[start:end]
with tempfile.TemporaryDirectory(prefix='account-notification-delivery-') as directory:
    main = Path(directory) / 'main.swift'
    fixtures = Path(__file__).with_name('main.swift').read_text()
    main.write_text(fixtures.replace('// PRODUCTION_CALLBACK', method))
    binary = Path(directory) / 'checks'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

# Execute the actual delivery gates separately from database/network/UI dependencies.
app_source = (root / 'submodules/TelegramUI/Sources/ApplicationContext.swift').read_text()
notification_pipeline = app_source.split('self.notificationMessagesDisposable.set((context.account.stateManager.notificationMessages', 1)[1]
gate = notification_pipeline.split('|> map { sharedData in', 1)[1].split('\n            }', 1)[0]
extension_source = (root / 'Telegram/NotificationService/Sources/NotificationService.swift').read_text()
extension_gate = extension_source.split('            if let recipientPeerId, patchgramSettings.notificationsDisabledAccounts', 1)[1].split('\n            strongSelf.stateManagerDisposable', 1)[0]
extension_gate = 'if let recipientPeerId, patchgramSettings.notificationsDisabledAccounts' + extension_gate
fixtures = Path(__file__).with_name('main.swift').read_text().split('class Delegate {', 1)[0]
cases = '''
func filteredMessages(_ messageList: [Int], disabled: Set<Int64>) -> [Int] {
    let context = AccountContext(account: Account(id: 202, peerId: PeerId(id: .init(value: 22))))
    let sharedData = SharedData(entries: [1: Entry(settings: PatchgramSettings(notificationsDisabledAccounts: disabled))])
    // MESSAGE_GATE
}
func backgroundPush(peer: Int64?, disabled: Set<Int64>) -> [String] {
    let recipientPeerId = peer.map { PeerId(id: .init(value: $0)) }
    let patchgramSettings = PatchgramSettings(notificationsDisabledAccounts: disabled)
    var events: [String] = []
    func updateCurrentContent(_ value: ContentState) { events.append("suppressed") }
    func completed() { events.append("completed") }
    func deliver() {
        // EXTENSION_GATE
        events.append("initialize account and deliver")
    }
    deliver()
    return events
}
enum ContentState { case suppressed }
precondition(filteredMessages([7, 8], disabled: [22]).isEmpty)
precondition(filteredMessages([7, 8], disabled: [11]) == [7, 8])
precondition(filteredMessages([], disabled: []).isEmpty)
precondition(backgroundPush(peer: 22, disabled: [22]) == ["suppressed", "completed"])
precondition(backgroundPush(peer: 11, disabled: [22]) == ["initialize account and deliver"])
precondition(backgroundPush(peer: 22, disabled: []) == ["initialize account and deliver"])
print("PASS: 3 socket-message and 3 background-push delivery cases")
'''.replace('// MESSAGE_GATE', gate).replace('// EXTENSION_GATE', extension_gate)
with tempfile.TemporaryDirectory(prefix='account-notification-gates-') as directory:
    main = Path(directory) / 'main.swift'
    main.write_text(fixtures + cases)
    binary = Path(directory) / 'checks'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
