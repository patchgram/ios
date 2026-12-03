import Foundation

/// Owns one service request, including completion during expiry and late network callbacks.
final class PatchgramNotificationRequest<Content> {
    private let lock = NSLock()
    private var render: () -> Content
    private var completion: ((Content) -> Void)?

    init(initial: Content, completion: @escaping (Content) -> Void) {
        self.render = { initial }
        self.completion = completion
    }

    func update(_ render: @escaping () -> Content) {
        self.lock.lock()
        if self.completion != nil {
            self.render = render
        }
        self.lock.unlock()
    }

    @discardableResult
    func complete() -> Bool {
        self.lock.lock()
        let completion = self.completion
        let render = self.render
        self.completion = nil
        self.lock.unlock()
        guard let completion else {
            return false
        }
        completion(render())
        return true
    }
}
