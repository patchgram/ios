import Foundation
import CoreGraphics

// Stand-ins only for UIKit/SceneKit and component storage. The visibility decisions,
// propagation and renderer playback assignments are extracted from production files.
class UIView {
    var subviews: [UIView] = []
    var superview: UIView?
}
final class Scene { var isPaused = false }
final class Renderer { var isPlaying = false }
final class PatchgramRedo3DView: UIView {
    var requestedVisible = true
    var playbackActive: Bool?
    var modelInstalled = true
    var content: Bool? { modelInstalled ? true : nil }
    var window: Bool? = nil
    var isHidden = false
    var applicationInForeground = true
    var interactionActive = false
    let scene = Scene()
    let sceneView: Renderer? = Renderer()
    func resetInteraction() { interactionActive = false }
    func updateIsVisible(_ visible: Bool) {
        requestedVisible = visible
        updatePlayback()
    }
    func updatePlayback() {
        // PLAYBACK
    }
}
final class ComponentView { var view: UIView?; init(_ view: UIView) { self.view = view } }
final class GiftsListView {
    var isPaneVisible = true
    var starsItems: [Int: (Int?, ComponentView)] = [:]
    func updateIsVisible(_ visible: Bool) {
        // LIST_VISIBILITY
    }
    func updateRedoVisibility(itemView: UIView) {
        // CELL_VISIBILITY
    }
    func addCell(_ visibleItem: ComponentView, id: Int) {
        // NEW_CELL
        starsItems[id] = (nil, visibleItem)
    }
}
class PaneNode { var supernode: Bool? = nil }
final class PeerInfoGiftsPaneNode: PaneNode {
    let giftsListView = GiftsListView()
    func updateIsVisible(_ visible: Bool) {
        // PANE_VISIBILITY
    }
}
final class Pane {
    let node: PaneNode
    init(_ node: PaneNode) { self.node = node }
}
enum ContainedViewLayoutTransition { case immediate }
final class Container {
    var currentPanes: [Int: Pane] = [:]
    var transitionFraction: CGFloat = 0.0
    func insertSubnode(_ node: PaneNode, at: Int) { node.supernode = true }
    func layout(selected: Int) {
        let availablePanes = [0, 1, 2]
        let updatedCurrentIndex: Int? = selected
        let size = CGSize(width: 390.0, height: 844.0)
        let paneFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: size)
        let paneDefaultTransition = ContainedViewLayoutTransition.immediate
        // LAYOUT
    }
}

var failures: [String] = []
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures.append(message) }
}
func cell(_ list: GiftsListView, id: Int) -> PatchgramRedo3DView {
    let model = PatchgramRedo3DView()
    let view = UIView()
    view.subviews = [model]
    list.addCell(ComponentView(view), id: id)
    model.window = true
    model.updatePlayback()
    return model
}
let container = Container()
let gifts = PeerInfoGiftsPaneNode()
container.currentPanes = [0: Pane(PaneNode()), 1: Pane(gifts), 2: Pane(PaneNode())]
let model = cell(gifts.giftsListView, id: 1)
container.layout(selected: 0)
check(!model.sceneView!.isPlaying && model.scene.isPaused, "preloaded adjacent Gifts pane must pause Redo")
let newModel = cell(gifts.giftsListView, id: 2)
check(!newModel.sceneView!.isPlaying, "new cell in an offscreen Gifts pane must start paused")
container.transitionFraction = -0.25
container.layout(selected: 0)
check(model.sceneView!.isPlaying && newModel.sceneView!.isPlaying, "partially revealed Gifts pane must play during swipe")
container.transitionFraction = 0.0
container.layout(selected: 0)
check(!model.sceneView!.isPlaying && !newModel.sceneView!.isPlaying, "cancelled swipe must pause both Redo cells")
container.layout(selected: 1)
check(model.sceneView!.isPlaying && newModel.sceneView!.isPlaying, "selected Gifts pane must resume existing Redo cells")
container.layout(selected: 2)
check(!model.sceneView!.isPlaying, "leaving Gifts for either neighboring tab must pause")
container.transitionFraction = 0.5
container.layout(selected: 2)
check(model.sceneView!.isPlaying, "swiping back from the right must resume Redo")
model.applicationInForeground = false
model.updatePlayback()
check(!model.sceneView!.isPlaying, "pane visibility must preserve app background pause")
model.applicationInForeground = true
model.window = nil
model.updatePlayback()
check(!model.sceneView!.isPlaying, "pane visibility must preserve detached view pause")
let loading = PatchgramRedo3DView()
loading.modelInstalled = false
loading.window = true
loading.updatePlayback()
check(!loading.sceneView!.isPlaying && loading.scene.isPaused, "visible Redo waits until the model is installed")
loading.modelInstalled = true
loading.updatePlayback()
check(loading.sceneView!.isPlaying && !loading.scene.isPaused, "model installation resumes a visible Redo")
let standalone = GiftsListView()
check(cell(standalone, id: 1).sceneView!.isPlaying, "standalone gift lists retain their visible default")
if !failures.isEmpty {
    for failure in failures { print("FAIL: \(failure)") }
    exit(1)
}
print("PASS: Redo pane visibility (12 scenarios)")
