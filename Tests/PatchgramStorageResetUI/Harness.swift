import UIKit

@main
final class RecoveryTestAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var resetCalls = 0
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let text: [String: String] = ["RESET_ATTENTION": "ATTENTION", "RESET_ATTENTION_FINAL": "⚠️ ATTENTION ⚠️", "RESET_ASK": "Confirm reset?", "RESET_ENSURE": "Are you sure?", "RESET_NOW": "RESET NOW", "RESET_CONFIRM": "Reset", "RESET_CANCEL": "Cancel", "RESET_PROGRESS": "DO NOT CLOSE THE APP\nPlease wait…", "RESET_DONE": "Done", "RESET_FAILED": "Failed", "RESET_REOPEN": "Reopen", "RESET_CLOSE": "Restart App"]
        let failed = ProcessInfo.processInfo.arguments.contains("--failure")
        let metadata = ProcessInfo.processInfo.arguments.contains("--metadata")
        var screen: PatchgramStorageResetController!
        screen = PatchgramStorageResetController(title: "Reset Cache", message: "Test data only. Patchgram settings are preserved.", requiresConfirmation: !metadata, text: { text[$0] ?? $0 }, reset: { completion in
            self.resetCalls += 1
            precondition((screen.presentedViewController as? UIAlertController)?.title?.contains("DO NOT CLOSE") == true)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { completion(!failed) }
        }, cancel: {})
        let recoveryWindow = UIWindow(frame: UIScreen.main.bounds)
        recoveryWindow.rootViewController = screen
        recoveryWindow.windowLevel = .alert + 1
        self.window = recoveryWindow
        recoveryWindow.makeKeyAndVisible()
        func checkResult() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                precondition(self.resetCalls == 1)
                let result = screen.presentedViewController as! UIAlertController
                precondition(result.title == (failed ? "Failed" : "Done"))
                precondition(result.actions.count == 1 && result.actions[0].title == "Restart App")
                try! "PASS: scene, system alerts, \(metadata ? "metadata auto start" : "two confirmations"), visible progress before cleanup, single operation, \(result.title!), restart action".write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            precondition(recoveryWindow.windowScene != nil && recoveryWindow.isKeyWindow)
            if metadata { checkResult(); return }
            if ProcessInfo.processInfo.arguments.contains("--screenshot") { return }
            // Invoke the real UIAlertAction callback, then reproduce UIKit's automatic
            // dismissal. Delayed animated dismissal exercises the transition race.
            func activateReset() {
                let alert = screen.presentedViewController as! UIAlertController
                precondition(alert.actions.count == 2)
                let action = alert.actions.first { $0.style == .destructive }!
                typealias Handler = @convention(block) (UIAlertAction) -> Void
                let handler = unsafeBitCast(action.value(forKey: "handler") as AnyObject, to: Handler.self)
                handler(action)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { alert.dismiss(animated: true) }
            }
            precondition(self.resetCalls == 0)
            precondition((screen.presentedViewController as? UIAlertController)?.title == "ATTENTION")
            activateReset()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                precondition(self.resetCalls == 0)
                precondition((screen.presentedViewController as? UIAlertController)?.title == "⚠️ ATTENTION ⚠️")
                activateReset()
                checkResult()
            }
        }
        return true
    }
}
