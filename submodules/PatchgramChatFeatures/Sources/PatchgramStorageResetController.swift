import UIKit

/// Hosts system recovery alerts before the account databases are opened.
public final class PatchgramStorageResetController: UIViewController {
    private let operationTitle: String
    private let operationMessage: String
    private let requiresConfirmation: Bool
    private let text: (String) -> String
    private let reset: (@escaping (Bool) -> Void) -> Void
    private let cancel: () -> Void
    private var started = false
    private var appeared = false

    public init(title: String, message: String, requiresConfirmation: Bool, text: @escaping (String) -> String, reset: @escaping (@escaping (Bool) -> Void) -> Void, cancel: @escaping () -> Void) {
        self.operationTitle = title
        self.operationMessage = message
        self.requiresConfirmation = requiresConfirmation
        self.text = text
        self.reset = reset
        self.cancel = cancel
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .systemBackground
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !self.appeared else { return }
        self.appeared = true
        if self.requiresConfirmation {
            self.showConfirmation(final: false)
        } else {
            self.startReset()
        }
    }

    private func showConfirmation(final: Bool) {
        let alert = UIAlertController(
            title: self.text(final ? "RESET_ATTENTION_FINAL" : "RESET_ATTENTION"),
            message: self.text(final ? "RESET_ENSURE" : "RESET_ASK") + "\n\n" + self.operationTitle + "\n\n" + self.operationMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: self.text("RESET_CANCEL"), style: .cancel, handler: { [weak self] _ in
            self?.cancel()
            exit(0)
        }))
        alert.addAction(UIAlertAction(title: self.text(final ? "RESET_NOW" : "RESET_CONFIRM"), style: .destructive, handler: { [weak self] _ in
            // UIKit dismisses action alerts itself. Wait for that transition before
            // presenting the next one, rather than dismissing the same alert twice.
            self?.afterActionDismissed {
                if final {
                    self?.startReset()
                } else {
                    self?.showConfirmation(final: true)
                }
            }
        }))
        self.present(alert, animated: false)
    }

    private func afterActionDismissed(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            if self.presentedViewController != nil {
                self.afterActionDismissed(action)
            } else {
                action()
            }
        }
    }

    private func startReset() {
        guard !self.started else { return }
        self.started = true
        let progress = UIAlertController(title: self.operationTitle + "\n" + self.text("RESET_PROGRESS"), message: nil, preferredStyle: .alert)
        // The host has appeared in its UIWindowScene, and the previous alert is gone.
        // Start disk work only once the progress alert is actually on screen.
        self.present(progress, animated: false) { [weak self, weak progress] in
            guard let self, let progress else { return }
            self.reset { [weak self, weak progress] succeeded in
                DispatchQueue.main.async {
                    guard let self, let progress else { return }
                    progress.dismiss(animated: false) {
                        let result = UIAlertController(title: self.text(succeeded ? "RESET_DONE" : "RESET_FAILED"), message: self.text("RESET_REOPEN"), preferredStyle: .alert)
                        result.addAction(UIAlertAction(title: self.text("RESET_CLOSE"), style: .cancel, handler: { _ in
                            exit(0)
                        }))
                        self.present(result, animated: false)
                    }
                }
            }
        }
    }
}
