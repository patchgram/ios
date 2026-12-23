import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import ViewControllerComponent
import AccountContext
import SheetComponent
import MultilineTextComponent
import TelegramCore
import TelegramPresentationData
import TelegramVoip
import EmojiStatusComponent
import LegacyMediaPickerUI
import AlertUI
import PresentationDataUtils
import PatchgramDesignCore
import PatchgramSounds
import GlassControls

// Patchgram Soundpad: the in-call glass sheet. A now-playing bar with a scrubber on top and a
// 3×3 grid of sounds that pages horizontally with dots underneath; the last tile is "+ add". A
// tapped sound is decoded to 48 kHz mono PCM and handed to the process-wide call mixer — the
// remote side hears it mixed with the live microphone; whether the user hears it too (and how
// loudly) follows the routing/volume settings. Telegram's mute does not silence the soundpad:
// the player keeps the transport open with the mic zeroed at the mixer seam, so while muted
// peers hear the clip and nothing else. The sheet itself doesn't surface mute state at all.

private let soundpadColumns = 3
private let soundpadRows = 3
private let soundsPerPage = soundpadColumns * soundpadRows

private final class PatchgramSoundpadCellView: UIView {
    private let backgroundView: UIView
    private var emojiHostView: ComponentHostView<Empty>?
    private let fallbackLabel: UILabel
    private let titleLabel: UILabel

    private var sound: PatchgramSoundpadSound?
    private var isAddCell = false
    var pressAction: ((PatchgramSoundpadSound) -> Void)?
    var addAction: (() -> Void)?

    override init(frame: CGRect) {
        self.backgroundView = UIView()
        self.fallbackLabel = UILabel()
        self.titleLabel = UILabel()

        super.init(frame: frame)

        self.backgroundView.clipsToBounds = true
        self.backgroundView.layer.cornerRadius = 16.0
        self.addSubview(self.backgroundView)

        self.fallbackLabel.font = Font.regular(30.0)
        self.fallbackLabel.textAlignment = .center
        self.addSubview(self.fallbackLabel)

        self.titleLabel.font = Font.regular(13.0)
        self.titleLabel.textAlignment = .center
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.addSubview(self.titleLabel)

        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        if self.isAddCell {
            self.addAction?()
        } else if let sound = self.sound {
            self.pressAction?(sound)
        }
    }

    // The trailing "+ add" tile: same shape as a sound tile, a plus where the emoji goes.
    func updateAsAdd(size: CGSize) {
        self.sound = nil
        self.isAddCell = true

        self.backgroundView.backgroundColor = UIColor(white: 1.0, alpha: 0.1)
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)

        self.titleLabel.text = patchgramLocalized("add")
        self.titleLabel.textColor = UIColor(white: 1.0, alpha: 0.7)
        let titleHeight: CGFloat = 18.0
        self.titleLabel.frame = CGRect(origin: CGPoint(x: 6.0, y: size.height - titleHeight - 8.0), size: CGSize(width: size.width - 12.0, height: titleHeight))

        self.emojiHostView?.removeFromSuperview()
        self.emojiHostView = nil
        self.fallbackLabel.isHidden = false
        self.fallbackLabel.font = Font.light(38.0)
        self.fallbackLabel.text = "+"
        self.fallbackLabel.textColor = .white
        let glyphSize = CGSize(width: 40.0, height: 40.0)
        self.fallbackLabel.frame = CGRect(origin: CGPoint(x: floor((size.width - glyphSize.width) / 2.0), y: floor((size.height - titleHeight - 8.0 - glyphSize.height) / 2.0)), size: glyphSize)
    }

    func update(context: AccountContext, theme: PresentationTheme, sound: PatchgramSoundpadSound, isPlaying: Bool, size: CGSize) {
        self.sound = sound
        self.isAddCell = false
        self.fallbackLabel.font = Font.regular(30.0)
        self.fallbackLabel.textColor = .white

        self.backgroundView.backgroundColor = isPlaying ? theme.list.itemAccentColor.withAlphaComponent(0.35) : UIColor(white: 1.0, alpha: 0.1)
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)

        self.titleLabel.text = sound.title
        self.titleLabel.textColor = .white
        let titleHeight: CGFloat = 18.0
        self.titleLabel.frame = CGRect(origin: CGPoint(x: 6.0, y: size.height - titleHeight - 8.0), size: CGSize(width: size.width - 12.0, height: titleHeight))

        let emojiSize = CGSize(width: 40.0, height: 40.0)
        let emojiFrame = CGRect(origin: CGPoint(x: floor((size.width - emojiSize.width) / 2.0), y: floor((size.height - titleHeight - 8.0 - emojiSize.height) / 2.0)), size: emojiSize)

        if let emojiFileId = sound.emojiFileId {
            self.fallbackLabel.isHidden = true
            let hostView: ComponentHostView<Empty>
            if let current = self.emojiHostView {
                hostView = current
            } else {
                hostView = ComponentHostView<Empty>()
                self.emojiHostView = hostView
                self.addSubview(hostView)
            }
            let contentSize = hostView.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(
                    context: context,
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    content: .animation(
                        content: .customEmoji(fileId: emojiFileId),
                        size: CGSize(width: 56.0, height: 56.0),
                        placeholderColor: UIColor(white: 1.0, alpha: 0.2),
                        themeColor: .white,
                        // A couple of loops, not .forever: up to nine of these animate at once
                        // while the process is also running the call's audio pipeline.
                        loopMode: .count(2)
                    ),
                    isVisibleForAnimations: true,
                    action: nil
                )),
                environment: {},
                containerSize: emojiSize
            )
            hostView.frame = CGRect(origin: CGPoint(x: emojiFrame.minX + floor((emojiSize.width - contentSize.width) / 2.0), y: emojiFrame.minY + floor((emojiSize.height - contentSize.height) / 2.0)), size: contentSize)
        } else {
            self.emojiHostView?.removeFromSuperview()
            self.emojiHostView = nil
            self.fallbackLabel.isHidden = false
            self.fallbackLabel.text = "🎵"
            self.fallbackLabel.frame = emojiFrame
        }
    }
}

private final class PatchgramCallSoundpadContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let dismiss: () -> Void

    init(context: AccountContext, dismiss: @escaping () -> Void) {
        self.context = context
        self.dismiss = dismiss
    }

    static func ==(lhs: PatchgramCallSoundpadContentComponent, rhs: PatchgramCallSoundpadContentComponent) -> Bool {
        return lhs.context === rhs.context
    }

    final class View: UIView, UIScrollViewDelegate {
        private let headerButtons = ComponentView<Empty>()
        private let title = ComponentView<Empty>()

        private let playPauseButton: UIButton
        private let elapsedLabel: UILabel
        private let totalLabel: UILabel
        private let scrubber: UISlider

        private let gridScrollView: UIScrollView
        private var cellViews: [PatchgramSoundpadCellView] = []
        private let pageControl: UIPageControl

        private var component: PatchgramCallSoundpadContentComponent?
        private weak var state: EmptyComponentState?
        private var environment: ViewControllerComponentContainer.Environment?

        private var sounds: [PatchgramSoundpadSound] = []
        private var playingSoundId: String?
        private var isScrubbing = false
        private var pollTimer: Foundation.Timer?

        // A tapped sound decodes once; replaying it mid-call must not touch the disk again.
        private var pcmCache: [String: Data] = [:]
        private var pcmCacheOrder: [String] = []

        override init(frame: CGRect) {
            self.playPauseButton = UIButton(type: .system)
            self.elapsedLabel = UILabel()
            self.totalLabel = UILabel()
            self.scrubber = UISlider()
            self.gridScrollView = UIScrollView()
            self.pageControl = UIPageControl()

            super.init(frame: frame)

            self.sounds = PatchgramSoundpadStore.list().filter { $0.hidden != true && PatchgramSoundpadStore.isStaged($0) }

            self.playPauseButton.tintColor = .white
            self.playPauseButton.addTarget(self, action: #selector(self.playPausePressed), for: .touchUpInside)
            self.addSubview(self.playPauseButton)

            for label in [self.elapsedLabel, self.totalLabel] {
                label.font = Font.regular(13.0)
                label.textColor = UIColor(white: 1.0, alpha: 0.7)
                self.addSubview(label)
            }
            self.totalLabel.textAlignment = .right

            self.scrubber.minimumTrackTintColor = .white
            self.scrubber.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.25)
            self.scrubber.addTarget(self, action: #selector(self.scrubberChanged(_:)), for: .valueChanged)
            self.scrubber.addTarget(self, action: #selector(self.scrubberTouchDown), for: .touchDown)
            self.scrubber.addTarget(self, action: #selector(self.scrubberTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
            self.addSubview(self.scrubber)

            self.gridScrollView.isPagingEnabled = true
            self.gridScrollView.showsHorizontalScrollIndicator = false
            self.gridScrollView.delegate = self
            self.addSubview(self.gridScrollView)

            self.pageControl.hidesForSinglePage = true
            self.pageControl.pageIndicatorTintColor = UIColor(white: 1.0, alpha: 0.25)
            self.pageControl.currentPageIndicatorTintColor = .white
            self.pageControl.isUserInteractionEnabled = false
            self.addSubview(self.pageControl)

            self.pollTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true, block: { [weak self] _ in
                self?.updatePlaybackViews()
            })
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.pollTimer?.invalidate()
        }

        @objc private func playPausePressed() {
            if PatchgramCallSoundpadPlayer.isActive {
                PatchgramCallSoundpadPlayer.setPaused(!PatchgramCallSoundpadPlayer.isPaused)
            } else if let playingSoundId = self.playingSoundId, let sound = self.sounds.first(where: { $0.id == playingSoundId }) {
                self.play(sound: sound)
            }
            self.updatePlaybackViews()
        }

        @objc private func scrubberTouchDown() {
            self.isScrubbing = true
        }

        @objc private func scrubberTouchUp() {
            self.isScrubbing = false
        }

        @objc private func scrubberChanged(_ slider: UISlider) {
            let duration = PatchgramCallSoundpadPlayer.durationSeconds
            guard duration > 0.0 else {
                return
            }
            PatchgramCallSoundpadPlayer.seek(to: Double(slider.value) * duration)
            self.updatePlaybackViews()
        }

        private static func formatTime(_ value: Double) -> String {
            let total = max(0, Int(value.rounded()))
            return String(format: "%d:%02d", total / 60, total % 60)
        }

        private var currentPlayPauseIconName: String?

        private func updatePlaybackViews() {
            let isActive = PatchgramCallSoundpadPlayer.isActive
            let isPaused = PatchgramCallSoundpadPlayer.isPaused
            let duration = PatchgramCallSoundpadPlayer.durationSeconds
            let position = PatchgramCallSoundpadPlayer.positionSeconds

            let iconName = (isActive && !isPaused) ? "pause.fill" : "play.fill"
            if iconName != self.currentPlayPauseIconName {
                self.currentPlayPauseIconName = iconName
                self.playPauseButton.setImage(UIImage(systemName: iconName), for: .normal)
            }

            self.elapsedLabel.text = View.formatTime(isActive ? position : 0.0)
            self.totalLabel.text = View.formatTime(duration)
            if !self.isScrubbing {
                self.scrubber.value = duration > 0.0 ? Float(position / duration) : 0.0
            }
            // `playingSoundId` deliberately survives the end of the clip: the highlighted cell,
            // the play button and the scrubber all keep meaning "this sound" so a replay or a
            // rewind after the end works. Seeking a finished clip reactivates it in the mixer.
        }

        private func play(sound: PatchgramSoundpadSound) {
            let routing = PatchgramRuntime.soundpadRouting
            let monitorGain = Float(max(0, min(100, PatchgramRuntime.soundpadMonitorVolume))) / 100.0
            if let cached = self.pcmCache[sound.id] {
                PatchgramCallSoundpadPlayer.play(pcm: cached, monitor: routing == 0, monitorGain: monitorGain)
                self.playingSoundId = sound.id
                self.refreshCells()
                self.updatePlaybackViews()
                return
            }
            guard let fileURL = PatchgramSoundpadStore.fileURL(for: sound) else {
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let decoded = PatchgramSoundpadDecoder.decodePCM(url: fileURL)
                Queue.mainQueue().async {
                    guard let self, let decoded else {
                        return
                    }
                    self.pcmCache[sound.id] = decoded.data
                    self.pcmCacheOrder.append(sound.id)
                    if self.pcmCacheOrder.count > 6 {
                        let evicted = self.pcmCacheOrder.removeFirst()
                        self.pcmCache.removeValue(forKey: evicted)
                    }
                    PatchgramCallSoundpadPlayer.play(pcm: decoded.data, monitor: routing == 0, monitorGain: monitorGain)
                    self.playingSoundId = sound.id
                    self.refreshCells()
                    self.updatePlaybackViews()
                }
            }
        }

        private func handleCellTap(_ sound: PatchgramSoundpadSound) {
            // Discord-style spamming: every tap (re)starts the sound from the beginning, including
            // the one already playing — the cached PCM makes the restart instant. Pausing lives on
            // the now-playing bar.
            self.play(sound: sound)
        }

        private func refreshCells() {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let theme = environment.theme
            let cellSize = self.currentCellSize
            for (index, cellView) in self.cellViews.enumerated() {
                if index < self.sounds.count {
                    let sound = self.sounds[index]
                    cellView.update(context: component.context, theme: theme, sound: sound, isPlaying: self.playingSoundId == sound.id, size: cellSize)
                } else {
                    cellView.updateAsAdd(size: cellSize)
                }
            }
        }

        private var currentCellSize = CGSize(width: 100.0, height: 92.0)

        func reloadSounds() {
            self.sounds = PatchgramSoundpadStore.list().filter { $0.hidden != true && PatchgramSoundpadStore.isStaged($0) }
            self.state?.updated(transition: .immediate)
        }

        func presentImportPicker() {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let picker = legacyICloudFilePicker(theme: presentationData.theme, mode: .import, documentTypes: ["public.mp3", "public.mpeg-4-audio", "public.aac-audio", "org.xiph.flac", "com.microsoft.waveform-audio"], completion: { [weak self] urls in
                guard let url = urls.first else {
                    return
                }
                // Not a precondition. In `.import` the picker hands back a copy inside this app's own
                // temporary directory, which carries no security scope — `false` means there is
                // nothing to ask for, not that reading is refused. Treating it as refusal is what
                // made importing here silently do nothing.
                let hasSecurityScope = url.startAccessingSecurityScopedResource()
                let releaseSecurityScope: () -> Void = {
                    if hasSecurityScope {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                let coordinator = NSFileCoordinator(filePresenter: nil)
                var coordinatorError: NSError?
                var didReachAccessor = false
                coordinator.coordinate(readingItemAt: url, options: .forUploading, error: &coordinatorError, byAccessor: { sourceUrl in
                    didReachAccessor = true
                    let title = url.deletingPathExtension().lastPathComponent
                    let tempFile = EngineTempBox.shared.tempFile(fileName: "soundpad.\(url.pathExtension.isEmpty ? "mp3" : url.pathExtension)")
                    let tempURL = URL(fileURLWithPath: tempFile.path)
                    do {
                        try FileManager.default.copyItem(at: sourceUrl, to: tempURL)
                    } catch {
                        releaseSecurityScope()
                        EngineTempBox.shared.dispose(tempFile)
                        self?.presentImportFailure(patchgramLocalized("The file could not be copied."))
                        return
                    }
                    releaseSecurityScope()
                    // Mid-call import keeps the defaults (file name as the title, note glyph);
                    // renaming and the emoji live in the settings page.
                    PatchgramSoundpadStore.addLocal(fromURL: tempURL, title: title, emojiFileId: nil, completion: { result in
                        Queue.mainQueue().async {
                            EngineTempBox.shared.dispose(tempFile)
                            guard let self else {
                                return
                            }
                            switch result {
                            case .success:
                                self.reloadSounds()
                            case let .failure(error):
                                self.presentImportFailure(error.localizedText)
                            }
                        }
                    })
                })
                if !didReachAccessor {
                    releaseSecurityScope()
                    self?.presentImportFailure(coordinatorError?.localizedDescription ?? patchgramLocalized("The file could not be read."))
                }
            })
            controller.present(picker, in: .window(.root))
        }

        /// A silent no-op reads as "import is broken"; every way this can fail says why.
        func presentImportFailure(_ text: String) {
            Queue.mainQueue().async { [weak self] in
                guard let self, let component = self.component, let controller = self.environment?.controller() else {
                    return
                }
                let strings = component.context.sharedContext.currentPresentationData.with { $0 }.strings
                controller.present(textAlertController(context: component.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard scrollView.bounds.width > 0.0 else {
                return
            }
            self.pageControl.currentPage = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
        }

        func update(component: PatchgramCallSoundpadContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let firstTime = self.component == nil
            self.component = component
            self.state = state
            let environmentValue = environment[EnvironmentType.self].value
            self.environment = environmentValue

            if firstTime {
                // The pack may not be on disk yet (feature enabled after the last hourly sync);
                // pull it now so the grid fills while the sheet is up.
                PatchgramSoundpadCatalogStore.fetchAndStage(engine: component.context.engine, downloadFiles: true, completion: { [weak self] _ in
                    self?.reloadSounds()
                })
            }

            let sideInset: CGFloat = 16.0
            var contentHeight: CGFloat = 16.0

            let headerButtonsSize = self.headerButtons.update(
                transition: transition,
                component: AnyComponent(
                    GlassControlPanelComponent(
                        theme: environmentValue.theme,
                        leftItem: GlassControlPanelComponent.Item(
                            items: [
                                GlassControlGroupComponent.Item(
                                    id: AnyHashable("close"),
                                    content: .icon("Navigation/Close"),
                                    action: { [weak self] in
                                        self?.component?.dismiss()
                                    }
                                )
                            ],
                            background: .panel
                        ),
                        centralItem: nil,
                        rightItem: nil,
                        centerAlignmentIfPossible: true,
                        isDark: true
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 44.0)
            )
            if let headerButtonsView = self.headerButtons.view {
                if headerButtonsView.superview == nil {
                    self.addSubview(headerButtonsView)
                }
                transition.setFrame(view: headerButtonsView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - headerButtonsSize.width) * 0.5), y: contentHeight), size: headerButtonsSize))
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: patchgramLocalized("Soundpad"), font: Font.semibold(17.0), textColor: .white)),
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 44.0)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) * 0.5), y: contentHeight + floor((headerButtonsSize.height - titleSize.height) * 0.5)), size: titleSize))
            }
            contentHeight += headerButtonsSize.height + 12.0

            // Now-playing bar: play/pause, elapsed, scrubber, total.
            let barHeight: CGFloat = 36.0
            let playButtonSize: CGFloat = 36.0
            self.playPauseButton.frame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: playButtonSize, height: barHeight))
            let timeWidth: CGFloat = 40.0
            self.elapsedLabel.frame = CGRect(origin: CGPoint(x: sideInset + playButtonSize + 4.0, y: contentHeight), size: CGSize(width: timeWidth, height: barHeight))
            self.totalLabel.frame = CGRect(origin: CGPoint(x: availableSize.width - sideInset - timeWidth, y: contentHeight), size: CGSize(width: timeWidth, height: barHeight))
            let scrubberX = sideInset + playButtonSize + 4.0 + timeWidth + 8.0
            self.scrubber.frame = CGRect(origin: CGPoint(x: scrubberX, y: contentHeight), size: CGSize(width: availableSize.width - sideInset - timeWidth - 8.0 - scrubberX, height: barHeight))
            contentHeight += barHeight + 8.0

            // Paged 3×3 grid. The trailing tile is always the "+ add" tile, so it pages along
            // with the sounds instead of living in a bottom button.
            let gridSpacing: CGFloat = 10.0
            let gridWidth = availableSize.width - sideInset * 2.0
            let cellWidth = floor((gridWidth - gridSpacing * CGFloat(soundpadColumns - 1)) / CGFloat(soundpadColumns))
            let cellHeight: CGFloat = 92.0
            self.currentCellSize = CGSize(width: cellWidth, height: cellHeight)
            let gridHeight = cellHeight * CGFloat(soundpadRows) + gridSpacing * CGFloat(soundpadRows - 1)
            let tileCount = self.sounds.count + 1
            let pageCount = max(1, Int(ceil(Double(tileCount) / Double(soundsPerPage))))

            self.gridScrollView.frame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: gridWidth, height: gridHeight))
            self.gridScrollView.contentSize = CGSize(width: gridWidth * CGFloat(pageCount), height: gridHeight)
            // A shrinking sound list can leave the pager parked beyond the last page — an empty
            // grid with dots that no longer match. Clamp the offset and the dot together.
            let maxOffsetX = max(0.0, self.gridScrollView.contentSize.width - gridWidth)
            if self.gridScrollView.contentOffset.x > maxOffsetX {
                self.gridScrollView.contentOffset = CGPoint(x: maxOffsetX, y: 0.0)
            }
            if gridWidth > 0.0 {
                self.pageControl.currentPage = Int((self.gridScrollView.contentOffset.x / gridWidth).rounded())
            }

            while self.cellViews.count < tileCount {
                let cellView = PatchgramSoundpadCellView()
                cellView.pressAction = { [weak self] sound in
                    self?.handleCellTap(sound)
                }
                cellView.addAction = { [weak self] in
                    self?.presentImportPicker()
                }
                self.cellViews.append(cellView)
                self.gridScrollView.addSubview(cellView)
            }
            while self.cellViews.count > tileCount {
                self.cellViews.removeLast().removeFromSuperview()
            }
            for (index, cellView) in self.cellViews.enumerated() {
                let page = index / soundsPerPage
                let indexInPage = index % soundsPerPage
                let row = indexInPage / soundpadColumns
                let column = indexInPage % soundpadColumns
                cellView.frame = CGRect(
                    origin: CGPoint(
                        x: CGFloat(page) * gridWidth + CGFloat(column) * (cellWidth + gridSpacing),
                        y: CGFloat(row) * (cellHeight + gridSpacing)
                    ),
                    size: self.currentCellSize
                )
            }
            self.refreshCells()
            contentHeight += gridHeight + 8.0

            self.pageControl.numberOfPages = pageCount
            let pageControlHeight: CGFloat = 20.0
            self.pageControl.frame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: availableSize.width, height: pageControlHeight))
            contentHeight += pageControlHeight
            contentHeight += max(environmentValue.safeInsets.bottom, 12.0)

            self.updatePlaybackViews()

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class PatchgramCallSoundpadScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext

    init(context: AccountContext) {
        self.context = context
    }

    static func ==(lhs: PatchgramCallSoundpadScreenComponent, rhs: PatchgramCallSoundpadScreenComponent) -> Bool {
        return lhs.context === rhs.context
    }

    final class View: UIView {
        private let sheet = ComponentView<(ViewControllerComponentContainer.Environment, SheetComponentEnvironment)>()
        private let sheetAnimateOut = ActionSlot<Action<Void>>()

        private var component: PatchgramCallSoundpadScreenComponent?
        private var environment: EnvironmentType?

        override init(frame: CGRect) {
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: PatchgramCallSoundpadScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.component = component

            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            self.environment = environment

            let sheetEnvironment = SheetComponentEnvironment(
                metrics: environment.metrics,
                deviceMetrics: environment.deviceMetrics,
                isDisplaying: environment.isVisible,
                isCentered: environment.metrics.widthClass == .regular,
                hasInputHeight: !environment.inputHeight.isZero,
                regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                dismiss: { [weak self] _ in
                    guard let self, let environment = self.environment else {
                        return
                    }
                    self.sheetAnimateOut.invoke(Action { _ in
                        if let controller = environment.controller() {
                            controller.dismiss(completion: nil)
                        }
                    })
                }
            )
            let _ = self.sheet.update(
                transition: transition,
                component: AnyComponent(SheetComponent(
                    content: AnyComponent(PatchgramCallSoundpadContentComponent(
                        context: component.context,
                        dismiss: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.sheetAnimateOut.invoke(Action { [weak self] _ in
                                guard let self else {
                                    return
                                }
                                if let controller = self.environment?.controller() {
                                    controller.dismiss(completion: nil)
                                }
                            })
                        }
                    )),
                    style: .glass,
                    backgroundColor: .color(UIColor(rgb: 0x1c1c1e)),
                    // The mute pill and the grid page count change the content height while the
                    // sheet is up; without this the sheet keeps stale scroll metrics and clips.
                    followContentSizeChanges: true,
                    animateOut: self.sheetAnimateOut
                )),
                environment: {
                    environment
                    sheetEnvironment
                },
                containerSize: availableSize
            )
            if let sheetView = self.sheet.view {
                if sheetView.superview == nil {
                    self.addSubview(sheetView)
                }
                transition.setFrame(view: sheetView, frame: CGRect(origin: CGPoint(), size: availableSize))
            }

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class PatchgramCallSoundpadScreen: ViewControllerComponentContainer {
    public init(context: AccountContext) {
        super.init(context: context, component: PatchgramCallSoundpadScreenComponent(
            context: context
        ), navigationBarAppearance: .none, theme: .dark)

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        self.view.disablesInteractiveModalDismiss = true
    }
}
