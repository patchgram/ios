import Foundation
import TelegramCore
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import AppBundle

// Patchgram settings header: the app logo centered, the "Patchgram" wordmark below it
// and the version/build in a muted colour under that. Rendered as a plain (headerless)
// list item so it sits above the first grouped section.
final class PatchgramLogoItem: ListViewItem, ItemListItem {
    let presentationData: ItemListPresentationData
    let title: String
    let version: String?
    let iconSize: CGFloat
    // Space above the icon, inside the item. The list already puts a section inset above
    // this item, so a screen that wants a tighter header passes a smaller value here.
    let topInset: CGFloat
    let imageName: String
    let tintImage: Bool
    public let sectionId: ItemListSectionId
    public let isAlwaysPlain: Bool = true
    public let tag: ItemListItemTag? = nil

    init(presentationData: ItemListPresentationData, title: String, version: String?, iconSize: CGFloat = 96.0, topInset: CGFloat = 24.0, imageName: String = "PatchgramLogo", tintImage: Bool = true, sectionId: ItemListSectionId) {
        self.presentationData = presentationData
        self.title = title
        self.version = version
        self.iconSize = iconSize
        self.topInset = topInset
        self.imageName = imageName
        self.tintImage = tintImage
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramLogoItemNode()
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
            guard let nodeValue = node() as? PatchgramLogoItemNode else {
                assertionFailure()
                return
            }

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

final class PatchgramLogoItemNode: ListViewItemNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let iconNode: ASImageNode
    private let titleNode: TextNode
    private let versionNode: TextNode

    private var item: PatchgramLogoItem?

    // Where the wordmark sits inside the item, so a screen can tell when it has scrolled under the
    // navigation bar and put the same title there instead.
    private(set) var titleFrame = CGRect()

    init() {
        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        self.iconNode.displayWithoutProcessing = true
        self.iconNode.contentMode = .scaleAspectFit

        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentMode = .center
        self.titleNode.contentsScale = UIScreen.main.scale

        self.versionNode = TextNode()
        self.versionNode.isUserInteractionEnabled = false
        self.versionNode.contentMode = .center
        self.versionNode.contentsScale = UIScreen.main.scale

        super.init(layerBacked: false)

        self.addSubnode(self.iconNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.versionNode)
    }

    func asyncLayout() -> (_ item: PatchgramLogoItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeVersionLayout = TextNode.asyncLayout(self.versionNode)

        return { [weak self] item, params, neighbors in
            let iconSize = CGSize(width: item.iconSize, height: item.iconSize)
            let topInset: CGFloat = item.topInset
            let iconTitleSpacing: CGFloat = 14.0
            let titleVersionSpacing: CGFloat = 4.0
            let bottomInset: CGFloat = 22.0

            let constrainedTextSize = CGSize(width: params.width - params.leftInset - params.rightInset - 32.0, height: .greatestFiniteMagnitude)

            let titleAttributedText = NSAttributedString(string: item.title, font: Font.semibold(24.0), textColor: item.presentationData.theme.list.itemPrimaryTextColor)
            let versionAttributedText = item.version.flatMap { value in
                return NSAttributedString(string: value, font: Font.regular(15.0), textColor: item.presentationData.theme.list.itemSecondaryTextColor)
            }

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: titleAttributedText, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: constrainedTextSize, alignment: .center, cutout: nil, insets: UIEdgeInsets()))
            let (versionLayout, versionApply) = makeVersionLayout(TextNodeLayoutArguments(attributedString: versionAttributedText, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: constrainedTextSize, alignment: .center, cutout: nil, insets: UIEdgeInsets()))

            let resolvedTitleVersionSpacing = item.version == nil ? 0.0 : titleVersionSpacing
            let contentHeight = topInset + iconSize.height + iconTitleSpacing + titleLayout.size.height + resolvedTitleVersionSpacing + versionLayout.size.height + bottomInset
            let contentSize = CGSize(width: params.width, height: contentHeight)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)

            return (layout, {
                guard let strongSelf = self else {
                    return
                }
                let themeUpdated = strongSelf.item?.presentationData.theme !== item.presentationData.theme
                let imageUpdated = strongSelf.item?.imageName != item.imageName || strongSelf.item?.tintImage != item.tintImage
                strongSelf.item = item

                if imageUpdated || themeUpdated || strongSelf.iconNode.image == nil {
                    var traits = UIScreen.main.traitCollection
                    if #available(iOS 13.0, *) {
                        traits = UITraitCollection(traitsFrom: [
                            traits,
                            UITraitCollection(userInterfaceStyle: item.presentationData.theme.overallDarkAppearance ? .dark : .light)
                        ])
                    }
                    let image = UIImage(named: item.imageName, in: getAppBundle(), compatibleWith: traits)
                    if item.tintImage {
                        strongSelf.iconNode.image = generateTintedImage(image: image, color: item.presentationData.theme.list.itemPrimaryTextColor)
                    } else {
                        strongSelf.iconNode.image = image
                    }
                }

                let _ = titleApply()
                let _ = versionApply()
                strongSelf.versionNode.isHidden = item.version == nil

                let iconFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((contentSize.width - iconSize.width) / 2.0), y: topInset), size: iconSize)
                strongSelf.iconNode.frame = iconFrame

                let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((contentSize.width - titleLayout.size.width) / 2.0), y: iconFrame.maxY + iconTitleSpacing), size: titleLayout.size)
                strongSelf.titleNode.frame = titleFrame
                strongSelf.titleFrame = titleFrame

                let versionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((contentSize.width - versionLayout.size.width) / 2.0), y: titleFrame.maxY + resolvedTitleVersionSpacing), size: versionLayout.size)
                strongSelf.versionNode.frame = versionFrame
            })
        }
    }
}
