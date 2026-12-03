import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import AccountContext
import AvatarNode
import SolidRoundedButtonNode
import PresentationDataUtils
import PatchgramDesignCore
import LegacyMediaPickerUI
import AlertUI

// Patchgram: "Add account from .session" — an editable list of `.session` files. Each file is
// parsed offline (structure + type), deduplicated by auth key, and validated over the network on
// "Add". Valid sessions become accounts (avatar shown); dead ones are marked red and dropped.

private final class PatchgramSessionFile {
    enum Status {
        case idle
        case checking
        case valid(peer: EnginePeer, recordId: AccountRecordId, context: AccountContext)
        case dead
    }

    let id: Int
    let url: URL
    let fileName: String
    let session: PatchgramImportedSession
    var status: Status = .idle

    init(id: Int, url: URL, fileName: String, session: PatchgramImportedSession) {
        self.id = id
        self.url = url
        self.fileName = fileName
        self.session = session
    }
}

// MARK: - File cell

private final class PatchgramSessionFileCell: UITableViewCell {
    static let reuseIdentifier = "PatchgramSessionFileCell"

    private let avatarNode: AvatarNode
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let activity = UIActivityIndicatorView(style: .medium)
    private var showsAvatar = false
    private let separatorLayer = CALayer()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        self.avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 16.0))
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.contentView.addSubview(self.avatarNode.view)
        self.contentView.addSubview(self.titleLabel)
        self.contentView.addSubview(self.subtitleLabel)
        self.contentView.addSubview(self.activity)

        self.titleLabel.font = Font.regular(17.0)
        self.subtitleLabel.font = Font.regular(13.0)
        self.activity.hidesWhenStopped = true
        self.separatorLayer.isHidden = true
        self.layer.addSublayer(self.separatorLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(theme: PresentationTheme, title: String, subtitle: String, isDead: Bool, isChecking: Bool, validPeer: (context: AccountContext, peer: EnginePeer)?) {
        self.backgroundColor = theme.list.itemBlocksBackgroundColor
        let selected = UIView()
        selected.backgroundColor = theme.list.itemHighlightedBackgroundColor
        self.selectedBackgroundView = selected
        self.tintColor = theme.list.itemAccentColor
        self.separatorLayer.backgroundColor = theme.list.itemBlocksSeparatorColor.cgColor

        self.titleLabel.text = title
        self.titleLabel.textColor = isDead ? theme.list.itemDestructiveColor : theme.list.itemPrimaryTextColor
        self.subtitleLabel.text = subtitle
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.activity.color = theme.list.itemSecondaryTextColor
        if isChecking {
            self.activity.startAnimating()
        } else {
            self.activity.stopAnimating()
        }

        if let validPeer = validPeer {
            self.showsAvatar = true
            self.avatarNode.isHidden = false
            self.avatarNode.setPeer(context: validPeer.context, theme: theme, peer: validPeer.peer, displayDimensions: CGSize(width: 40.0, height: 40.0))
        } else {
            self.showsAvatar = false
            self.avatarNode.isHidden = true
        }
        self.setNeedsLayout()
    }

    func updateLegacySeparator(isLast: Bool) {
        let leftInset: CGFloat = self.contentView.frame.minX + (self.showsAvatar ? 68.0 : 16.0)
        let pixel = 1.0 / UIScreen.main.scale
        self.separatorLayer.isHidden = isLast
        self.separatorLayer.frame = CGRect(x: leftInset, y: self.bounds.height - pixel, width: max(0.0, self.bounds.width - leftInset), height: pixel)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.contentView.bounds
        let leftInset: CGFloat = 16.0
        let rightInset: CGFloat = 16.0
        var textLeft = leftInset

        if self.showsAvatar {
            let size: CGFloat = 40.0
            self.avatarNode.frame = CGRect(x: leftInset, y: (bounds.height - size) / 2.0, width: size, height: size)
            self.avatarNode.updateSize(size: CGSize(width: size, height: size))
            textLeft = leftInset + size + 12.0
        }

        var textRight = bounds.width - rightInset
        if self.activity.isAnimating {
            let s = self.activity.bounds.size
            self.activity.frame = CGRect(x: bounds.width - rightInset - s.width, y: (bounds.height - s.height) / 2.0, width: s.width, height: s.height)
            textRight -= s.width + 12.0
        }

        let textWidth = max(0.0, textRight - textLeft)
        let hasSub = !(self.subtitleLabel.text ?? "").isEmpty
        if hasSub {
            self.titleLabel.frame = CGRect(x: textLeft, y: bounds.height / 2.0 - 21.0, width: textWidth, height: 21.0)
            self.subtitleLabel.frame = CGRect(x: textLeft, y: bounds.height / 2.0 + 2.0, width: textWidth, height: 17.0)
        } else {
            self.titleLabel.frame = CGRect(x: textLeft, y: (bounds.height - 21.0) / 2.0, width: textWidth, height: 21.0)
        }
    }
}

// MARK: - Controller

public final class PatchgramSessionImportController: ViewController, UITableViewDataSource, UITableViewDelegate {
    private let context: AccountContext
    private var presentationData: PresentationData

    private var controllerNode: PatchgramSessionImportControllerNode {
        return self.displayNode as! PatchgramSessionImportControllerNode
    }

    private var files: [PatchgramSessionFile] = []
    private var nextId: Int = 0
    private var isEditingList = false
    private var selectedIds = Set<Int>()
    private var isImporting = false
    private var didImport = false
    private var didPresentPicker = false
    private var initialFileURL: URL?
    private var initialFileName: String?

    private var validationDisposableByFile: [Int: MetaDisposable] = [:]
    private var accountInUseDisposables: [Int: MetaDisposable] = [:]
    private var pendingValidations = 0

    public init(context: AccountContext, initialFileURL: URL? = nil, initialFileName: String? = nil) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.initialFileURL = initialFileURL
        self.initialFileName = initialFileName

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData, style: PatchgramDesign.isLegacyDesignEnabled ? .legacy : .glass))

        self.navigationPresentation = .modal
        self.title = patchgramLocalized("Add from .session")
        self.updateNavigationItems(animated: false)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        for (_, disposable) in self.validationDisposableByFile {
            disposable.dispose()
        }
        for (_, disposable) in self.accountInUseDisposables {
            disposable.dispose()
        }
    }

    override public func loadDisplayNode() {
        self.displayNode = PatchgramSessionImportControllerNode(presentationData: self.presentationData, addAction: { [weak self] in
            self?.bottomButtonPressed()
        })
        let tableView = self.controllerNode.tableView
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(PatchgramSessionFileCell.self, forCellReuseIdentifier: PatchgramSessionFileCell.reuseIdentifier)
        self.updateBottomButton()
        self.displayNodeDidLoad()
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !self.didPresentPicker {
            self.didPresentPicker = true
            Queue.mainQueue().after(0.35, { [weak self] in
                guard let self, self.files.isEmpty else {
                    return
                }
                if let initialFileURL = self.initialFileURL {
                    let initialFileName = self.initialFileName
                    self.initialFileURL = nil
                    self.initialFileName = nil
                    self.parseAndAdd(urls: [initialFileURL], fileNames: [initialFileName ?? initialFileURL.lastPathComponent])
                } else {
                    self.presentFilePicker()
                }
            })
        }
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.controllerNode.containerLayoutUpdated(layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }

    // MARK: File picking + parsing

    private func presentFilePicker() {
        // Only .session files are selectable — see patchgramSessionDocumentTypes(). The extension
        // is still re-checked in parseAndAdd, because a file can also arrive from a chat
        // (initialFileURL), which never goes through this picker.
        let controller = legacyICloudFilePicker(theme: self.presentationData.theme, mode: .import, hasMultiselection: true, documentTypes: patchgramSessionDocumentTypes(), completion: { [weak self] urls in
            guard let self, !urls.isEmpty else {
                return
            }
            self.parseAndAdd(urls: urls)
        })
        self.present(controller, in: .window(.root))
    }

    private func parseAndAdd(urls: [URL], fileNames: [String]? = nil) {
        Queue.concurrentDefaultQueue().async { [weak self] in
            var parsed: [(URL, String, PatchgramImportedSession)] = []
            var invalidCount = 0
            for (index, url) in urls.enumerated() {
                let fileName = fileNames.flatMap { index < $0.count ? $0[index] : nil } ?? url.lastPathComponent
                guard (fileName as NSString).pathExtension.lowercased() == "session" else {
                    invalidCount += 1
                    continue
                }
                let coordinated = url.startAccessingSecurityScopedResource()
                do {
                    let session = try patchgramParseSessionFile(path: url.path)
                    parsed.append((url, fileName, session))
                } catch {
                    invalidCount += 1
                }
                if coordinated {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            Queue.mainQueue().async {
                self?.integrateParsed(parsed, invalidCount: invalidCount)
            }
        }
    }

    private func integrateParsed(_ parsed: [(URL, String, PatchgramImportedSession)], invalidCount: Int) {
        var addedCount = 0
        for (url, name, session) in parsed {
            // Deduplicate by auth key: the same session (even renamed) is never added twice.
            if self.files.contains(where: { $0.session.authKey == session.authKey }) {
                continue
            }
            let file = PatchgramSessionFile(id: self.nextId, url: url, fileName: name, session: session)
            self.nextId += 1
            self.files.append(file)
            addedCount += 1
        }

        self.controllerNode.tableView.reloadData()
        self.updateNavigationItems(animated: true)
        self.updateBottomButton()

        // Only surface an error if the user picked files but none could be added because they were
        // invalid (duplicates are skipped silently, by design).
        if addedCount == 0 && invalidCount > 0 {
            let text = patchgramLocalized(invalidCount == 1 ? "This file isn't a valid Pyrogram/Telethon session." : "These files aren't valid Pyrogram/Telethon sessions.")
            self.present(textAlertController(context: self.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]), in: .window(.root))
        }
    }

    // MARK: Import (validation)

    private func startImport() {
        guard !self.files.isEmpty, !self.isImporting, !self.didImport else {
            return
        }
        self.isImporting = true
        self.pendingValidations = self.files.count
        for file in self.files {
            file.status = .checking
        }
        self.controllerNode.tableView.reloadData()
        self.updateNavigationItems(animated: true)
        self.updateBottomButton()

        for file in self.files {
            let disposable = MetaDisposable()
            self.validationDisposableByFile[file.id] = disposable
            disposable.set((patchgramImportAndValidateAnySession(context: self.context, session: file.session)
            |> deliverOnMainQueue).start(next: { [weak self, weak file] result in
                guard let self, let file = file else {
                    return
                }
                switch result {
                case let .success(id, accountContext, peer):
                    file.status = .valid(peer: peer, recordId: id, context: accountContext)
                    // Keep the (non-primary) account connected so its avatar keeps loading while
                    // the result card is shown. Released on dismiss; after "Done" the account can
                    // become primary.
                    let inUse = MetaDisposable()
                    inUse.set(accountContext.sharedContext.setAccountUserInterfaceInUse(id))
                    self.accountInUseDisposables[file.id] = inUse
                case let .failure(id):
                    file.status = .dead
                    if let id = id {
                        let _ = patchgramRemoveImportedAccount(context: self.context, id: id).start()
                    }
                }
                self.reloadRow(forFileId: file.id)
                self.pendingValidations -= 1
                if self.pendingValidations <= 0 {
                    self.isImporting = false
                    self.didImport = true
                    self.controllerNode.tableView.reloadData()
                    self.updateNavigationItems(animated: true)
                    self.updateBottomButton()
                }
            }))
        }
    }

    private func reloadRow(forFileId id: Int) {
        guard let index = self.files.firstIndex(where: { $0.id == id }) else {
            return
        }
        self.controllerNode.tableView.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
    }

    // MARK: Editing / deletion

    private func removeFile(at index: Int) {
        guard index >= 0 && index < self.files.count else {
            return
        }
        let file = self.files.remove(at: index)
        self.selectedIds.remove(file.id)
        self.validationDisposableByFile[file.id]?.dispose()
        self.validationDisposableByFile[file.id] = nil
        self.accountInUseDisposables[file.id]?.dispose()
        self.accountInUseDisposables[file.id] = nil
    }

    private func deleteSelected() {
        let ids = self.selectedIds
        guard !ids.isEmpty else {
            return
        }
        self.files.removeAll(where: { ids.contains($0.id) })
        for id in ids {
            self.validationDisposableByFile[id]?.dispose()
            self.validationDisposableByFile[id] = nil
            self.accountInUseDisposables[id]?.dispose()
            self.accountInUseDisposables[id] = nil
        }
        self.selectedIds.removeAll()
        if self.files.count < 2 {
            self.setEditingList(false)
        }
        self.controllerNode.tableView.reloadData()
        self.updateNavigationItems(animated: true)
        self.updateBottomButton()
    }

    private func setEditingList(_ editing: Bool) {
        if self.isEditingList == editing {
            return
        }
        self.isEditingList = editing
        self.selectedIds.removeAll()
        self.controllerNode.tableView.setEditing(editing, animated: true)
        self.controllerNode.tableView.reloadData()
        self.updateNavigationItems(animated: true)
        self.updateBottomButton()
    }

    // MARK: Chrome (nav bar + bottom button)

    private func updateNavigationItems(animated: Bool) {
        if self.isEditingList {
            let deleteItem = UIBarButtonItem(title: patchgramLocalizedFormat("Delete selected (%d)", self.selectedIds.count), style: .plain, target: self, action: #selector(self.deletePressed))
            deleteItem.tintColor = self.presentationData.theme.list.itemDestructiveColor
            deleteItem.isEnabled = !self.selectedIds.isEmpty
            self.navigationItem.setLeftBarButton(deleteItem, animated: animated)
            self.navigationItem.setRightBarButton(UIBarButtonItem(title: patchgramLocalized("Done"), style: .done, target: self, action: #selector(self.editDonePressed)), animated: animated)
        } else {
            let leftTitle = self.didImport ? patchgramLocalized("Close") : patchgramLocalized("Cancel")
            self.navigationItem.setLeftBarButton(UIBarButtonItem(title: leftTitle, style: .plain, target: self, action: #selector(self.cancelPressed)), animated: animated)
            if self.files.count >= 2 && !self.isImporting && !self.didImport {
                self.navigationItem.setRightBarButton(UIBarButtonItem(title: patchgramLocalized("Edit"), style: .plain, target: self, action: #selector(self.editPressed)), animated: animated)
            } else {
                self.navigationItem.setRightBarButton(nil, animated: animated)
            }
        }
    }

    private func updateBottomButton() {
        if self.isEditingList {
            self.controllerNode.setButtonHidden(true)
            return
        }
        self.controllerNode.setButtonHidden(false)
        if self.didImport {
            self.controllerNode.button.title = patchgramLocalized("Done")
            self.controllerNode.button.isEnabled = true
        } else if self.isImporting {
            self.controllerNode.button.title = patchgramLocalized("Adding…")
            self.controllerNode.button.isEnabled = false
        } else {
            self.controllerNode.button.title = patchgramLocalized("Add")
            self.controllerNode.button.isEnabled = !self.files.isEmpty
        }
    }

    private func bottomButtonPressed() {
        if self.didImport {
            self.finishAndSwitch()
        } else {
            self.startImport()
        }
    }

    private func finishAndSwitch() {
        // Switch into the first valid account (if any); the records already exist regardless.
        var switchId: AccountRecordId?
        for file in self.files {
            if case let .valid(_, recordId, _) = file.status {
                switchId = recordId
                break
            }
        }
        self.dismiss()
        if let switchId = switchId {
            self.context.sharedContext.switchToAccount(id: switchId, fromSettingsController: nil, withChatListController: nil)
        }
    }

    @objc private func cancelPressed() {
        // Remove any records that were created for still-listed valid files only if the user
        // cancels BEFORE finishing — after import the accounts are intentionally kept.
        self.dismiss()
    }

    @objc private func editPressed() {
        self.setEditingList(true)
    }

    @objc private func editDonePressed() {
        self.setEditingList(false)
    }

    @objc private func deletePressed() {
        self.deleteSelected()
    }

    // MARK: UITableViewDataSource

    public func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }

    // Section 0: the picked files. Section 1: the "add a file" row.
    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 {
            return self.files.count
        } else {
            return (!self.isEditingList && !self.isImporting && !self.didImport) ? 1 : 0
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let theme = self.presentationData.theme
        if indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: PatchgramSessionFileCell.reuseIdentifier, for: indexPath) as! PatchgramSessionFileCell
            let file = self.files[indexPath.row]
            var isDead = false
            var isChecking = false
            var validPeer: (context: AccountContext, peer: EnginePeer)?
            // Before validation (or on failure) the card shows the file name + session type; once
            // an account is confirmed it flips to the account's name + id/username.
            var title = file.fileName
            var subtitle = file.session.type.displayName
            switch file.status {
            case .idle:
                break
            case .checking:
                isChecking = true
            case let .valid(peer, _, accountContext):
                validPeer = (accountContext, peer)
                title = peer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder)
                var detail = "id \(peer.id.id._internalGetInt64Value())"
                if let username = peer.addressName, !username.isEmpty {
                    detail += "   @\(username)"
                }
                subtitle = detail
            case .dead:
                isDead = true
            }
            cell.configure(theme: theme, title: title, subtitle: subtitle, isDead: isDead, isChecking: isChecking, validPeer: validPeer)
            return cell
        } else {
            let cell = tableView.dequeueReusableCell(withIdentifier: "add") ?? UITableViewCell(style: .default, reuseIdentifier: "add")
            cell.backgroundColor = theme.list.itemBlocksBackgroundColor
            cell.textLabel?.text = patchgramLocalized("Add a .session file")
            cell.textLabel?.textColor = theme.list.itemAccentColor
            cell.textLabel?.textAlignment = .center
            cell.textLabel?.font = Font.regular(17.0)
            let selected = UIView()
            selected.backgroundColor = theme.list.itemHighlightedBackgroundColor
            cell.selectedBackgroundView = selected
            return cell
        }
    }

    public func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return indexPath.section == 0 ? 62.0 : (PatchgramDesign.isLegacyDesignEnabled ? 44.0 : 52.0)
    }

    public func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard !self.isEditingList && !self.isImporting && !self.didImport else {
            return nil
        }
        if section == 1 && self.files.isEmpty {
            return patchgramLocalized("Select a .session file exported from Pyrogram or Telethon.")
        }
        return nil
    }

    // MARK: UITableViewDelegate — editing / reorder / selection

    public func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == 0 && !self.isImporting && !self.didImport
    }

    public func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        // `.none` so editing mode shows selection circles (via allowsMultipleSelectionDuringEditing)
        // rather than the red delete-minus; swipe-to-delete is handled separately.
        return .none
    }

    public func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == 0
    }

    public func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == 0 && !self.isImporting && !self.didImport
    }

    public func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        let file = self.files.remove(at: sourceIndexPath.row)
        self.files.insert(file, at: min(destinationIndexPath.row, self.files.count))
    }

    public func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath, toProposedIndexPath proposedDestinationIndexPath: IndexPath) -> IndexPath {
        // Keep reordering inside the files section — the "add" row can't be crossed.
        if proposedDestinationIndexPath.section != 0 {
            return IndexPath(row: max(0, self.files.count - 1), section: 0)
        }
        return proposedDestinationIndexPath
    }

    public func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 0, !self.isImporting, !self.didImport else {
            return nil
        }
        let delete = UIContextualAction(style: .destructive, title: patchgramLocalized("Delete"), handler: { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            self.removeFile(at: indexPath.row)
            tableView.deleteRows(at: [indexPath], with: .automatic)
            if self.files.count < 2 && self.isEditingList {
                self.setEditingList(false)
            }
            self.updateNavigationItems(animated: true)
            self.updateBottomButton()
            completion(true)
        })
        return UISwipeActionsConfiguration(actions: [delete])
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if self.isEditingList {
            if indexPath.section == 0 {
                self.selectedIds.insert(self.files[indexPath.row].id)
                self.updateNavigationItems(animated: false)
            }
            return
        }
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            self.presentFilePicker()
        }
    }

    public func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        if self.isEditingList && indexPath.section == 0 {
            self.selectedIds.remove(self.files[indexPath.row].id)
            self.updateNavigationItems(animated: false)
        }
    }
}

// MARK: - Node (table + bottom button host)

private final class PatchgramSessionTableView: UITableView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard PatchgramDesign.isLegacyDesignEnabled else {
            return
        }
        // Refresh after edits/reordering too: the first and last file can change in place.
        for cell in self.visibleCells {
            guard let indexPath = self.indexPath(for: cell) else {
                continue
            }
            var corners: CACornerMask = []
            if indexPath.row == 0 {
                corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
            }
            let isLast = indexPath.row == self.numberOfRows(inSection: indexPath.section) - 1
            if isLast {
                corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
            }
            if let fileCell = cell as? PatchgramSessionFileCell {
                fileCell.updateLegacySeparator(isLast: isLast)
            }
            cell.layer.cornerRadius = 11.0
            cell.layer.maskedCorners = corners
            cell.clipsToBounds = true
        }
    }
}

private final class PatchgramSessionImportControllerNode: ViewControllerTracingNode {
    let tableView: UITableView
    let button: SolidRoundedButtonNode

    private let presentationData: PresentationData
    private var buttonHidden = false
    private var validLayout: (ContainerViewLayout, CGFloat)?

    init(presentationData: PresentationData, addAction: @escaping () -> Void) {
        self.presentationData = presentationData
        self.tableView = PatchgramSessionTableView(frame: CGRect(), style: PatchgramDesign.isLegacyDesignEnabled ? .grouped : .insetGrouped)
        self.button = SolidRoundedButtonNode(title: patchgramLocalized("Add"), theme: SolidRoundedButtonTheme(theme: presentationData.theme), glass: !PatchgramDesign.isLegacyDesignEnabled, height: 50.0, cornerRadius: PatchgramDesign.isLegacyDesignEnabled ? 11.0 : 25.0)

        super.init()

        self.backgroundColor = presentationData.theme.list.blocksBackgroundColor
        self.tableView.backgroundColor = presentationData.theme.list.blocksBackgroundColor
        self.tableView.separatorColor = presentationData.theme.list.itemBlocksSeparatorColor
        if PatchgramDesign.isLegacyDesignEnabled {
            // Grouped UIKit tables draw outer section rules. Legacy blocks only separate rows.
            self.tableView.separatorStyle = .none
        }
        self.tableView.allowsMultipleSelectionDuringEditing = true
        self.tableView.keyboardDismissMode = .onDrag
        self.tableView.contentInsetAdjustmentBehavior = .never

        self.button.pressed = {
            addAction()
        }
        self.addSubnode(self.button)
    }

    override func didLoad() {
        super.didLoad()
        // Behind the bottom button (which is a subnode added in init).
        self.view.insertSubview(self.tableView, at: 0)
    }

    func setButtonHidden(_ hidden: Bool) {
        if self.buttonHidden != hidden {
            self.buttonHidden = hidden
            self.button.isHidden = hidden
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }
    }

    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.validLayout = (layout, navigationBarHeight)

        let bottomInset = layout.intrinsicInsets.bottom
        let buttonSideInset: CGFloat = 16.0
        let buttonWidth = layout.size.width - buttonSideInset * 2.0
        let buttonHeight = self.button.updateLayout(width: buttonWidth, transition: transition)
        let buttonY = layout.size.height - bottomInset - 16.0 - buttonHeight
        transition.updateFrame(node: self.button, frame: CGRect(x: buttonSideInset, y: buttonY, width: buttonWidth, height: buttonHeight))

        let tableBottom = self.buttonHidden ? (layout.size.height - bottomInset) : (buttonY - 8.0)
        let tableSideInset: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 16.0 : 0.0
        self.tableView.frame = CGRect(x: tableSideInset, y: navigationBarHeight, width: layout.size.width - tableSideInset * 2.0, height: max(0.0, tableBottom - navigationBarHeight))
    }
}
