import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import NotificationSoundSelectionUI
import LegacyMediaPickerUI
import UndoUI
import PatchgramDesignCore
import PatchgramSounds

// Patchgram → Misc → Notification sounds: the home of the local sound library. The default sound
// row opens the shared picker (the same one every per-chat entry point shows, so the Patchgram
// section looks identical everywhere); the rest of the screen is import and housekeeping. The
// sounds themselves also surface inside the stock picker — this screen exists so they can be
// added and deleted somewhere that is not tied to a particular chat.

private final class PatchgramNotificationSoundsArguments {
    let context: AccountContext
    let openDefaultSoundPicker: () -> Void
    let importFromFiles: () -> Void
    let previewSound: (PatchgramNotificationSoundRegistryEntry) -> Void
    let deleteSound: (PatchgramNotificationSoundRegistryEntry) -> Void

    init(context: AccountContext, openDefaultSoundPicker: @escaping () -> Void, importFromFiles: @escaping () -> Void, previewSound: @escaping (PatchgramNotificationSoundRegistryEntry) -> Void, deleteSound: @escaping (PatchgramNotificationSoundRegistryEntry) -> Void) {
        self.context = context
        self.openDefaultSoundPicker = openDefaultSoundPicker
        self.importFromFiles = importFromFiles
        self.previewSound = previewSound
        self.deleteSound = deleteSound
    }
}

private enum PatchgramNotificationSoundsSection: Int32 {
    case defaultSound
    case library
}

private enum PatchgramNotificationSoundsEntry: ItemListNodeEntry {
    enum StableId: Hashable {
        case index(Int32)
        case sound(String)
    }

    case defaultSound(title: String, value: String)
    case defaultSoundInfo(String)
    case libraryHeader(String)
    case importSound(String)
    case sound(index: Int32, entry: PatchgramNotificationSoundRegistryEntry)
    case libraryInfo(String)

    var section: ItemListSectionId {
        switch self {
        case .defaultSound, .defaultSoundInfo:
            return PatchgramNotificationSoundsSection.defaultSound.rawValue
        case .libraryHeader, .importSound, .sound, .libraryInfo:
            return PatchgramNotificationSoundsSection.library.rawValue
        }
    }

    var sortId: Int32 {
        switch self {
        case .defaultSound:
            return 0
        case .defaultSoundInfo:
            return 1
        case .libraryHeader:
            return 10
        case .importSound:
            return 11
        case let .sound(index, _):
            return 12 + index
        case .libraryInfo:
            return 999
        }
    }

    var stableId: StableId {
        switch self {
        case let .sound(_, entry):
            return .sound(entry.id)
        default:
            return .index(self.sortId)
        }
    }

    static func ==(lhs: PatchgramNotificationSoundsEntry, rhs: PatchgramNotificationSoundsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.defaultSound(lhsTitle, lhsValue), .defaultSound(rhsTitle, rhsValue)):
            return lhsTitle == rhsTitle && lhsValue == rhsValue
        case let (.defaultSoundInfo(lhsText), .defaultSoundInfo(rhsText)):
            return lhsText == rhsText
        case let (.libraryHeader(lhsText), .libraryHeader(rhsText)):
            return lhsText == rhsText
        case let (.importSound(lhsText), .importSound(rhsText)):
            return lhsText == rhsText
        case let (.sound(lhsIndex, lhsEntry), .sound(rhsIndex, rhsEntry)):
            return lhsIndex == rhsIndex && lhsEntry == rhsEntry
        case let (.libraryInfo(lhsText), .libraryInfo(rhsText)):
            return lhsText == rhsText
        default:
            return false
        }
    }

    static func <(lhs: PatchgramNotificationSoundsEntry, rhs: PatchgramNotificationSoundsEntry) -> Bool {
        return lhs.sortId < rhs.sortId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramNotificationSoundsArguments
        switch self {
        case let .defaultSound(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openDefaultSoundPicker()
            })
        case let .defaultSoundInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .libraryHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .importSound(text):
            let icon = PresentationResourcesItemList.uploadToneIcon(presentationData.theme)
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: icon, iconSize: nil, iconPlacement: .check, title: text, style: .left, textColor: .accent, checked: false, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.importFromFiles()
            })
        case let .sound(_, entry):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: entry.title, style: .left, checked: false, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.previewSound(entry)
            }, deleteAction: {
                arguments.deleteSound(entry)
            })
        case let .libraryInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

func patchgramNotificationSoundsController(context: AccountContext) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentUndoImpl: ((UndoOverlayContent) -> Void)?

    // Bumped after every store mutation so the list rebuilds; the store itself is plain files.
    let revisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    let revisionValue = Atomic<Int>(value: 0)
    let bumpRevision: () -> Void = {
        revisionPromise.set(revisionValue.modify { $0 + 1 })
    }

    let previewDisposable = MetaDisposable()

    let arguments = PatchgramNotificationSoundsArguments(
        context: context,
        openDefaultSoundPicker: {
            let controller = notificationSoundSelectionController(
                context: context,
                isModal: true,
                currentSound: .default,
                defaultSound: nil,
                patchgramCurrent: PatchgramNotificationSoundResolver.currentGlobalSound(),
                patchgramCompletion: { sound in
                    PatchgramNotificationSoundResolver.setGlobalSound(accountManager: context.sharedContext.accountManager, sound: sound)
                    bumpRevision()
                },
                completion: { _ in
                    // The stock selection has no meaning here: choosing a stock row simply means
                    // "no Patchgram default", which the patchgram completion already delivered.
                }
            )
            controller.navigationPresentation = .modal
            pushControllerImpl?(controller)
        },
        importFromFiles: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let picker = legacyICloudFilePicker(theme: presentationData.theme, mode: .import, documentTypes: ["public.mp3", "public.mpeg-4-audio", "public.aac-audio", "org.xiph.flac", "com.microsoft.waveform-audio"], completion: { urls in
                guard let url = urls.first else {
                    return
                }
                let reportFailure: (String) -> Void = { reason in
                    Queue.mainQueue().async {
                        presentUndoImpl?(.info(title: patchgramLocalized("Could not add sound"), text: reason, timeout: nil, customUndoText: nil))
                    }
                }
                // Not a precondition — see the soundpad's copy of this. In `.import` the picker
                // returns a copy in this app's own temporary directory, which has no security scope,
                // so `false` means there is nothing to ask for rather than that reading is refused.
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
                    let fileName = url.deletingPathExtension().lastPathComponent
                    let tempFile = EngineTempBox.shared.tempFile(fileName: "sound.\(url.pathExtension.isEmpty ? "mp3" : url.pathExtension)")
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
                    PatchgramNotificationSoundStore.add(fromURL: tempURL, title: fileName, source: .local, completion: { result in
                        Queue.mainQueue().async {
                            EngineTempBox.shared.dispose(tempFile)
                            switch result {
                            case let .success(entry):
                                bumpRevision()
                                if entry.duration >= PatchgramNotificationSoundStore.maximumDuration {
                                    presentUndoImpl?(.info(title: patchgramLocalized("Sound added"), text: patchgramLocalized("Trimmed to 29 seconds — iOS does not play longer notification sounds."), timeout: nil, customUndoText: nil))
                                } else {
                                    presentUndoImpl?(.info(title: patchgramLocalized("Sound added"), text: entry.title, timeout: nil, customUndoText: nil))
                                }
                            case .failure:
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
        previewSound: { entry in
            guard let fileURL = PatchgramNotificationSoundStore.fileURL(fileName: entry.fileName), FileManager.default.fileExists(atPath: fileURL.path) else {
                return
            }
            previewDisposable.set(patchgramPlaySoundPreview(context: context, url: fileURL).start())
        },
        deleteSound: { entry in
            PatchgramNotificationSoundStore.remove(id: entry.id, accountManager: context.sharedContext.accountManager)
            bumpRevision()
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        revisionPromise.get(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> map { presentationData, _, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        var entries: [PatchgramNotificationSoundsEntry] = []
        entries.append(.defaultSound(title: patchgramLocalized("Default sound"), value: settings.notificationSound?.title ?? "Telegram"))
        entries.append(.defaultSoundInfo(patchgramLocalized("Played for every chat without a sound of its own. A chat's own sound is set from its profile.")))

        entries.append(.libraryHeader(patchgramLocalized("My sounds").uppercased()))
        entries.append(.importSound(patchgramLocalized("Import from Files")))
        var index: Int32 = 0
        for entry in PatchgramNotificationSoundStore.list().sorted(by: { $0.addedAt > $1.addedAt }) {
            entries.append(.sound(index: index, entry: entry))
            index += 1
        }
        entries.append(.libraryInfo(patchgramLocalized("Up to 29 seconds. These sounds stay on this device and appear in every sound picker.")))

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Notification sounds")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal |> afterDisposed {
        previewDisposable.dispose()
    })
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentUndoImpl = { [weak controller] content in
        guard let controller else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
    }
    return controller
}

// Sound previews go through NotificationSoundSelectionUI's shared
// `patchgramPlaySoundPreview(context:url:)` — one audio-session dance, one bug-surface.
