import Foundation
import Observation
import OSLog
import TDShim

/// Receives lifecycle events from a `TDClient` that need to be reflected in
/// the wider app (registry updates, account removal). Held weakly by TDClient.
@MainActor
protocol TDClientLifecycleDelegate: AnyObject {
    /// `getMe()` returned. Implementor should harvest display name, phone,
    /// user id into the account record.
    func tdClient(_ client: TDClient, didFetchMe me: User)
    /// TDClient self-destructed (stuck-loggingOut watchdog forced a local
    /// `destroy()`). Implementor should drop the account record + dir,
    /// mirroring user-initiated removal.
    ///
    /// **Re-entrancy contract:** the watchdog can fire AFTER an
    /// `awaitClosed()` timeout, by which time the controller may have
    /// already moved on to a different active account. Implementors MUST
    /// identity-check `client` (e.g. `client.account.id == activeAccountId`)
    /// before acting, or they'll remove the wrong account.
    func tdClient(_ client: TDClient, didDestroyItselfWithReason reason: TDClientDestroyReason)
}

enum TDClientDestroyReason: Equatable {
    case stuckLoggingOut
}

@Observable
@MainActor
final class TDClient {

    let account: Account
    var useTestDc: Bool { account.useTestDc }

    private(set) var authState: AuthState = .starting
    private(set) var me: User? = nil
    private(set) var lastError: String? = nil
    let userNames = UserNamesStore()
    private(set) var chatList: ChatListStore? = nil
    private(set) var activeHistory: ChatHistoryStore? = nil

    func setActiveHistory(_ store: ChatHistoryStore?) {
        activeHistory = store
    }

    func makeChatHistoryLoader() -> ChatHistoryLoader? {
        guard let client else { return nil }
        return TDLibChatHistoryLoader(client: client)
    }

    private(set) var activeStickerPicker: StickerPickerStore? = nil

    func setActiveStickerPicker(_ store: StickerPickerStore?) {
        activeStickerPicker = store
    }

    func makeStickerPickerLoader() -> StickerPickerLoader? {
        guard let client else { return nil }
        return TDLibStickerPickerLoader(client: client)
    }

    /// Auth-state transitions and user-initiated lifecycle calls log at `.notice`
    /// (default level). `.notice` is reliably persisted by Apple's unified log;
    /// `.info` is memory-only for non-system subsystems and disappears from
    /// `log show` after a brief window. Without persistence it's impossible to
    /// tell post-hoc whether a logging-out transition came from the user or from
    /// a server-initiated kick.
    private let logger = Logger(subsystem: "com.isaac.tgwatch", category: "tdlib")
    private let manager: TDLibClientManager
    private weak var delegate: TDClientLifecycleDelegate?
    private let qrLinkPublisher: QrLinkPublisher = .defaultProduction()
    /// Per-process UUID exposed to QrLinkPublisher so the CLI can detect a
    /// watch restart mid-poll.
    private let sessionId = UUID()
    private var client: TDLibClient?

    private var hasSentTdlibParameters = false
    private var hasFetchedMe = false

    /// Resumed when the active TDLib client reaches `authorizationStateClosed`.
    /// Multiple waiters are supported so concurrent callers (e.g.
    /// `awaitClosed()` from `AccountManager.switchTo` overlapping with the
    /// stuck-loggingOut watchdog inside `forceDestroy()`) don't clobber each
    /// other's continuation.
    private var closingContinuations: [CheckedContinuation<Void, Never>] = []

    /// Watchdog armed when authState enters `.loggingOut`. If the state hasn't
    /// changed after `kStuckLoggingOutTimeout` it calls `client.destroy()` to
    /// force a local-only logout. Cancelled on any other auth-state transition.
    private var stuckLoggingOutTask: Task<Void, Never>?

    init(account: Account, manager: TDLibClientManager, delegate: TDClientLifecycleDelegate) {
        self.account = account
        self.manager = manager
        self.delegate = delegate
    }

    /// Submits the cloud password. Returns `nil` on success, or a user-facing
    /// error message (see `passwordSubmitErrorMessage`) on failure. Does not
    /// touch the shared `lastError` — the password screen owns its own alert.
    func submitPassword(_ password: String) async -> String? {
        guard let client else { return nil }
        do {
            _ = try await client.checkAuthenticationPassword(password: password)
            return nil
        } catch {
            logger.warning("checkAuthenticationPassword failed: \(error.localizedDescription, privacy: .public)")
            return passwordSubmitErrorMessage(error)
        }
    }

    /// Re-requests QR authentication from the `waitPassword` state, driving
    /// TDLib back to `waitOtherDeviceConfirmation`. Valid because
    /// `requestQrCodeAuthentication` is callable from `authorizationStateWaitPassword`
    /// when no auth query is pending. Returns `nil` on success, or a user-facing
    /// error message on failure. Does not touch `authState` — the QR screen
    /// renders via the normal `updateAuthorizationState` path; on failure the
    /// caller (the password screen) shows the message in its own alert and stays
    /// put, so we deliberately avoid the `.failed` transition that
    /// `requestQrCodeAuthenticationIfNeeded()` performs.
    func returnToQrCode() async -> String? {
        guard let client else { return nil }
        logger.notice("returnToQrCode requested by UI")
        do {
            _ = try await client.requestQrCodeAuthentication(otherUserIds: [])
            return nil
        } catch {
            logger.warning("returnToQrCode failed: \(error.localizedDescription, privacy: .public)")
            return humanMessage(error)
        }
    }

    func logOut() async {
        guard let client else { return }
        lastError = nil
        logger.notice("logOut requested by UI")
        do {
            _ = try await client.logOut()
        } catch {
            logger.warning("logOut failed: \(error.localizedDescription, privacy: .public)")
            lastError = humanMessage(error)
        }
    }

    /// Closes the TDLib client without ending the server-side session. Used
    /// by `AccountManager` when switching to a different account: the
    /// previous account stays signed in, its db dir stays valid. Pair with
    /// `awaitClosed()`.
    func close() async {
        guard let client else { return }
        do {
            _ = try await client.close()
        } catch {
            logger.warning("client.close failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Awaits `authorizationStateClosed` (or 5s timeout). Used by
    /// `AccountManager` to orchestrate switch / removal. Safe to call when
    /// `client` is nil — resolves immediately.
    func awaitClosed(timeout: TimeInterval = 5) async {
        guard client != nil else { return }
        if case .closed = authState { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.closingContinuations.append(continuation)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if !self.closingContinuations.isEmpty {
                        self.logger.warning("awaitClosed: timed out after \(Int(timeout))s; forcing recreate")
                        self.resumeClosingIfPending()
                    }
                }
            }
        }
    }

    func start() {
        switch validateSecrets(apiId: Secrets.apiId, apiHash: Secrets.apiHash) {
        case .failure(let err):
            authState = .failed(err.humanMessage)
            return
        case .success:
            break
        }

        qrLinkPublisher.clear()
        let logger = self.logger
        let client = manager.createClient { [weak self] data, callbackClient in
            let update: Update
            do {
                update = try callbackClient.decoder.decode(Update.self, from: data)
            } catch {
                logger.warning("update decode failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.handle(update)
            }
        }
        self.client = client

        let verbosity: Int = ProcessInfo.processInfo.environment["TGWATCH_TDLIB_VERBOSITY"]
            .flatMap { Int($0) } ?? 1
        Task { [logger, client] in
            do {
                _ = try await client.setLogVerbosityLevel(newVerbosityLevel: verbosity)
            } catch {
                logger.warning("setLogVerbosityLevel failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func handle(_ update: Update) {
        if case .updateAuthorizationState(let upd) = update {
            lastError = nil
            let mapped = mapAuthState(upd.authorizationState)
            authState = mapped
            logger.notice("authState -> \(String(describing: mapped), privacy: .public)")

            switch mapped {
            case .waitOtherDeviceConfirmation(let link):
                qrLinkPublisher.publish(link: link, useTestDc: useTestDc, sessionId: sessionId)
            default:
                qrLinkPublisher.clear()
            }

            if case .waitTdlibParameters = mapped, !hasSentTdlibParameters {
                hasSentTdlibParameters = true
                sendTdlibParameters()
            }
            if case .waitPhoneNumber = mapped {
                requestQrCodeAuthenticationIfNeeded()
            }
            if case .ready = mapped {
                if !hasFetchedMe {
                    hasFetchedMe = true
                    fetchMe()
                }
                if chatList == nil, let client {
                    chatList = ChatListStore(
                        loader: TDLibChatListLoader(client: client),
                        selfUserId: me?.id,
                        userNames: userNames,
                        coalesceUpdates: true
                    )
                }
            }
            if case .loggingOut = mapped {
                chatList = nil
                activeHistory = nil
                activeStickerPicker = nil
                armStuckLoggingOutWatchdog()
            } else {
                stuckLoggingOutTask?.cancel()
                stuckLoggingOutTask = nil
            }
            if case .closed = mapped {
                chatList = nil
                activeHistory = nil
                activeStickerPicker = nil
                resumeClosingIfPending()
            }
            return
        }

        userNames.handle(update)
        chatList?.handle(update)
        activeHistory?.handle(update)
        activeStickerPicker?.handle(update)
    }

    /// Fired on every `waitPhoneNumber` transition. TDLib advances to
    /// `waitOtherDeviceConfirmation` immediately on success so we don't see
    /// `waitPhoneNumber` twice in one session; on the off chance we do (e.g.
    /// logout loop), TDLib treats the second call as idempotent or errors —
    /// both handled.
    private func requestQrCodeAuthenticationIfNeeded() {
        guard let client else { return }
        Task { [logger, client] in
            do {
                _ = try await client.requestQrCodeAuthentication(otherUserIds: [])
            } catch {
                logger.warning("requestQrCodeAuthentication failed: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor [weak self] in
                    self?.lastError = humanMessage(error)
                    self?.authState = .failed(humanMessage(error))
                }
            }
        }
    }

    /// Number of seconds we wait for `.loggingOut` to clear on its own before
    /// concluding that TDLib is stuck and forcing a local destroy. A normal
    /// client-initiated logout completes in well under 2s; we picked 15s to
    /// stay comfortably above that while still recovering quickly.
    private static let kStuckLoggingOutTimeout: TimeInterval = 15

    /// Recovery for the "TDLib is stuck on .loggingOut forever" failure mode
    /// we hit when Telegram's backend force-terminates the session unilaterally
    /// (e.g. anti-third-party-client heuristic kicks in). The local db is left
    /// marked "logging out, please confirm with server" but the corresponding
    /// auth_key is already gone server-side, so every reconnect to the home DC
    /// fails with `auth_key_id mismatch` and the logout never completes —
    /// TDLib has no built-in timeout for this loop.
    ///
    /// `client.destroy()` drops the local db without server confirmation, which
    /// breaks the loop. With multi-account, the destroy is followed by a
    /// delegate callback so `AccountManager` can drop this account's record +
    /// dir entirely (matching the "logout = remove" UX). See
    /// CLAUDE.md "TDLib gets stuck on authorizationStateLoggingOut" gotcha.
    private func armStuckLoggingOutWatchdog() {
        stuckLoggingOutTask?.cancel()
        let timeout = Self.kStuckLoggingOutTimeout
        stuckLoggingOutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            await self.forceDestroyIfStillStuck(timeout: timeout)
        }
    }

    private func forceDestroyIfStillStuck(timeout: TimeInterval) async {
        guard case .loggingOut = authState else { return }
        logger.notice("authState stuck on loggingOut for \(Int(timeout))s — calling destroy()")
        await forceDestroy()
    }

    /// Calls `destroy()` on the active TDLib client, awaits the resulting
    /// `authorizationStateClosed`, then signals the delegate so
    /// `AccountManager` can drop this account's record + dir.
    private func forceDestroy() async {
        guard let captured = client else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.closingContinuations.append(continuation)
            Task { [logger, captured] in
                do {
                    _ = try await captured.destroy()
                } catch {
                    logger.warning("destroy() failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if !self.closingContinuations.isEmpty {
                        self.logger.warning("forceDestroy: timed out waiting for closed; forcing recreate")
                        self.resumeClosingIfPending()
                    }
                }
            }
        }

        me = nil
        chatList = nil
        activeHistory = nil
        activeStickerPicker = nil
        hasSentTdlibParameters = false
        hasFetchedMe = false
        lastError = nil
        qrLinkPublisher.clear()
        stuckLoggingOutTask = nil
        client = nil
        // authState was already moved to .closed by handle(update) when
        // TDLib emitted authorizationStateClosed after destroy().
        delegate?.tdClient(self, didDestroyItselfWithReason: .stuckLoggingOut)
    }

    private func sendTdlibParameters() {
        guard let client else { return }
        let useTest = self.useTestDc
        let dbDir = Self.databaseDirectory(accountId: account.id)
        Task { [logger, client] in
            do {
                _ = try await client.setTdlibParameters(
                    apiHash: Secrets.apiHash,
                    apiId: Secrets.apiId,
                    applicationVersion: "0.1",
                    databaseDirectory: dbDir.path,
                    databaseEncryptionKey: nil,
                    deviceModel: patchgramWatchModelName(),
                    filesDirectory: dbDir.path,
                    systemLanguageCode: "en",
                    systemVersion: nil,
                    useChatInfoDatabase: true,
                    useFileDatabase: true,
                    useMessageDatabase: true,
                    useSecretChats: false,
                    useTestDc: useTest
                )
            } catch {
                logger.error("setTdlibParameters failed: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor [weak self] in
                    self?.authState = .failed(humanMessage(error))
                }
            }
        }
    }

    private func fetchMe() {
        guard let client else { return }
        Task { [logger, client] in
            do {
                let user = try await client.getMe()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.me = user
                    self.chatList?.setSelfUserId(user.id)
                    self.delegate?.tdClient(self, didFetchMe: user)
                }
            } catch {
                logger.warning("getMe failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func resumeClosingIfPending() {
        let waiters = closingContinuations
        closingContinuations.removeAll()
        for c in waiters {
            c.resume()
        }
    }

    /// Per-account TDLib database directory:
    /// `<applicationSupport>/tdlib/<accountId.uuidString>/`.
    nonisolated static func databaseDirectory(accountId: UUID) -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("tdlib", isDirectory: true)
        let dir = base.appendingPathComponent(accountId.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - Patchgram badge artwork

extension TDClient {
    /// Resolves one custom-emoji id to downloaded sticker artwork, for PatchgramEmojiBadgeCache.
    /// Returns nil when the emoji is unknown, carries an unsupported format, or its file cannot
    /// be downloaded — the caller falls back to the built-in badge mark.
    func fetchCustomEmojiSticker(emojiId: Int64) async -> (localPath: String, format: StickerFormatKind)? {
        guard let client else { return nil }
        guard let stickers = try? await client.getCustomEmojiStickers(customEmojiIds: [TdInt64(emojiId)]),
              let sticker = stickers.stickers.first(where: {
                  if case .stickerFullTypeCustomEmoji(let full) = $0.fullType {
                      return full.customEmojiId.rawValue == emojiId
                  }
                  return false
              }) else {
            return nil
        }
        let format: StickerFormatKind
        switch sticker.format {
        case .stickerFormatWebp: format = .webp
        case .stickerFormatTgs: format = .tgs
        default: return nil
        }
        // Badge artwork is a few KB; a synchronous download returns with local.path final and
        // spares this path any updateFile bookkeeping.
        let file = (try? await client.downloadFile(fileId: sticker.sticker.id, limit: 0, offset: 0, priority: 1, synchronous: true)) ?? sticker.sticker
        guard file.local.isDownloadingCompleted, !file.local.path.isEmpty else { return nil }
        return (file.local.path, format)
    }
}

// MARK: - Patchgram profile card

/// What the profile card shows beyond the chat row it was opened from. Everything optional:
/// each field renders only when TDLib produced it.
struct PatchgramProfileDetails: Equatable {
    var username: String? = nil
    /// Additional active usernames past the first, for the "also @x" line.
    var otherUsernames: [String] = []
    var about: String? = nil
    var memberCount: Int? = nil
    /// The user's phone with a leading +; nil for a user whose privacy hides it (the card
    /// prints "hidden" — absence of the number IS the information).
    var phone: String? = nil
    var isUser: Bool = false
    /// Bots are users on the wire but not in the profile: no phone row (a bot cannot have one,
    /// so "hidden" would be nonsense) and no online status (their presence is fake — TDLib
    /// reports bots as perpetually online).
    var isBot: Bool = false
    var statusText: String? = nil
    var birthday: String? = nil
    var businessAddress: String? = nil
    /// Datacenter id + city, decoded from the profile photo's remote file id — the same value
    /// the iOS profile's "datacenter" row shows. Nil without a photo or on a format change.
    var datacenter: String? = nil
    /// When the current user joined the channel or group, formatted — the iOS "joined date" row.
    var joinedDate: String? = nil
}

extension TDClient {
    /// Loads the profile card's details for one chat. Errors collapse to empty fields — the
    /// card is a summary, not a place to surface TDLib error strings.
    func fetchProfileDetails(chatId: Int64, chatType: ChatType) async -> PatchgramProfileDetails {
        guard let client else { return PatchgramProfileDetails() }
        var details = PatchgramProfileDetails()
        switch chatType {
        case .chatTypePrivate(let value):
            let userId = value.userId
            details.isUser = true
            if let user = try? await client.getUser(userId: userId) {
                let active = user.usernames?.activeUsernames ?? []
                details.username = active.first
                details.otherUsernames = Array(active.dropFirst())
                if case .userTypeBot = user.type {
                    details.isBot = true
                    details.statusText = "bot"
                } else if userId == self.me?.id {
                    // Saved Messages — a chat with yourself. "online" there is technically true
                    // and completely useless, so the card shows no status at all, like the phone.
                    details.statusText = nil
                    let phone = user.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                    details.phone = phone.isEmpty ? nil : "+" + phone
                } else {
                    let phone = user.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                    details.phone = phone.isEmpty ? nil : "+" + phone
                    details.statusText = patchgramStatusText(user.status)
                }
                if let remoteId = user.profilePhoto?.small.remote.id.nilIfEmpty,
                   let dcId = patchgramDataCenterId(fromRemoteId: remoteId) {
                    details.datacenter = patchgramDataCenterLabel(dcId)
                }
            }
            if let full = try? await client.getUserFullInfo(userId: userId) {
                let bio = full.bio?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                details.about = bio.isEmpty ? nil : bio
                if let birthdate = full.birthdate, birthdate.day > 0, birthdate.month > 0 {
                    details.birthday = patchgramBirthdayText(birthdate)
                }
                if let address = full.businessInfo?.location?.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                    details.businessAddress = address
                }
            }
        case .chatTypeSupergroup(let value):
            if let supergroup = try? await client.getSupergroup(supergroupId: value.supergroupId) {
                let active = supergroup.usernames?.activeUsernames ?? []
                details.username = active.first
                details.otherUsernames = Array(active.dropFirst())
                details.memberCount = supergroup.memberCount
                if let date = supergroup.date, date > 0 {
                    details.joinedDate = Foundation.Date(timeIntervalSince1970: TimeInterval(date))
                        .formatted(.dateTime.day(.twoDigits).month(.wide).year().hour().minute().second())
                }
            }
            if let full = try? await client.getSupergroupFullInfo(supergroupId: value.supergroupId) {
                let about = full.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !about.isEmpty {
                    details.about = about
                }
                if let count = full.memberCount, count > 0 {
                    details.memberCount = count
                }
            }
        default:
            break
        }
        return details
    }
}

// MARK: - Patchgram profile formatting

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// The online-status line under a user's name, worded like the phone's.
@MainActor
func patchgramStatusText(_ status: UserStatus) -> String? {
    switch status {
    case .userStatusOnline:
        return "online"
    case .userStatusOffline(let value):
        guard value.wasOnline > 0 else { return nil }
        let date = Foundation.Date(timeIntervalSince1970: TimeInterval(value.wasOnline))
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return "last seen today at \(time)"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "last seen yesterday at \(time)"
        }
        return "last seen \(date.formatted(date: .abbreviated, time: .omitted))"
    case .userStatusRecently:
        return "last seen recently"
    case .userStatusLastWeek:
        return "last seen within a week"
    case .userStatusLastMonth:
        return "last seen within a month"
    default:
        return nil
    }
}

func patchgramBirthdayText(_ birthdate: Birthdate) -> String {
    var components = DateComponents()
    components.day = birthdate.day
    components.month = birthdate.month
    if birthdate.year > 0 {
        components.year = birthdate.year
    }
    guard let date = Calendar.current.date(from: components) else {
        return "\(birthdate.day).\(birthdate.month)" + (birthdate.year > 0 ? ".\(birthdate.year)" : "")
    }
    if birthdate.year > 0 {
        return date.formatted(.dateTime.day().month(.wide).year())
    }
    return date.formatted(.dateTime.day().month(.wide))
}

/// The datacenter id hidden inside a TDLib remote file id. TDLib's remote ids are Bot-API
/// file_id strings: base64url without padding, zero-run RLE (0x00 followed by the run length),
/// then little-endian int32 fields — type first, datacenter second. Returns nil whenever the
/// string does not decode to that shape, so a future format change costs the row, not a crash.
/// The iOS client reads the same value from its own CloudPeerPhotoSizeMediaResource.
func patchgramDataCenterId(fromRemoteId remoteId: String) -> Int? {
    var base64 = remoteId.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 {
        base64.append("=")
    }
    guard let packed = Data(base64Encoded: base64) else { return nil }
    var bytes: [UInt8] = []
    var index = packed.startIndex
    while index < packed.endIndex {
        let byte = packed[index]
        if byte == 0 {
            let nextIndex = packed.index(after: index)
            guard nextIndex < packed.endIndex else { break }
            bytes.append(contentsOf: [UInt8](repeating: 0, count: Int(packed[nextIndex])))
            index = packed.index(after: nextIndex)
        } else {
            bytes.append(byte)
            index = packed.index(after: index)
        }
    }
    guard bytes.count >= 8 else { return nil }
    let dcId = Int(bytes[4]) | (Int(bytes[5]) << 8) | (Int(bytes[6]) << 16) | (Int(bytes[7]) << 24)
    guard (1...5).contains(dcId) else { return nil }
    return dcId
}

/// Same mapping as the iOS profile's `patchgramDataCenterCity` — keep the two in sync.
func patchgramDataCenterLabel(_ dcId: Int) -> String {
    switch dcId {
    case 1, 3:
        return "\(dcId) Miami, FL, USA"
    case 2, 4:
        return "\(dcId) Amsterdam, NL"
    case 5:
        return "\(dcId) Singapore, SG"
    default:
        return "\(dcId)"
    }
}


// MARK: - Patchgram account avatar

extension TDClient {
    /// The signed-in user's small profile photo as JPEG bytes, downloaded through TDLib.
    /// nil without a photo or on any failure — the caller keeps the minithumbnail it already
    /// has, so this only ever upgrades the picture.
    func fetchOwnAvatarSmall() async -> Data? {
        guard let client, let photo = self.me?.profilePhoto else { return nil }
        let file = (try? await client.downloadFile(fileId: photo.small.id, limit: 0, offset: 0, priority: 1, synchronous: true)) ?? photo.small
        guard file.local.isDownloadingCompleted, !file.local.path.isEmpty else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: file.local.path))
    }
}


// MARK: - Patchgram device model

/// The specific watch, for the session list on other devices — "Apple Watch Ultra 2", not the
/// bare "Apple Watch" this used to send. Resolved from the hardware identifier; a model this
/// table does not know yet still shows itself precisely, as "Apple Watch (Watch7,19)", which
/// beats silently mislabelling next year's hardware.
func patchgramWatchModelName() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    var identifier = withUnsafeBytes(of: &systemInfo.machine) { buffer -> String in
        let data = Data(buffer.prefix(while: { $0 != 0 }))
        return String(data: data, encoding: .utf8) ?? ""
    }
#if targetEnvironment(simulator)
    identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? identifier
#endif
    let names: [String: String] = [
        "Watch1,1": "Apple Watch (38 mm)", "Watch1,2": "Apple Watch (42 mm)",
        "Watch2,6": "Apple Watch Series 1 (38 mm)", "Watch2,7": "Apple Watch Series 1 (42 mm)",
        "Watch2,3": "Apple Watch Series 2 (38 mm)", "Watch2,4": "Apple Watch Series 2 (42 mm)",
        "Watch3,1": "Apple Watch Series 3 (Cellular, 38 mm)", "Watch3,2": "Apple Watch Series 3 (Cellular, 42 mm)",
        "Watch3,3": "Apple Watch Series 3 (GPS, 38 mm)", "Watch3,4": "Apple Watch Series 3 (GPS, 42 mm)",
        "Watch4,1": "Apple Watch Series 4 (GPS, 40 mm)", "Watch4,2": "Apple Watch Series 4 (GPS, 44 mm)",
        "Watch4,3": "Apple Watch Series 4 (Cellular, 40 mm)", "Watch4,4": "Apple Watch Series 4 (Cellular, 44 mm)",
        "Watch5,1": "Apple Watch Series 5 (GPS, 40 mm)", "Watch5,2": "Apple Watch Series 5 (GPS, 44 mm)",
        "Watch5,3": "Apple Watch Series 5 (Cellular, 40 mm)", "Watch5,4": "Apple Watch Series 5 (Cellular, 44 mm)",
        "Watch5,9": "Apple Watch SE (GPS, 40 mm)", "Watch5,10": "Apple Watch SE (GPS, 44 mm)",
        "Watch5,11": "Apple Watch SE (Cellular, 40 mm)", "Watch5,12": "Apple Watch SE (Cellular, 44 mm)",
        "Watch6,1": "Apple Watch Series 6 (GPS, 40 mm)", "Watch6,2": "Apple Watch Series 6 (GPS, 44 mm)",
        "Watch6,3": "Apple Watch Series 6 (Cellular, 40 mm)", "Watch6,4": "Apple Watch Series 6 (Cellular, 44 mm)",
        "Watch6,6": "Apple Watch Series 7 (GPS, 41 mm)", "Watch6,7": "Apple Watch Series 7 (GPS, 45 mm)",
        "Watch6,8": "Apple Watch Series 7 (Cellular, 41 mm)", "Watch6,9": "Apple Watch Series 7 (Cellular, 45 mm)",
        "Watch6,10": "Apple Watch SE 2 (GPS, 40 mm)", "Watch6,11": "Apple Watch SE 2 (GPS, 44 mm)",
        "Watch6,12": "Apple Watch SE 2 (Cellular, 40 mm)", "Watch6,13": "Apple Watch SE 2 (Cellular, 44 mm)",
        "Watch6,14": "Apple Watch Series 8 (GPS, 41 mm)", "Watch6,15": "Apple Watch Series 8 (GPS, 45 mm)",
        "Watch6,16": "Apple Watch Series 8 (Cellular, 41 mm)", "Watch6,17": "Apple Watch Series 8 (Cellular, 45 mm)",
        "Watch6,18": "Apple Watch Ultra (49 mm)",
        "Watch7,1": "Apple Watch Series 9 (GPS, 41 mm)", "Watch7,2": "Apple Watch Series 9 (GPS, 45 mm)",
        "Watch7,3": "Apple Watch Series 9 (Cellular, 41 mm)", "Watch7,4": "Apple Watch Series 9 (Cellular, 45 mm)",
        "Watch7,5": "Apple Watch Ultra 2 (49 mm)",
        "Watch7,8": "Apple Watch Series 10 (GPS, 42 mm)", "Watch7,9": "Apple Watch Series 10 (GPS, 46 mm)",
        "Watch7,10": "Apple Watch Series 10 (Cellular, 42 mm)", "Watch7,11": "Apple Watch Series 10 (Cellular, 46 mm)",
        "Watch7,12": "Apple Watch Ultra 3 (49 mm)",
        "Watch7,13": "Apple Watch SE 3 (GPS, 40 mm)", "Watch7,14": "Apple Watch SE 3 (GPS, 44 mm)",
        "Watch7,15": "Apple Watch SE 3 (Cellular, 40 mm)", "Watch7,16": "Apple Watch SE 3 (Cellular, 44 mm)",
        "Watch7,17": "Apple Watch Series 11 (GPS, 42 mm)", "Watch7,18": "Apple Watch Series 11 (GPS, 46 mm)",
        "Watch7,19": "Apple Watch Series 11 (Cellular, 42 mm)", "Watch7,20": "Apple Watch Series 11 (Cellular, 46 mm)",
    ]
    if let name = names[identifier] {
        return name
    }
    return identifier.isEmpty ? "Apple Watch" : "Apple Watch (" + identifier + ")"
}
