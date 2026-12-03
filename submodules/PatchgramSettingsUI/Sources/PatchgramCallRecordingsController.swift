import Foundation
import UIKit
import AVFoundation
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import ItemListPeerItem
import PatchgramCallRecording
import ContextUI
import PatchgramDesignCore
import AppBundle

private struct PatchgramRecordingsState: Equatable {
    var editing: Bool = false
    var selectedIds: Set<String> = Set()
    // The recording whose inline player bar is shown at the top of the list.
    var playingId: String?
}

// One recording being played inline: an AVAudioPlayer over the decrypted copy, holding the shared
// audio session for as long as it lives. The player bar's node polls this for position/state.
private final class PatchgramRecordingPlayback: NSObject {
    let info: PatchgramCallRecordingInfo
    private var player: AVAudioPlayer?
    private var audioSessionDisposable: Disposable?

    init(context: AccountContext, info: PatchgramCallRecordingInfo, url: URL) {
        self.info = info
        super.init()

        self.player = try? AVAudioPlayer(contentsOf: url)
        self.player?.prepareToPlay()
        self.audioSessionDisposable = context.sharedContext.mediaManager.audioSession.push(audioSessionType: .play(mixWithOthers: true), activate: { [weak self] _ in
            Queue.mainQueue().async {
                self?.player?.play()
            }
        }, deactivate: { [weak self] _ in
            return Signal { subscriber in
                Queue.mainQueue().async {
                    self?.player?.pause()
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        })
    }

    var isPlaying: Bool {
        return self.player?.isPlaying ?? false
    }

    var duration: Double {
        let value = self.player?.duration ?? 0.0
        return value > 0.0 ? value : self.info.duration
    }

    var position: Double {
        return self.player?.currentTime ?? 0.0
    }

    func togglePlayPause() {
        guard let player = self.player else {
            return
        }
        if player.isPlaying {
            player.pause()
        } else {
            player.play()
        }
    }

    func seek(to seconds: Double) {
        guard let player = self.player else {
            return
        }
        player.currentTime = max(0.0, min(seconds, max(0.0, self.duration - 0.05)))
    }

    func skip(_ delta: Double) {
        self.seek(to: self.position + delta)
    }

    func stop() {
        self.player?.stop()
        self.player = nil
        self.audioSessionDisposable?.dispose()
        self.audioSessionDisposable = nil
    }
}

// The saved voice-capture mode's label ("Only me" / "Only interlocutor" / "Everyone"), or nil for
// recordings saved before the mode was stored.
private func patchgramRecordingCaptureText(_ info: PatchgramCallRecordingInfo) -> String? {
    guard let capture = info.voiceCapture, let mode = PatchgramCallRecordingVoiceCapture(rawValue: capture) else {
        return nil
    }
    return mode.displayName
}

// Caption used when sending a recording: date, time, duration and (when known) capture type on the
// first line; the peer's id — plus @username when there is one — on the second.
// `username` is the live peer's resolved username (preferred, so it also covers older recordings that
// predate username capture and multi-username peers); it falls back to the value stored at record time.
// The id printed is the plain user id, decoded from the stored namespaced value (info.peerId is the
// PeerId.toInt64() form, used for peer lookups — NOT the bare user id).
private func patchgramRecordingCaption(for info: PatchgramCallRecordingInfo, username: String?) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    var line = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(info.date)))
    line += "  ·  " + patchgramFormatRecordingDuration(info.duration)
    if let captureText = patchgramRecordingCaptureText(info) {
        line += "  ·  " + captureText
    }
    let plainId = EnginePeer.Id(info.peerId).id._internalGetInt64Value()
    if info.isGroupCall == true {
        // Group call: the peer id is the hosting chat, and the participants are listed below.
        var groupLines = "chat id: \(plainId)"
        let participants = info.participants ?? []
        if !participants.isEmpty {
            let list = participants.map { p -> String in
                let handle = (p.username.flatMap { $0.isEmpty ? nil : "@\($0)" }) ?? p.name
                return "\(handle) (id: \(p.peerId))"
            }.joined(separator: ", ")
            groupLines += "\nPeople's: \(list)"
        }
        return line + "\n" + groupLines
    }
    var peerLine = "id: \(plainId)"
    let effectiveUsername = (username.flatMap { $0.isEmpty ? nil : $0 }) ?? info.peerUsername
    if let effectiveUsername, !effectiveUsername.isEmpty {
        peerLine += "  ·  @" + effectiveUsername
    }
    return line + "\n" + peerLine
}

private func patchgramRecordingFileTuple(for info: PatchgramCallRecordingInfo, username: String?) -> (path: String, fileName: String, mimeType: String, caption: String?)? {
    // Recordings are stored encrypted; sending one needs a readable copy, which the store makes in
    // a cache directory it purges.
    guard let url = PatchgramCallRecordingStore.decryptedURL(for: info) else {
        return nil
    }
    let mimeType = info.format == "wav" ? "audio/wav" : "audio/mp4"
    let baseName = info.peerName.isEmpty ? "Call recording" : info.peerName.replacingOccurrences(of: "/", with: "-")
    return (path: url.path, fileName: "\(baseName).\(info.format)", mimeType: mimeType, caption: patchgramRecordingCaption(for: info, username: username))
}

// A neutral avatar for group-call recordings: a gray circle with the Manage-list-accounts glyph.
private let patchgramGroupCallAvatarImageValue: UIImage? = {
    let size = CGSize(width: 40.0, height: 40.0)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in
        UIColor(rgb: 0x8E8E93).setFill()
        UIBezierPath(ovalIn: CGRect(origin: CGPoint(), size: size)).fill()
        if let logo = generateTintedImage(image: UIImage(bundleImageName: "PatchgramMenuManageAccounts"), color: .white) {
            let inset: CGFloat = 9.0
            logo.draw(in: CGRect(x: inset, y: inset, width: size.width - inset * 2.0, height: size.height - inset * 2.0))
        }
    }
}()

private func patchgramGroupCallAvatarImage() -> UIImage? {
    return patchgramGroupCallAvatarImageValue
}

// A synthetic "Group Call" peer so the row uses the same ItemListPeerItem layout as 1:1 recordings
// (avatar + name + subtitle, correctly aligned); its avatar is replaced via customAvatarIcon.
private func patchgramGroupCallSyntheticPeer() -> EnginePeer {
    return EnginePeer(TelegramGroup(
        id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(1)),
        title: patchgramLocalized("Group Call"),
        photo: [],
        participantCount: 0,
        role: .member,
        membership: .Member,
        flags: [],
        defaultBannedRights: nil,
        migrationReference: nil,
        creationDate: 0,
        version: 0
    ))
}

private final class PatchgramRecordingsArguments {
    let openMenu: (PatchgramCallRecordingInfo, EnginePeer?) -> Void
    let playRecording: (PatchgramCallRecordingInfo) -> Void
    let currentPlayback: () -> PatchgramRecordingPlayback?
    let toggleSelection: (String) -> Void
    let shareSelected: () -> Void
    let sendSelected: () -> Void
    let deleteSelected: () -> Void

    init(openMenu: @escaping (PatchgramCallRecordingInfo, EnginePeer?) -> Void, playRecording: @escaping (PatchgramCallRecordingInfo) -> Void, currentPlayback: @escaping () -> PatchgramRecordingPlayback?, toggleSelection: @escaping (String) -> Void, shareSelected: @escaping () -> Void, sendSelected: @escaping () -> Void, deleteSelected: @escaping () -> Void) {
        self.openMenu = openMenu
        self.playRecording = playRecording
        self.currentPlayback = currentPlayback
        self.toggleSelection = toggleSelection
        self.shareSelected = shareSelected
        self.sendSelected = sendSelected
        self.deleteSelected = deleteSelected
    }
}

// The inline player bar shown above the list while a recording plays: title, ±10 s skips,
// play/pause and a scrubber. Playback state lives in PatchgramRecordingPlayback (owned by the
// controller); the node polls it a few times a second, like the soundpad's now-playing bar.
private final class PatchgramRecordingPlayerItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let title: String
    let getPlayback: () -> PatchgramRecordingPlayback?
    let sectionId: ItemListSectionId

    let selectable: Bool = false

    init(theme: PresentationTheme, title: String, getPlayback: @escaping () -> PatchgramRecordingPlayback?, sectionId: ItemListSectionId) {
        self.theme = theme
        self.title = title
        self.getPlayback = getPlayback
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramRecordingPlayerItemNode()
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
            if let nodeValue = node() as? PatchgramRecordingPlayerItemNode {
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

private final class PatchgramRecordingPlayerItemNode: ListViewItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode

    private let titleNode: TextNode

    // UIKit controls, created on first apply (node construction runs off the main thread).
    private var backButton: UIButton?
    private var playPauseButton: UIButton?
    private var forwardButton: UIButton?
    private var scrubber: UISlider?
    private var elapsedLabel: UILabel?
    private var totalLabel: UILabel?

    private var item: PatchgramRecordingPlayerItem?
    private var pollTimer: Foundation.Timer?
    private var isScrubbing = false
    private var currentPlayPauseIconName: String?

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false

        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentsScale = UIScreen.main.scale

        super.init(layerBacked: false)

        self.addSubnode(self.titleNode)
    }

    deinit {
        self.pollTimer?.invalidate()
    }

    private static func formatTime(_ value: Double) -> String {
        let total = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func ensureControls(theme: PresentationTheme) {
        guard self.playPauseButton == nil else {
            return
        }
        let makeButton = { (systemName: String, action: Selector) -> UIButton in
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: systemName), for: .normal)
            button.tintColor = theme.list.itemAccentColor
            button.addTarget(self, action: action, for: .touchUpInside)
            self.view.addSubview(button)
            return button
        }
        self.backButton = makeButton("gobackward.10", #selector(self.backPressed))
        self.playPauseButton = makeButton("play.fill", #selector(self.playPausePressed))
        self.forwardButton = makeButton("goforward.10", #selector(self.forwardPressed))

        let scrubber = UISlider()
        // A horizontal drag on the thumb is otherwise taken by the screen's swipe-back, which
        // cancels the slider's tracking and snaps it back to the playback position.
        scrubber.disablesInteractiveTransitionGestureRecognizer = true
        scrubber.minimumTrackTintColor = theme.list.itemAccentColor
        scrubber.maximumTrackTintColor = theme.list.itemSecondaryTextColor.withAlphaComponent(0.3)
        scrubber.addTarget(self, action: #selector(self.scrubberChanged(_:)), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(self.scrubberTouchDown), for: .touchDown)
        scrubber.addTarget(self, action: #selector(self.scrubberTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        // UISlider only moves from its thumb; a tap anywhere on the track jumps there.
        scrubber.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.scrubberTapped(_:))))
        self.view.addSubview(scrubber)
        self.scrubber = scrubber

        for keyPath in [\PatchgramRecordingPlayerItemNode.elapsedLabel, \PatchgramRecordingPlayerItemNode.totalLabel] {
            let label = UILabel()
            label.font = Font.regular(12.0)
            label.textColor = theme.list.itemSecondaryTextColor
            self.view.addSubview(label)
            self[keyPath: keyPath] = label
        }
        self.totalLabel?.textAlignment = .right

        self.pollTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true, block: { [weak self] _ in
            self?.updatePlaybackViews()
        })
        self.updatePlaybackViews()
    }

    @objc private func backPressed() {
        self.item?.getPlayback()?.skip(-10.0)
        self.updatePlaybackViews()
    }

    @objc private func forwardPressed() {
        self.item?.getPlayback()?.skip(10.0)
        self.updatePlaybackViews()
    }

    @objc private func playPausePressed() {
        self.item?.getPlayback()?.togglePlayPause()
        self.updatePlaybackViews()
    }

    @objc private func scrubberTouchDown() {
        self.isScrubbing = true
    }

    @objc private func scrubberTouchUp() {
        self.isScrubbing = false
    }

    @objc private func scrubberTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let slider = self.scrubber else {
            return
        }
        let track = slider.trackRect(forBounds: slider.bounds)
        guard track.width > 0.0 else {
            return
        }
        let fraction = max(0.0, min(1.0, (recognizer.location(in: slider).x - track.minX) / track.width))
        slider.setValue(Float(fraction), animated: true)
        self.scrubberChanged(slider)
    }

    @objc private func scrubberChanged(_ slider: UISlider) {
        guard let playback = self.item?.getPlayback() else {
            return
        }
        playback.seek(to: Double(slider.value) * playback.duration)
        self.updatePlaybackViews()
    }

    private func updatePlaybackViews() {
        let playback = self.item?.getPlayback()
        let isPlaying = playback?.isPlaying ?? false
        let duration = playback?.duration ?? 0.0
        let position = playback?.position ?? 0.0

        let iconName = isPlaying ? "pause.fill" : "play.fill"
        if iconName != self.currentPlayPauseIconName {
            self.currentPlayPauseIconName = iconName
            self.playPauseButton?.setImage(UIImage(systemName: iconName), for: .normal)
        }
        self.elapsedLabel?.text = PatchgramRecordingPlayerItemNode.formatTime(position)
        self.totalLabel?.text = PatchgramRecordingPlayerItemNode.formatTime(duration)
        if !self.isScrubbing {
            self.scrubber?.value = duration > 0.0 ? Float(position / duration) : 0.0
        }
    }

    func asyncLayout() -> (_ item: PatchgramRecordingPlayerItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)

        return { item, params, neighbors in
            let verticalInset: CGFloat = 4.0
            let leftInset: CGFloat = 16.0 + params.leftInset
            let rightInset: CGFloat = params.rightInset + 16.0

            let titleAttributedString = NSAttributedString(string: item.title, font: Font.semibold(15.0), textColor: item.theme.list.itemPrimaryTextColor)
            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: titleAttributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let contentSize = CGSize(width: params.width, height: 72.0 + verticalInset * 2.0)
            let separatorHeight = UIScreenPixel

            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)

            return (layout, { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item

                strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor

                let _ = titleApply()

                if strongSelf.backgroundNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.backgroundNode, at: 0)
                }
                if strongSelf.topStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.topStripeNode, at: 1)
                }
                if strongSelf.bottomStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 2)
                }
                if strongSelf.maskNode.supernode == nil {
                    strongSelf.addSubnode(strongSelf.maskNode)
                }

                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                switch neighbors.top {
                case .sameSection(false):
                    strongSelf.topStripeNode.isHidden = true
                default:
                    hasTopCorners = true
                    strongSelf.topStripeNode.isHidden = hasCorners
                }
                switch neighbors.bottom {
                case .sameSection(false):
                    strongSelf.bottomStripeNode.isHidden = false
                default:
                    hasBottomCorners = true
                    strongSelf.bottomStripeNode.isHidden = hasCorners
                }
                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: true) : nil

                strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: contentSize.height - separatorHeight), size: CGSize(width: params.width - params.rightInset - 16.0, height: separatorHeight))

                strongSelf.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: 8.0 + verticalInset), size: titleLayout.size)

                strongSelf.ensureControls(theme: item.theme)

                let controlsY: CGFloat = 30.0 + verticalInset
                let controlsHeight: CGFloat = 36.0
                let buttonSize: CGFloat = 36.0
                var controlX = leftInset - 8.0
                for button in [strongSelf.backButton, strongSelf.playPauseButton, strongSelf.forwardButton] {
                    button?.frame = CGRect(origin: CGPoint(x: controlX, y: controlsY), size: CGSize(width: buttonSize, height: controlsHeight))
                    button?.tintColor = item.theme.list.itemAccentColor
                    controlX += buttonSize
                }
                controlX += 4.0
                let timeWidth: CGFloat = 38.0
                strongSelf.elapsedLabel?.frame = CGRect(origin: CGPoint(x: controlX, y: controlsY), size: CGSize(width: timeWidth, height: controlsHeight))
                strongSelf.elapsedLabel?.textColor = item.theme.list.itemSecondaryTextColor
                strongSelf.totalLabel?.frame = CGRect(origin: CGPoint(x: params.width - rightInset - timeWidth, y: controlsY), size: CGSize(width: timeWidth, height: controlsHeight))
                strongSelf.totalLabel?.textColor = item.theme.list.itemSecondaryTextColor
                let scrubberX = controlX + timeWidth + 6.0
                strongSelf.scrubber?.frame = CGRect(origin: CGPoint(x: scrubberX, y: controlsY), size: CGSize(width: params.width - rightInset - timeWidth - 6.0 - scrubberX, height: controlsHeight))
                strongSelf.scrubber?.minimumTrackTintColor = item.theme.list.itemAccentColor

                strongSelf.updatePlaybackViews()
            })
        }
    }

    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}

private enum PatchgramRecordingsSection: Int32 {
    case recordings
    case actions
}

// Per-row tag so the recording's menu can be anchored to its cell.
private struct PatchgramRecordingRowTag: ItemListItemTag {
    let id: String

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramRecordingRowTag {
            return self.id == other.id
        }
        return false
    }
}

private final class PatchgramRecordingsContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    init(sourceView: UIView) {
        self.sourceView = sourceView
    }
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private func patchgramFormatRecordingDuration(_ duration: Double) -> String {
    let total = Int(duration.rounded())
    let minutes = total / 60
    let seconds = total % 60
    return String(format: "%d:%02d", minutes, seconds)
}

private enum PatchgramRecordingsEntry: ItemListNodeEntry {
    case empty(String)
    case player(info: PatchgramCallRecordingInfo)
    case recording(index: Int, context: AccountContext, peer: EnginePeer?, info: PatchgramCallRecordingInfo, subtitle: String, editing: Bool, selected: Bool)
    case shareSelected(Int)
    case sendSelected(Int)
    case deleteSelected(Int)

    var section: ItemListSectionId {
        switch self {
        case .empty, .player, .recording:
            return PatchgramRecordingsSection.recordings.rawValue
        case .shareSelected, .sendSelected, .deleteSelected:
            return PatchgramRecordingsSection.actions.rawValue
        }
    }

    // Identity is keyed on the recording's unique id (not its list index) so that deleting one recording
    // doesn't shift every other row's identity. Index-based identity made the list diff reuse a node for a
    // *different* recording after a deletion, which dropped the reused row's avatar until re-entering the
    // screen. Ordering is handled separately by `sortIndex`.
    var stableId: AnyHashable {
        switch self {
        case .empty:
            return "empty"
        case .player:
            return "player"
        case let .recording(_, _, _, info, _, _, _):
            return "recording_\(info.id)"
        case .shareSelected:
            return "shareSelected"
        case .sendSelected:
            return "sendSelected"
        case .deleteSelected:
            return "deleteSelected"
        }
    }

    // Sort key: keeps recordings in the store's newest-first order and the action rows at the bottom.
    private var sortIndex: Int32 {
        switch self {
        case .empty:
            return 0
        case .player:
            return 0
        case let .recording(index, _, _, _, _, _, _):
            return Int32(1 + index)
        case .shareSelected:
            return 1_000_000
        case .sendSelected:
            return 1_000_001
        case .deleteSelected:
            return 1_000_002
        }
    }

    static func <(lhs: PatchgramRecordingsEntry, rhs: PatchgramRecordingsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    static func ==(lhs: PatchgramRecordingsEntry, rhs: PatchgramRecordingsEntry) -> Bool {
        switch lhs {
        case let .empty(lhsText):
            if case let .empty(rhsText) = rhs, lhsText == rhsText {
                return true
            }
            return false
        case let .player(lhsInfo):
            if case let .player(rhsInfo) = rhs, lhsInfo == rhsInfo {
                return true
            }
            return false
        case let .recording(lhsIndex, lhsContext, lhsPeer, lhsInfo, lhsSubtitle, lhsEditing, lhsSelected):
            if case let .recording(rhsIndex, rhsContext, rhsPeer, rhsInfo, rhsSubtitle, rhsEditing, rhsSelected) = rhs, lhsIndex == rhsIndex, lhsContext === rhsContext, lhsPeer == rhsPeer, lhsInfo == rhsInfo, lhsSubtitle == rhsSubtitle, lhsEditing == rhsEditing, lhsSelected == rhsSelected {
                return true
            }
            return false
        case let .shareSelected(lhsCount):
            if case let .shareSelected(rhsCount) = rhs, lhsCount == rhsCount {
                return true
            }
            return false
        case let .sendSelected(lhsCount):
            if case let .sendSelected(rhsCount) = rhs, lhsCount == rhsCount {
                return true
            }
            return false
        case let .deleteSelected(lhsCount):
            if case let .deleteSelected(rhsCount) = rhs, lhsCount == rhsCount {
                return true
            }
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramRecordingsArguments
        switch self {
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .player(info):
            let title = info.isGroupCall == true ? patchgramLocalized("Group Call") : (info.peerName.isEmpty ? "Unknown" : info.peerName)
            return PatchgramRecordingPlayerItem(theme: presentationData.theme, title: title, getPlayback: {
                return arguments.currentPlayback()
            }, sectionId: self.section)
        case let .recording(_, context, peer, info, subtitle, editing, selected):
            if info.isGroupCall == true {
                // Group-call recording: no single interlocutor — a synthetic "Group Call" peer keeps the
                // same peer-row layout/alignment as 1:1 rows, with a neutral gray avatar.
                return ItemListPeerItem(
                    presentationData: presentationData,
                    systemStyle: .glass,
                    dateTimeFormat: PresentationDateTimeFormat(),
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    context: context,
                    peer: patchgramGroupCallSyntheticPeer(),
                    customAvatarIcon: patchgramGroupCallAvatarImage(),
                    presence: nil,
                    text: .text(subtitle, .secondary),
                    label: .none,
                    editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                    switchValue: editing ? ItemListPeerItemSwitch(value: selected, style: .leftCheck, isEnabled: true) : nil,
                    enabled: true,
                    selectable: true,
                    highlightable: true,
                    sectionId: self.section,
                    action: {
                        if editing {
                            arguments.toggleSelection(info.id)
                        } else {
                            // Tap plays inline; the actions moved to a long-press context menu.
                            arguments.playRecording(info)
                        }
                    },
                    setPeerIdWithRevealedOptions: { _, _ in },
                    removePeer: { _ in },
                    contextAction: editing ? nil : { _, _ in
                        arguments.openMenu(info, nil)
                    },
                    tag: PatchgramRecordingRowTag(id: info.id)
                )
            } else if let peer {
                return ItemListPeerItem(
                    presentationData: presentationData,
                    systemStyle: .glass,
                    dateTimeFormat: PresentationDateTimeFormat(),
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    context: context,
                    peer: peer,
                    presence: nil,
                    text: .text(subtitle, .secondary),
                    label: .none,
                    editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                    switchValue: editing ? ItemListPeerItemSwitch(value: selected, style: .leftCheck, isEnabled: true) : nil,
                    enabled: true,
                    selectable: true,
                    highlightable: true,
                    sectionId: self.section,
                    action: {
                        if editing {
                            arguments.toggleSelection(info.id)
                        } else {
                            arguments.playRecording(info)
                        }
                    },
                    setPeerIdWithRevealedOptions: { _, _ in },
                    removePeer: { _ in },
                    contextAction: editing ? nil : { _, _ in
                        arguments.openMenu(info, peer)
                    },
                    tag: PatchgramRecordingRowTag(id: info.id)
                )
            } else {
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: info.peerName.isEmpty ? "Unknown" : info.peerName, label: subtitle, labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                    if editing {
                        arguments.toggleSelection(info.id)
                    } else {
                        arguments.openMenu(info, nil)
                    }
                }, tag: PatchgramRecordingRowTag(id: info.id))
            }
        case let .shareSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Export selected (%d)", count), kind: count > 0 ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.shareSelected()
            })
        case let .sendSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Send selected (%d)", count), kind: count > 0 ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.sendSelected()
            })
        case let .deleteSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Delete selected (%d)", count), kind: count > 0 ? .destructive : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.deleteSelected()
            })
        }
    }
}

// A synthetic user peer for a captured participant whose real peer isn't cached locally, so the row
// still shows the recorded name + username (with an initials avatar).
private func patchgramParticipantSyntheticPeer(_ participant: PatchgramCallParticipant) -> EnginePeer {
    return EnginePeer(TelegramUser(
        id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(participant.peerId)),
        accessHash: nil,
        firstName: participant.name.isEmpty ? nil : participant.name,
        lastName: nil,
        username: participant.username,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    ))
}

private enum PatchgramParticipantsSection: Int32 {
    case participants
}

private final class PatchgramParticipantsArguments {
    let openPeer: (EnginePeer) -> Void
    init(openPeer: @escaping (EnginePeer) -> Void) {
        self.openPeer = openPeer
    }
}

private enum PatchgramParticipantsEntry: ItemListNodeEntry {
    case empty(String)
    case participant(index: Int, context: AccountContext, peer: EnginePeer, subtitle: String)

    var section: ItemListSectionId {
        return PatchgramParticipantsSection.participants.rawValue
    }

    var stableId: Int32 {
        switch self {
        case .empty:
            return 0
        case let .participant(index, _, _, _):
            return Int32(index + 1)
        }
    }

    static func ==(lhs: PatchgramParticipantsEntry, rhs: PatchgramParticipantsEntry) -> Bool {
        switch lhs {
        case let .empty(text):
            if case .empty(text) = rhs { return true } else { return false }
        case let .participant(lIndex, lContext, lPeer, lSubtitle):
            if case let .participant(rIndex, rContext, rPeer, rSubtitle) = rhs, lIndex == rIndex, lContext === rContext, lPeer == rPeer, lSubtitle == rSubtitle {
                return true
            }
            return false
        }
    }

    static func <(lhs: PatchgramParticipantsEntry, rhs: PatchgramParticipantsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramParticipantsArguments
        switch self {
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .participant(_, context, peer, subtitle):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: context,
                peer: peer,
                presence: nil,
                text: .text(subtitle, .secondary),
                label: .none,
                editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                switchValue: nil,
                enabled: true,
                selectable: true,
                sectionId: self.section,
                action: {
                    arguments.openPeer(peer)
                },
                setPeerIdWithRevealedOptions: { _, _ in },
                removePeer: { _ in }
            )
        }
    }
}

// The "View people's" screen: everyone captured in a group-call recording, shown like the recordings
// rows but with each participant's id + @username as the subtitle.
func patchgramGroupCallParticipantsController(context: AccountContext, info: PatchgramCallRecordingInfo) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?

    let participants = info.participants ?? []
    let peerIds = participants.map { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value($0.peerId)) }

    let arguments = PatchgramParticipantsArguments(openPeer: { peer in
        Task { @MainActor in
            if let infoController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil) {
                pushControllerImpl?(infoController)
            }
        }
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.engine.data.get(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
    )
    |> deliverOnMainQueue
    |> map { presentationData, peerMap -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [PatchgramParticipantsEntry] = []
        if participants.isEmpty {
            entries.append(.empty(patchgramLocalized("No participants were captured for this recording.")))
        } else {
            for (index, participant) in participants.enumerated() {
                let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(participant.peerId))
                let peer = (peerMap[peerId] ?? nil) ?? patchgramParticipantSyntheticPeer(participant)
                var subtitle = "id: \(participant.peerId)"
                if let username = participant.username, !username.isEmpty {
                    subtitle += "   @\(username)"
                }
                entries.append(.participant(index: index, context: context, peer: peer, subtitle: subtitle))
            }
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("People's")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    return controller
}

func patchgramCallRecordingsController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var shareFilesImpl: (([(url: URL, fileName: String, mimeType: String)]) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var findRowNode: ((String) -> ASDisplayNode?)?
    var sendFilesImpl: (([(path: String, fileName: String, mimeType: String, caption: String?)]) -> Void)?

    let stateValue = Atomic<PatchgramRecordingsState>(value: PatchgramRecordingsState())
    let statePromise = ValuePromise<PatchgramRecordingsState>(PatchgramRecordingsState(), ignoreRepeated: true)
    let updateState: ((PatchgramRecordingsState) -> PatchgramRecordingsState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    // Live peer usernames (resolved via addressName) keyed by the stored peerId, refreshed whenever the
    // list re-renders, so send captions show the current @handle even for older recordings.
    let recordingUsernamesValue = Atomic<[Int64: String]>(value: [:])

    let recordingsPromise = ValuePromise<[PatchgramCallRecordingInfo]>(PatchgramCallRecordingStore.list(), ignoreRepeated: false)
    let reload: () -> Void = {
        recordingsPromise.set(PatchgramCallRecordingStore.list())
    }

    // Finish anything a killed process left unmixed, then show it.
    PatchgramCallRecordingSalvage.run(completion: {
        reload()
    })

    // The inline playback session. Tapping a row starts (or pauses) it; the player bar entry at the
    // top of the list polls it for state.
    let playbackValue = Atomic<PatchgramRecordingPlayback?>(value: nil)
    let stopPlayback: () -> Void = {
        playbackValue.swap(nil)?.stop()
        updateState { current in
            var current = current
            current.playingId = nil
            return current
        }
    }
    let playRecording: (PatchgramCallRecordingInfo) -> Void = { info in
        if let current = playbackValue.with({ $0 }), current.info.id == info.id {
            current.togglePlayPause()
            return
        }
        // Decrypting an hour-long WAV is real work; keep it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let url = PatchgramCallRecordingStore.decryptedURL(for: info)
            Queue.mainQueue().async {
                guard let url else {
                    return
                }
                playbackValue.swap(PatchgramRecordingPlayback(context: context, info: info, url: url))?.stop()
                updateState { current in
                    var current = current
                    current.playingId = info.id
                    return current
                }
            }
        }
    }

    let dateFormatter = DateFormatter()
    dateFormatter.dateStyle = .medium
    dateFormatter.timeStyle = .short

    let shareRecordings: ([(url: URL, fileName: String, mimeType: String)]) -> Void = { files in
        guard !files.isEmpty else {
            return
        }
        shareFilesImpl?(files)
    }

    let arguments = PatchgramRecordingsArguments(openMenu: { info, peer in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

        let doShare: () -> Void = {
            guard let file = patchgramRecordingFileTuple(for: info, username: peer?.addressName) else {
                return
            }
            shareRecordings([(url: URL(fileURLWithPath: file.path), fileName: file.fileName, mimeType: file.mimeType)])
        }
        let doSend: () -> Void = {
            guard let file = patchgramRecordingFileTuple(for: info, username: peer?.addressName) else {
                return
            }
            sendFilesImpl?([file])
        }
        let doDelete: () -> Void = {
            if stateValue.with({ $0.playingId }) == info.id {
                stopPlayback()
            }
            PatchgramCallRecordingStore.delete(info)
            reload()
        }
        let doViewProfile: () -> Void = {
            guard let peer else {
                return
            }
            Task { @MainActor in
                if let infoController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil) {
                    pushControllerImpl?(infoController)
                }
            }
        }
        let doViewPeople: () -> Void = {
            pushControllerImpl?(patchgramGroupCallParticipantsController(context: context, info: info))
        }
        let isGroupCall = info.isGroupCall == true

        if !PatchgramDesign.isLegacyDesignEnabled, let node = findRowNode?(info.id) {
            var items: [ContextMenuItem] = []
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Share"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                doShare()
            })))
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Send"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Resend"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                doSend()
            })))
            if isGroupCall {
                items.append(.action(ContextMenuActionItem(text: patchgramLocalized("View people's"), icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "PatchgramMenuManageAccounts"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    doViewPeople()
                })))
            }
            if peer != nil {
                items.append(.action(ContextMenuActionItem(text: patchgramLocalized("View profile"), icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/User"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    doViewProfile()
                })))
            }
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Delete"), textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
            }, action: { _, f in
                f(.default)
                doDelete()
            })))
            let contextController = makeContextController(
                presentationData: presentationData,
                source: .reference(PatchgramRecordingsContextReferenceContentSource(sourceView: node.view)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            presentInGlobalOverlayImpl?(contextController)
        } else {
            let actionSheet = ActionSheetController(presentationData: presentationData)
            var sheetItems: [ActionSheetItem] = []
            sheetItems.append(ActionSheetButtonItem(title: patchgramLocalized("Share"), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                doShare()
            }))
            sheetItems.append(ActionSheetButtonItem(title: patchgramLocalized("Send"), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                doSend()
            }))
            if isGroupCall {
                sheetItems.append(ActionSheetButtonItem(title: patchgramLocalized("View people's"), color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    doViewPeople()
                }))
            }
            if peer != nil {
                sheetItems.append(ActionSheetButtonItem(title: patchgramLocalized("View profile"), color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    doViewProfile()
                }))
            }
            sheetItems.append(ActionSheetButtonItem(title: patchgramLocalized("Delete"), color: .destructive, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                doDelete()
            }))
            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: sheetItems),
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                    })
                ])
            ])
            presentControllerImpl?(actionSheet)
        }
    }, playRecording: { info in
        playRecording(info)
    }, currentPlayback: {
        return playbackValue.with { $0 }
    }, toggleSelection: { id in
        updateState { current in
            var current = current
            if current.selectedIds.contains(id) {
                current.selectedIds.remove(id)
            } else {
                current.selectedIds.insert(id)
            }
            return current
        }
    }, shareSelected: {
        let selected = stateValue.with { $0.selectedIds }
        let files = PatchgramCallRecordingStore.list().filter { selected.contains($0.id) }.compactMap { info -> (url: URL, fileName: String, mimeType: String)? in
            guard let file = patchgramRecordingFileTuple(for: info, username: recordingUsernamesValue.with { $0[info.peerId] }) else {
                return nil
            }
            return (url: URL(fileURLWithPath: file.path), fileName: file.fileName, mimeType: file.mimeType)
        }
        shareRecordings(files)
    }, sendSelected: {
        let selected = stateValue.with { $0.selectedIds }
        let files = PatchgramCallRecordingStore.list().filter { selected.contains($0.id) }.compactMap { info in
            patchgramRecordingFileTuple(for: info, username: recordingUsernamesValue.with { $0[info.peerId] })
        }
        sendFilesImpl?(files)
    }, deleteSelected: {
        let selected = stateValue.with { $0.selectedIds }
        if let playingId = stateValue.with({ $0.playingId }), selected.contains(playingId) {
            stopPlayback()
        }
        for info in PatchgramCallRecordingStore.list() where selected.contains(info.id) {
            PatchgramCallRecordingStore.delete(info)
        }
        updateState { current in
            var current = current
            current.selectedIds = Set()
            current.editing = false
            return current
        }
        reload()
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        recordingsPromise.get(),
        statePromise.get()
    )
    |> mapToSignal { presentationData, recordings, state -> Signal<(ItemListControllerState, (ItemListNodeState, Any)), NoError> in
        let peerIds = recordings.map { EnginePeer.Id($0.peerId) }
        return context.engine.data.get(EngineDataMap(
            peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }
        ))
        |> map { peerMap -> (ItemListControllerState, (ItemListNodeState, Any)) in
            // Cache each recording peer's live username (resolved via addressName, so multi-username
            // peers work) keyed by the stored peerId, so the send captions can use the current handle.
            var usernamesByPeerId: [Int64: String] = [:]
            for info in recordings {
                if let peer = peerMap[EnginePeer.Id(info.peerId)] ?? nil, let addressName = peer.addressName, !addressName.isEmpty {
                    usernamesByPeerId[info.peerId] = addressName
                }
            }
            let _ = recordingUsernamesValue.swap(usernamesByPeerId)
            var entries: [PatchgramRecordingsEntry] = []
            if recordings.isEmpty {
                entries.append(.empty(patchgramLocalized("No call recordings yet. Tap Record during a call to save one here.")))
            } else {
                if let playingId = state.playingId, let playingInfo = recordings.first(where: { $0.id == playingId }) {
                    entries.append(.player(info: playingInfo))
                }
                for (index, info) in recordings.enumerated() {
                    let peer = peerMap[EnginePeer.Id(info.peerId)] ?? nil
                    let dateText = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(info.date)))
                    var subtitle = dateText + "  ·  " + patchgramFormatRecordingDuration(info.duration)
                    if let captureText = patchgramRecordingCaptureText(info) {
                        subtitle += "  ·  " + captureText
                    }
                    entries.append(.recording(index: index, context: context, peer: peer, info: info, subtitle: subtitle, editing: state.editing, selected: state.selectedIds.contains(info.id)))
                }
                if state.editing {
                    entries.append(.shareSelected(state.selectedIds.count))
                    entries.append(.sendSelected(state.selectedIds.count))
                    entries.append(.deleteSelected(state.selectedIds.count))
                }
            }

            var rightNavigationButton: ItemListNavigationButton?
            if !recordings.isEmpty {
                if state.editing {
                    rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Done")), style: .bold, enabled: true, action: {
                        updateState { current in
                            var current = current
                            current.editing = false
                            current.selectedIds = Set()
                            return current
                        }
                    })
                } else {
                    rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Edit")), style: .regular, enabled: true, action: {
                        updateState { current in
                            var current = current
                            current.editing = true
                            return current
                        }
                    })
                }
            }

            let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Recordings")), leftNavigationButton: nil, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
            let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
            return (controllerState, (listState, arguments))
        }
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    shareFilesImpl = { [weak controller] files in
        guard let controller, let file = files.first else {
            return
        }
        // One sheet per file: the app's share sheet carries a single medium, and a recording is
        // shared one at a time anyway.
        patchgramShareLocalFile(context: context, url: file.url, fileName: file.fileName, mimeType: file.mimeType, from: controller)
    }
    findRowNode = { [weak controller] id in
        return controller?.itemNode(forTag: PatchgramRecordingRowTag(id: id))
    }
    sendFilesImpl = { [weak controller] files in
        guard let controller else {
            return
        }
        patchgramSendLocalFilesToChat(context: context, files: files, from: controller)
    }
    // Sharing or sending leaves a decrypted copy behind — the share sheet still holds the URL when
    // the call returns, so it cannot be deleted at the call site. Dropped when the screen closes,
    // and inline playback (which reads from that same cache) stops with it.
    controller.didDisappear = { _ in
        stopPlayback()
        PatchgramCallRecordingStore.purgeDecryptedCache()
    }
    return controller
}
