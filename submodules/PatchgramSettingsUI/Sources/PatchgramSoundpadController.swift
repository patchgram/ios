import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ContextUI
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import LegacyMediaPickerUI
import UndoUI
import PromptUI
import NotificationSoundSelectionUI
import EmojiStatusSelectionComponent
import EntityKeyboard
import PatchgramDesignCore
import PatchgramSounds

// Patchgram → Misc → Soundpad sounds: the library behind the in-call soundpad. Curated pack
// entries arrive through the hourly sync; local ones through the Files picker. Each sound can be
// renamed and given a custom (premium) emoji through Telegram's own picker — the emoji is what
// the in-call grid shows. Rows swipe to Edit / Delete like a chat row.

private final class PatchgramSoundpadArguments {
    let context: AccountContext
    let addSound: () -> Void
    let previewSound: (PatchgramSoundpadSound) -> Void
    let togglePlayback: (PatchgramSoundpadSound) -> Void
    let soundContextAction: (PatchgramSoundpadSound, ContextExtractedContentContainingNode, ContextGesture?) -> Void
    let removeSound: (PatchgramSoundpadSound) -> Void
    let setSoundIdWithRevealedOptions: (String?, String?) -> Void
    let updateRouting: (Int32) -> Void
    let updateMonitorVolume: (Int32) -> Void
    let presentRoutingPicker: (Int32) -> Void

    init(context: AccountContext, addSound: @escaping () -> Void, previewSound: @escaping (PatchgramSoundpadSound) -> Void, togglePlayback: @escaping (PatchgramSoundpadSound) -> Void, soundContextAction: @escaping (PatchgramSoundpadSound, ContextExtractedContentContainingNode, ContextGesture?) -> Void, removeSound: @escaping (PatchgramSoundpadSound) -> Void, setSoundIdWithRevealedOptions: @escaping (String?, String?) -> Void, updateRouting: @escaping (Int32) -> Void, updateMonitorVolume: @escaping (Int32) -> Void, presentRoutingPicker: @escaping (Int32) -> Void) {
        self.context = context
        self.addSound = addSound
        self.previewSound = previewSound
        self.togglePlayback = togglePlayback
        self.soundContextAction = soundContextAction
        self.removeSound = removeSound
        self.setSoundIdWithRevealedOptions = setSoundIdWithRevealedOptions
        self.updateRouting = updateRouting
        self.updateMonitorVolume = updateMonitorVolume
        self.presentRoutingPicker = presentRoutingPicker
    }
}

private enum PatchgramSoundpadSection: Int32 {
    case playback
    case sounds
}

private enum PatchgramSoundpadEntryTag: ItemListItemTag, Equatable {
    case routing

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramSoundpadEntryTag {
            return self == other
        }
        return false
    }
}

func patchgramSoundpadRoutingTitle(_ value: Int32) -> String {
    if value == 1 {
        return patchgramLocalized("Interlocutors only")
    }
    return patchgramLocalized("Me and interlocutors")
}

private enum PatchgramSoundpadEntry: ItemListNodeEntry {
    enum StableId: Hashable {
        case index(Int32)
        case sound(String)
    }

    case playbackHeader
    case routing(Int32)
    case monitorVolume(PresentationTheme, Int32)
    case playbackInfo
    case soundsHeader
    case addSound
    case sound(index: Int32, sound: PatchgramSoundpadSound, editing: Bool, revealed: Bool, playing: Bool)
    case soundsInfo

    var section: ItemListSectionId {
        switch self {
        case .playbackHeader, .routing, .monitorVolume, .playbackInfo:
            return PatchgramSoundpadSection.playback.rawValue
        case .soundsHeader, .addSound, .sound, .soundsInfo:
            return PatchgramSoundpadSection.sounds.rawValue
        }
    }

    var sortId: Int32 {
        switch self {
        case .playbackHeader:
            return 0
        case .routing:
            return 1
        case .monitorVolume:
            return 2
        case .playbackInfo:
            return 3
        case .soundsHeader:
            return 10
        case .addSound:
            return 11
        case let .sound(index, _, _, _, _):
            return 12 + index
        case .soundsInfo:
            return 999
        }
    }

    var stableId: StableId {
        switch self {
        case let .sound(_, sound, _, _, _):
            return .sound(sound.id)
        default:
            return .index(self.sortId)
        }
    }

    static func ==(lhs: PatchgramSoundpadEntry, rhs: PatchgramSoundpadEntry) -> Bool {
        switch (lhs, rhs) {
        case (.playbackHeader, .playbackHeader), (.playbackInfo, .playbackInfo), (.soundsHeader, .soundsHeader), (.addSound, .addSound), (.soundsInfo, .soundsInfo):
            return true
        case let (.routing(lhsValue), .routing(rhsValue)):
            return lhsValue == rhsValue
        case let (.monitorVolume(lhsTheme, lhsValue), .monitorVolume(rhsTheme, rhsValue)):
            return lhsTheme === rhsTheme && lhsValue == rhsValue
        case let (.sound(lhsIndex, lhsSound, lhsEditing, lhsRevealed, lhsPlaying), .sound(rhsIndex, rhsSound, rhsEditing, rhsRevealed, rhsPlaying)):
            return lhsIndex == rhsIndex && lhsSound == rhsSound && lhsEditing == rhsEditing && lhsRevealed == rhsRevealed && lhsPlaying == rhsPlaying
        default:
            return false
        }
    }

    static func <(lhs: PatchgramSoundpadEntry, rhs: PatchgramSoundpadEntry) -> Bool {
        return lhs.sortId < rhs.sortId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSoundpadArguments
        switch self {
        case .playbackHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PLAYBACK"), sectionId: self.section)
        case let .routing(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Who hears the sound"), label: patchgramSoundpadRoutingTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentRoutingPicker(value)
            }, tag: PatchgramSoundpadEntryTag.routing)
        case let .monitorVolume(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("My volume"), value: value, range: 0.0 ... 100.0, formatValue: { "\($0)%" }, sectionId: self.section, updated: { newValue in
                arguments.updateMonitorVolume(newValue)
            })
        case .playbackInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Interlocutors always hear the sound at full volume, mixed with your microphone. The volume above is only what you hear yourself.")), sectionId: self.section)
        case .soundsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("SOUNDS"), sectionId: self.section)
        case .addSound:
            let icon = PresentationResourcesItemList.uploadToneIcon(presentationData.theme)
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: icon, iconSize: nil, iconPlacement: .check, title: patchgramLocalized("Add Sound"), style: .left, textColor: .accent, checked: false, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.addSound()
            })
        case let .sound(_, sound, editing, revealed, playingSoundIsThis):
            return PatchgramSoundpadSoundItem(context: arguments.context, theme: presentationData.theme, systemStyle: .glass, sound: sound, editing: PatchgramSoundpadSoundItemEditing(editing: editing, revealed: revealed), sectionId: self.section, action: {
                arguments.previewSound(sound)
            }, contextAction: { sound, node, gesture in
                arguments.soundContextAction(sound, node, gesture)
            }, isPlaying: playingSoundIsThis, togglePlayback: { sound in
                arguments.togglePlayback(sound)
            }, removeAction: { sound in
                arguments.removeSound(sound)
            }, setSoundIdWithRevealedOptions: { lhs, rhs in
                arguments.setSoundIdWithRevealedOptions(lhs, rhs)
            })
        case .soundsInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Hold a sound for more. Longer files are trimmed to 30 seconds.")), sectionId: self.section)
        }
    }
}

private struct PatchgramSoundpadControllerState: Equatable {
    var soundIdWithRevealedOptions: String?
    var editing: Bool = false
    var revision: Int = 0
    var previewingSoundId: String?
}

/// Patchgram: the sound is lifted out of the list and shown over a dimmed background with the menu
/// beneath it, so it is plain which sound the actions apply to.
private final class PatchgramSoundpadContextExtractedSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = false
    let blurBackground: Bool = true
    let centerVertically: Bool = false

    private let sourceNode: ContextExtractedContentContainingNode

    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: UIScreen.main.bounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}

func patchgramSoundpadController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var presentUndoImpl: ((UndoOverlayContent) -> Void)?
    var getControllerImpl: (() -> ViewController?)?
    var findRoutingNode: (() -> ItemListDisclosureItemNode?)?

    let statePromise = ValuePromise(PatchgramSoundpadControllerState(), ignoreRepeated: true)
    let stateValue = Atomic(value: PatchgramSoundpadControllerState())
    let updateState: ((PatchgramSoundpadControllerState) -> PatchgramSoundpadControllerState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let bumpRevision: () -> Void = {
        updateState { state in
            var state = state
            state.revision += 1
            return state
        }
    }

    let previewDisposable = MetaDisposable()
    // Both the row's tap and its play button start a preview; the closure is shared rather than the
    // body duplicated, so the two can never drift apart.
    var previewSoundImpl: ((PatchgramSoundpadSound) -> Void)?

    // Pull the pack right away: the hourly sync may not have run since the feature was enabled,
    // and an empty page that fills an hour later reads as broken.
    PatchgramSoundpadCatalogStore.fetchAndStage(engine: context.engine, downloadFiles: true, completion: { _ in
        bumpRevision()
    })

    // The single write path for routing, used by the arguments closure and both picker options.
    let applyRouting: (Int32) -> Void = { value in
        PatchgramRuntime.soundpadRouting = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSoundpadRouting(value) }).start()
    }

    let presentEmojiPicker: (PatchgramSoundpadSound) -> Void = { sound in
        guard let controller = getControllerImpl?() else {
            return
        }
        controller.present(EmojiStatusSelectionController(
            context: context,
            mode: .backgroundSelection(completion: { file in
                PatchgramSoundpadStore.updateSound(id: sound.id, emojiFileId: .some(file?.fileId.id))
                bumpRevision()
            }),
            sourceView: controller.displayNode.view,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                isStandalone: false,
                subject: .emoji,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: context.account.peerId,
                selectedItems: sound.emojiFileId.flatMap { Set([EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: $0)]) } ?? Set()
            ),
            currentSelection: nil,
            destinationItemView: {
                return nil
            }
        ), in: .window(.root))
    }

    let arguments = PatchgramSoundpadArguments(
        context: context,
        addSound: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            // Every way this can fail says so. It used to return silently at four different points,
            // which is why a file that would not import looked like a button that did nothing.
            let reportFailure: (String) -> Void = { reason in
                Queue.mainQueue().async {
                    presentUndoImpl?(.info(title: patchgramLocalized("Could not add sound"), text: reason, timeout: nil, customUndoText: nil))
                }
            }
            let picker = legacyICloudFilePicker(theme: presentationData.theme, mode: .import, documentTypes: ["public.mp3", "public.mpeg-4-audio", "public.aac-audio", "org.xiph.flac", "com.microsoft.waveform-audio"], completion: { urls in
                guard let url = urls.first else {
                    return
                }
                // Not a precondition. In `.import` the picker hands back a copy inside this app's own
                // temporary directory, which carries no security scope at all — `false` here means
                // there is nothing to ask for, not that reading is refused. Treating it as refusal is
                // what made this silently do nothing.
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
                        reportFailure(patchgramLocalized("The file could not be copied."))
                        return
                    }
                    releaseSecurityScope()
                    PatchgramSoundpadStore.addLocal(fromURL: tempURL, title: title, emojiFileId: nil, completion: { sound in
                        Queue.mainQueue().async {
                            EngineTempBox.shared.dispose(tempFile)
                            if let sound {
                                bumpRevision()
                                presentUndoImpl?(.info(title: patchgramLocalized("Sound added"), text: sound.title, timeout: nil, customUndoText: nil))
                                // Straight into emoji assignment: the grid without an emoji is
                                // a grid of identical notes.
                                presentEmojiPicker(sound)
                            } else {
                                presentUndoImpl?(.info(title: patchgramLocalized("Could not add sound"), text: patchgramLocalized("The file could not be read as audio."), timeout: nil, customUndoText: nil))
                            }
                        }
                    })
                })
                if !didReachAccessor {
                    releaseSecurityScope()
                    reportFailure(coordinatorError?.localizedDescription ?? patchgramLocalized("The file could not be read."))
                }
            })
            presentControllerImpl?(picker)
        },
        previewSound: { sound in
            previewSoundImpl?(sound)
        },
        togglePlayback: { sound in
            // The same button both ways: stop what is playing, or start this one.
            var wasPlayingThis = false
            updateState { state in
                var state = state
                wasPlayingThis = state.previewingSoundId == sound.id
                state.previewingSoundId = nil
                return state
            }
            previewDisposable.set(nil)
            if !wasPlayingThis {
                previewSoundImpl?(sound)
            }
        },
        soundContextAction: { sound, node, gesture in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            // The fork's own glyphs, drawn to a menu's size and the menu's colour — the settings
            // helper tints for a list and would come out the wrong colour here.
            let menuIcon: (String, UIColor) -> UIImage? = { name, color in
                guard let image = UIImage(bundleImageName: name) else {
                    return nil
                }
                return generateImage(CGSize(width: 24.0, height: 24.0), rotatedContext: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    guard let cgImage = image.cgImage else {
                        return
                    }
                    context.translateBy(x: 0.0, y: size.height)
                    context.scaleBy(x: 1.0, y: -1.0)
                    context.clip(to: CGRect(origin: CGPoint(), size: size), mask: cgImage)
                    context.setFillColor(color.cgColor)
                    context.fill(CGRect(origin: CGPoint(), size: size))
                })
            }
            var items: [ContextMenuItem] = []
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Rename"), icon: { theme in
                return menuIcon("PatchgramPen", theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                presentControllerImpl?(promptController(
                    context: context,
                    text: patchgramLocalized("Sound name"),
                    value: sound.title,
                    characterLimit: 35,
                    apply: { value in
                        guard let value, !value.isEmpty else {
                            return
                        }
                        PatchgramSoundpadStore.updateSound(id: sound.id, title: value)
                        bumpRevision()
                    }
                ))
            })))
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Change emoji"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Smile"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                presentEmojiPicker(sound)
            })))
            items.append(.action(ContextMenuActionItem(text: sound.hidden == true ? patchgramLocalized("Show in call") : patchgramLocalized("Hide from call"), icon: { theme in
                return menuIcon(sound.hidden == true ? "PatchgramShow" : "PatchgramStoryHide", theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                PatchgramSoundpadStore.setHidden(id: sound.id, hidden: sound.hidden != true)
                bumpRevision()
            })))
            // Deletion is the one action here that cannot be taken back, so it stands apart and asks.
            items.append(.separator)
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Delete"), textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
            }, action: { _, f in
                f(.default)
                presentControllerImpl?(textAlertController(
                    context: context,
                    title: patchgramLocalized("Delete Sound"),
                    text: patchgramLocalizedFormat("%@ will be removed from the soundpad.", sound.title),
                    actions: [
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                        TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Delete"), action: {
                            PatchgramSoundpadStore.remove(id: sound.id)
                            bumpRevision()
                        })
                    ]
                ))
            })))

            let contextController = makeContextController(
                presentationData: presentationData,
                source: .extracted(PatchgramSoundpadContextExtractedSource(sourceNode: node)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: gesture
            )
            presentInGlobalOverlayImpl?(contextController)
        },
        removeSound: { sound in
            PatchgramSoundpadStore.remove(id: sound.id)
            updateState { state in
                var state = state
                state.soundIdWithRevealedOptions = nil
                state.revision += 1
                return state
            }
        },
        setSoundIdWithRevealedOptions: { soundId, fromSoundId in
            updateState { state in
                var state = state
                if (soundId == nil && fromSoundId == state.soundIdWithRevealedOptions) || (soundId != nil && fromSoundId == nil) {
                    state.soundIdWithRevealedOptions = soundId
                }
                return state
            }
        },
        updateRouting: applyRouting,
        updateMonitorVolume: { value in
            PatchgramRuntime.soundpadMonitorVolume = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSoundpadMonitorVolume(value) }).start()
        },
        presentRoutingPicker: { currentValue in
            patchgramPresentSelector(
                context: context,
                sourceNode: findRoutingNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramSoundpadRoutingTitle(0), isSelected: currentValue == 0, action: {
                        applyRouting(0)
                    }),
                    (title: patchgramSoundpadRoutingTitle(1), isSelected: currentValue == 1, action: {
                        applyRouting(1)
                    })
                ]
            )
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> map { presentationData, state, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        var entries: [PatchgramSoundpadEntry] = []
        entries.append(.playbackHeader)
        entries.append(.routing(settings.soundpadRouting))
        if settings.soundpadRouting == 0 {
            entries.append(.monitorVolume(presentationData.theme, settings.soundpadMonitorVolume))
        }
        entries.append(.playbackInfo)

        entries.append(.soundsHeader)
        entries.append(.addSound)
        var index: Int32 = 0
        let sounds = PatchgramSoundpadStore.list()
        for sound in sounds {
            entries.append(.sound(index: index, sound: sound, editing: state.editing, revealed: state.soundIdWithRevealedOptions == sound.id, playing: state.previewingSoundId == sound.id))
            index += 1
        }
        entries.append(.soundsInfo)

        // Edit mode swaps the rows' swipe options for a drag grip, so sounds can be reordered.
        var rightNavigationButton: ItemListNavigationButton?
        if sounds.count > 1 {
            if state.editing {
                rightNavigationButton = ItemListNavigationButton(content: .icon(.done), style: .bold, enabled: true, action: {
                    updateState { state in
                        var state = state
                        state.editing = false
                        return state
                    }
                })
            } else {
                rightNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Edit), style: .regular, enabled: true, action: {
                    updateState { state in
                        var state = state
                        state.editing = true
                        state.soundIdWithRevealedOptions = nil
                        return state
                    }
                })
            }
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Soundpad")), leftNavigationButton: nil, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal |> afterDisposed {
        previewDisposable.dispose()
    })
    // Rows are glass-inset; the full-width drag shadow would stick out past them.
    controller.reorderedItemHasShadow = false
    controller.setReorderEntry({ (fromIndex: Int, toIndex: Int, entries: [PatchgramSoundpadEntry]) -> Signal<Bool, NoError> in
        guard case let .sound(_, fromSound, _, _, _) = entries[fromIndex] else {
            return .single(false)
        }
        var referenceId: String?
        var beforeAll = false
        if toIndex < entries.count {
            switch entries[toIndex] {
            case let .sound(_, toSound, _, _, _):
                referenceId = toSound.id
            default:
                if entries[toIndex] < entries[fromIndex] {
                    beforeAll = true
                }
            }
        }
        var ids = PatchgramSoundpadStore.list().map { $0.id }
        ids.removeAll(where: { $0 == fromSound.id })
        if let referenceId, let referenceIndex = ids.firstIndex(of: referenceId) {
            ids.insert(fromSound.id, at: fromIndex < toIndex ? referenceIndex + 1 : referenceIndex)
        } else if beforeAll {
            ids.insert(fromSound.id, at: 0)
        } else {
            ids.append(fromSound.id)
        }
        PatchgramSoundpadStore.applyUserOrder(ids: ids)
        bumpRevision()
        return .single(true)
    })
    previewSoundImpl = { sound in
        guard let fileURL = PatchgramSoundpadStore.fileURL(for: sound), FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        updateState { state in
            var state = state
            state.previewingSoundId = sound.id
            return state
        }
        // The button goes back to play on its own when the sound ends — the preview signal completes
        // then, so nothing has to time it.
        previewDisposable.set(patchgramPlaySoundPreview(context: context, url: fileURL).start(completed: {
            Queue.mainQueue().async {
                updateState { state in
                    var state = state
                    if state.previewingSoundId == sound.id {
                        state.previewingSoundId = nil
                    }
                    return state
                }
            }
        }))
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c)
    }
    presentUndoImpl = { [weak controller] content in
        guard let controller else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
    }
    getControllerImpl = { [weak controller] in
        return controller
    }
    findRoutingNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramSoundpadEntryTag.routing) as? ItemListDisclosureItemNode
    }
    return controller
}
