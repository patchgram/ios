import Foundation
import Display
import AsyncDisplayKit

// Building the node for a chat-message preview inside a settings list.
//
// `ChatMessageItemImpl.nodeConfiguredForParams` hands the finished node back through
// `Queue.mainQueue().async`, and `Queue.async` runs its block inline only when it is already on
// that queue. These previews are measured on the list's background layout queue, so the completion
// is deferred and the node is *not* there when the call returns. Reading it straight out of the
// captured variable therefore worked on the main thread and produced nil off it — which, through a
// force unwrap, killed the app with SIGTRAP whenever the preview happened to be laid out
// asynchronously.
//
// So wait for the node when it did not arrive inline. The wait cannot deadlock: the only caller
// that runs on the main queue gets the completion inline and never reaches it. The timeout is a
// backstop — hanging the layout queue would be worse than a blank preview.
func patchgramConfiguredMessagePreviewNode(item: ListViewItem, params: ListViewItemLayoutParams) -> ListViewItemNode {
    var configuredNode: ListViewItemNode?
    let ready = DispatchSemaphore(value: 0)
    item.nodeConfiguredForParams(async: { $0() }, params: params, synchronousLoads: false, neighbors: .none, completion: { node, apply in
        configuredNode = node
        apply().1(ListViewItemApply())
        ready.signal()
    })
    if configuredNode == nil {
        let _ = ready.wait(timeout: .now() + 2.0)
    }
    return configuredNode ?? ListViewItemNode(layerBacked: false)
}
