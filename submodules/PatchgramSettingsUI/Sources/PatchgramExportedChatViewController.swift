import Foundation
import UIKit
import AsyncDisplayKit
import Display
import WebKit
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import UrlHandling

// Patchgram: renders a saved chat-history export (index.html + media/) in a web view, with a Share
// button in the navigation bar that hands the re-zipped archive to the iOS share sheet.
public final class PatchgramExportedChatViewController: ViewController {
    private let context: AccountContext
    private let entry: PatchgramExportedChat
    private var presentationData: PresentationData

    private var controllerNode: PatchgramExportedChatViewControllerNode {
        return self.displayNode as! PatchgramExportedChatViewControllerNode
    }

    public init(context: AccountContext, entry: PatchgramExportedChat) {
        self.context = context
        self.entry = entry
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData, style: .glass))
        self._hasGlassStyle = true

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = entry.title.isEmpty ? "Chat export" : entry.title
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: PresentationResourcesRootController.navigationShareIcon(self.presentationData.theme),
            style: .plain,
            target: self,
            action: #selector(self.sharePressed)
        )
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// A link tapped in the export. Telegram's own links (t.me and friends, tg://, Instant View
    /// pages) open inside the client, exactly as from a chat; everything else goes to the browser.
    /// Neither replaces the export page.
    private func openLink(_ url: URL) {
        let string = url.absoluteString
        let host = url.host?.lowercased() ?? ""
        let isTelegramLink = isTelegramUrlScheme(url.scheme, appSpecificScheme: self.context.sharedContext.applicationBindings.appSpecificScheme)
            || isTelegramMeLink(string)
            || isTelegraPhLink(string)
            || isTelegramWebShortLink(string)
            || host.hasSuffix(".t.me")
        if isTelegramLink {
            self.context.sharedContext.openExternalUrl(
                context: self.context,
                urlContext: .generic,
                url: string,
                forceExternal: false,
                presentationData: self.presentationData,
                navigationController: self.navigationController as? NavigationController,
                dismissInput: {}
            )
        } else {
            self.context.sharedContext.applicationBindings.openUrl(string)
        }
    }

    @objc private func sharePressed() {
        patchgramShareExportedChatFile(context: self.context, entry: self.entry, from: self)
    }

    override public func loadDisplayNode() {
        self.displayNode = PatchgramExportedChatViewControllerNode(presentationData: self.presentationData, entry: self.entry, openUrl: { [weak self] url in
            self?.openLink(url)
        })
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        self.controllerNode.containerLayoutUpdated(layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }
}

private final class PatchgramExportedChatViewControllerNode: ViewControllerTracingNode, WKNavigationDelegate {
    private let entry: PatchgramExportedChat
    private let openUrl: (URL) -> Void
    private var webView: WKWebView?
    private var didAppearContent = false

    init(presentationData: PresentationData, entry: PatchgramExportedChat, openUrl: @escaping (URL) -> Void) {
        self.entry = entry
        self.openUrl = openUrl

        super.init()

        self.backgroundColor = presentationData.theme.list.plainBackgroundColor

        let configuration = WKWebViewConfiguration()
        let webView = WKWebView(frame: CGRect(), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        // Long-pressing a message opens the export's own menu (sender, message and topic ids);
        // WebKit's link preview would take that gesture first.
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.alpha = 0.0
        webView.navigationDelegate = self
        webView.loadFileURL(entry.htmlURL, allowingReadAccessTo: entry.contentDirectory)
        self.view.addSubview(webView)
        self.webView = webView
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // The export's own files (its page, media, in-page anchors) stay in the viewer; any other
        // address leaves it.
        if url.isFileURL || url.scheme?.lowercased() == "about" {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        self.openUrl(url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !self.didAppearContent else {
            return
        }
        self.didAppearContent = true
        UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseOut], animations: {
            webView.alpha = 1.0
        })
    }

    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        if let webView = self.webView {
            webView.frame = CGRect(
                origin: CGPoint(x: 0.0, y: navigationBarHeight),
                size: CGSize(width: layout.size.width, height: max(1.0, layout.size.height - navigationBarHeight))
            )
        }
    }
}
