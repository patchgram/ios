import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI

// The top block of an export's page: what was exported. One sticker is shown large; a pack is a grid
// of every sticker in it, the way the pack sheet lays them out. The images are the small first-frame
// previews the export stored, loaded off the main thread.

final class PatchgramStickerDownloadPreviewItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    /// Preview files in display order; a missing file draws an empty cell.
    let imagePaths: [String]
    let isSingle: Bool
    let sectionId: ItemListSectionId

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, imagePaths: [String], isSingle: Bool, sectionId: ItemListSectionId) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.imagePaths = imagePaths
        self.isSingle = isSingle
        self.sectionId = sectionId
    }

    var selectable: Bool {
        return false
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramStickerDownloadPreviewItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? PatchgramStickerDownloadPreviewItemNode {
                let makeLayout = nodeValue.asyncLayout()
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply()
                        })
                    }
                }
            }
        }
    }
}

private let gridInset: CGFloat = 12.0
private let gridSpacing: CGFloat = 6.0
private let preferredCellSide: CGFloat = 64.0
private let singleSide: CGFloat = 200.0

private final class PatchgramStickerDownloadPreviewItemNode: ListViewItemNode {
    private let backgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    private var imageNodes: [ASImageNode] = []
    private var item: PatchgramStickerDownloadPreviewItem?
    private var loadedPaths: [String] = []
    private let loadDisposable = MetaDisposable()

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false
        super.init(layerBacked: false)
        self.addSubnode(self.backgroundNode)
    }

    deinit {
        self.loadDisposable.dispose()
    }

    private static func grid(width: CGFloat, count: Int, isSingle: Bool) -> (columns: Int, cell: CGFloat, height: CGFloat) {
        if isSingle {
            return (1, singleSide, singleSide + gridInset * 2.0)
        }
        let available = max(preferredCellSide, width - gridInset * 2.0)
        let columns = max(1, Int((available + gridSpacing) / (preferredCellSide + gridSpacing)))
        let cell = floor((available - CGFloat(columns - 1) * gridSpacing) / CGFloat(columns))
        let rows = max(1, (count + columns - 1) / columns)
        return (columns, cell, CGFloat(rows) * cell + CGFloat(rows - 1) * gridSpacing + gridInset * 2.0)
    }

    func asyncLayout() -> (_ item: PatchgramStickerDownloadPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { item, params, neighbors in
            let blockWidth = params.width - params.leftInset - params.rightInset
            let grid = PatchgramStickerDownloadPreviewItemNode.grid(width: blockWidth, count: item.imagePaths.count, isSingle: item.isSingle)
            let contentSize = CGSize(width: params.width, height: grid.height)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)

            return (layout, { [weak self] in
                guard let self else {
                    return
                }
                let previousItem = self.item
                self.item = item
                self.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor

                let hasCorners = itemListHasRoundedBlockLayout(params)
                if self.maskNode.supernode == nil {
                    self.addSubnode(self.maskNode)
                }
                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: true, bottom: true, glass: item.systemStyle == .glass) : nil
                self.backgroundNode.frame = CGRect(origin: CGPoint(), size: contentSize)
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

                while self.imageNodes.count < item.imagePaths.count {
                    let imageNode = ASImageNode()
                    imageNode.displaysAsynchronously = false
                    imageNode.contentMode = .scaleAspectFit
                    imageNode.isUserInteractionEnabled = false
                    self.insertSubnode(imageNode, belowSubnode: self.maskNode)
                    self.imageNodes.append(imageNode)
                }
                while self.imageNodes.count > item.imagePaths.count {
                    self.imageNodes.removeLast().removeFromSupernode()
                }

                let gridWidth = CGFloat(grid.columns) * grid.cell + CGFloat(grid.columns - 1) * gridSpacing
                let originX = params.leftInset + floor((blockWidth - gridWidth) / 2.0)
                for (index, imageNode) in self.imageNodes.enumerated() {
                    let row = index / grid.columns
                    let column = index % grid.columns
                    imageNode.frame = CGRect(origin: CGPoint(x: originX + CGFloat(column) * (grid.cell + gridSpacing), y: gridInset + CGFloat(row) * (grid.cell + gridSpacing)), size: CGSize(width: grid.cell, height: grid.cell))
                }

                if previousItem?.imagePaths != item.imagePaths || self.loadedPaths != item.imagePaths {
                    self.loadedPaths = item.imagePaths
                    let paths = item.imagePaths
                    self.loadDisposable.set((Signal<[UIImage?], NoError> { subscriber in
                        subscriber.putNext(paths.map { UIImage(contentsOfFile: $0) })
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    |> runOn(Queue.concurrentDefaultQueue())
                    |> deliverOnMainQueue).start(next: { [weak self] images in
                        guard let self, self.loadedPaths == paths else {
                            return
                        }
                        for (index, image) in images.enumerated() where index < self.imageNodes.count {
                            self.imageNodes[index].image = image
                        }
                    }))
                }
            })
        }
    }
}
