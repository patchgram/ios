import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences
import TelegramPresentationData
import AccountContext
import ComponentFlow
import WalletContext
import WalletCardComponent
import PatchgramDesignCore
import ContextUI
import AvatarNode
import ButtonComponent
import ListSectionComponent
import ListActionItemComponent
import MultilineTextComponent
import BundleIconComponent

/// A local, per-account wallet preview. Selecting a gift never updates the Telegram profile.
public final class CustomizeMoneyScreen: ViewController, UIScrollViewDelegate {
    private let rootContext: AccountContext
    private var context: AccountContext
    private var presentationData: PresentationData
    private let scrollView = UIScrollView()
    private let accountButton = UIButton(type: .system)
    private var accountButtonNode: CustomizeMoneyAccountButtonNode?
    private var accountAvatarDisposable: Disposable?
    private let card = ComponentView<Empty>()
    private let giftsView = ComponentView<Empty>()
    private let giftColorsSection = ComponentView<Empty>()
    private let addFunds = ComponentView<Empty>()
    private let send = ComponentView<Empty>()
    private let footer = UILabel()
    private var layout: (ContainerViewLayout, CGFloat)?
    private var appearance = PatchgramMoneyAppearance()
    private var gifts: [StarGift.UniqueGift] = []
    private var inventory: ProfileGiftsContext?
    private var inventoryDisposable: Disposable?
    private var settingsDisposable: Disposable?
    private var walletDisposable: Disposable?
    private var presentationDataDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var accountsDisposable: Disposable?
    private let mutationDisposable = DisposableSet()
    private var walletState: WalletContext.State?
    private var accountName = ""
    private var accounts: [AccountContext] = []
    private var didLoadInventory = false
    private var appearanceLoaded = false
    private var isRendering = false
    private var pendingRender = false
    private var forceGiftsUpdate = false
    private var statusGiftId: Int64?
    private var requestedStatusGiftId: Int64?
    private var statusExpirationTimer: SwiftSignalKit.Timer?
    private var hasRenderedAppearance = false
    private var renderedGift: StarGift.UniqueGift?
    private var renderedEnabled = false
    private var renderedSync = false
    private var renderedPrecision: PatchgramMoneyBalancePrecision?

    public init(context: AccountContext) {
        self.rootContext = context
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData, style: PatchgramDesign.isLegacyDesignEnabled ? .legacy : .glass))
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self._hasGlassStyle = !PatchgramDesign.isLegacyDesignEnabled
        self.title = self.text("Customize Money", "Настроить Деньги")
        self.accountButton.setImage(generateTintedImage(image: UIImage(bundleImageName: "PatchgramMenuManageAccounts"), color: self.presentationData.theme.rootController.navigationBar.accentTextColor), for: .normal)
        self.accountButton.frame = CGRect(x: 0.0, y: 0.0, width: 44.0, height: 44.0)
        self.accountButton.accessibilityLabel = self.text("Accounts", "Аккаунты")
        self.accountButton.addTarget(self, action: #selector(self.chooseAccount), for: .touchUpInside)
        let accountButtonNode = CustomizeMoneyAccountButtonNode(button: self.accountButton)
        self.accountButtonNode = accountButtonNode
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(customDisplayNode: accountButtonNode)
        self.accountsDisposable = (combineLatest(context.sharedContext.activeAccountContexts, patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)) |> deliverOnMainQueue).start(next: { [weak self] active, data in
            guard let self else { return }
            let settings = data
            let hidden = Set(settings.hiddenAccountIds)
            self.accounts = active.accounts.map { $0.1 }.filter { !hidden.contains($0.account.id.int64) || $0.account.id == self.rootContext.account.id }
            if !self.accounts.contains(where: { $0.account.id == self.rootContext.account.id }) { self.accounts.insert(self.rootContext, at: 0) }
        })
        self.presentationDataDisposable = (context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.presentationData = data
            self.statusBar.statusBarStyle = data.theme.rootController.statusBarStyle.style
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data, style: PatchgramDesign.isLegacyDesignEnabled ? .legacy : .glass), transition: .immediate)
            self.title = patchgramLocalized("Customize Money")
            self.accountButton.accessibilityLabel = patchgramLocalized("Accounts")
            if self.isNodeLoaded { self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor }
            self.render()
        })
        self.subscribe(context: context)
    }

    required public init(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        self.inventoryDisposable?.dispose()
        self.settingsDisposable?.dispose()
        self.walletDisposable?.dispose()
        self.presentationDataDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.statusExpirationTimer?.invalidate()
        self.accountsDisposable?.dispose()
        self.accountAvatarDisposable?.dispose()
        self.mutationDisposable.dispose()
    }

    private func text(_ english: String, _ russian: String) -> String {
        return patchgramLocalized(english)
    }

    override public func loadDisplayNode() {
        self.displayNode = ViewControllerTracingNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        self.displayNode.view.addSubview(self.scrollView)
        self.scrollView.delegate = self
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.footer.font = Font.regular(13.0)
        self.footer.numberOfLines = 0
        self.scrollView.addSubview(self.footer)
        self.displayNodeDidLoad()
    }

    private func subscribe(context: AccountContext) {
        self.context = context
        self.appearance = PatchgramMoneyAppearance()
        self.appearanceLoaded = false
        self.statusGiftId = nil
        self.requestedStatusGiftId = nil
        self.inventoryDisposable?.dispose()
        self.settingsDisposable?.dispose()
        self.walletDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.statusExpirationTimer?.invalidate()
        self.gifts = []
        self.didLoadInventory = false
        self.walletState = context.walletContext?.stateValue
        self.accountName = ""
        self.accountAvatarDisposable?.dispose()
        self.accountButton.setImage(nil, for: .normal)
        self.accountAvatarDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> mapToSignal { peer -> Signal<UIImage?, NoError> in
            guard let peer else { return .single(nil) }
            return peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 30.0, height: 30.0))
        }
        |> deliverOnMainQueue).start(next: { [weak self] image in
            guard let self, self.context === context else { return }
            self.accountButton.setImage(image?.withRenderingMode(.alwaysOriginal), for: .normal)
        })
        let inventory = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, collectionId: nil, filter: .All, limit: 100)
        self.inventory = inventory
        self.inventoryDisposable = (inventory.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.context === context else { return }
            self.gifts = state.gifts.compactMap { if case let .unique(gift) = $0.gift { return gift }; return nil }
            self.didLoadInventory = state.inventoryLoadSucceeded
            self.refreshStatusGiftIfNeeded()
            if self.didLoadInventory, let gift = self.appearance.gift, !self.gifts.contains(where: { $0.id == gift.id }) {
                self.resetMissingGift(id: gift.id)
            }
            self.render()
        })
        inventory.loadAll()
        self.settingsDisposable = (patchgramSettingsSignal(accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self, self.context === context else { return }
            let settings = data
            let appearance = settings.moneyAppearanceByAccount[String(context.account.id.int64)] ?? PatchgramMoneyAppearance()
            self.appearanceLoaded = true
            let previousId = self.appearance.gift?.id
            self.appearance = appearance
            if self.didLoadInventory, let gift = appearance.gift, previousId != gift.id, !self.gifts.contains(where: { $0.id == gift.id }) {
                self.didLoadInventory = false
                self.inventory?.reload()
            }
            self.refreshStatusGiftIfNeeded()
            self.render()
        })
        if let walletContext = context.walletContext {
            self.walletDisposable = (walletContext.state |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self, self.context === context else { return }
                self.walletState = state
                self.render()
            })
        }
        self.peerDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            guard self.context === context else { return }
            let statusGiftId = WalletGiftStatus.giftId(status: peer?.emojiStatus)
            if self.statusGiftId != statusGiftId { self.requestedStatusGiftId = nil }
            self.statusGiftId = statusGiftId
            self.statusExpirationTimer?.invalidate()
            if self.statusGiftId != nil, let expiration = peer?.emojiStatus?.expirationDate {
                let timer = SwiftSignalKit.Timer(timeout: max(0.1, Double(expiration) - Date().timeIntervalSince1970 + 0.1), repeat: false, completion: { [weak self] in
                    guard let self, self.context === context else { return }
                    self.statusGiftId = nil
                    self.render()
                }, queue: .mainQueue())
                self.statusExpirationTimer = timer
                timer.start()
            }
            self.refreshStatusGiftIfNeeded()
            self.accountName = peer?.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder) ?? ""
            self.render()
        })
    }

    private func refreshStatusGiftIfNeeded() {
        guard self.appearance.enabled, self.appearance.syncWithGiftStatus,
              let id = self.statusGiftId, self.didLoadInventory,
              !self.gifts.contains(where: { $0.id == id }), self.requestedStatusGiftId != id else { return }
        // The status may refer to a gift acquired after this screen loaded. Retry once per status.
        self.requestedStatusGiftId = id
        self.didLoadInventory = false
        self.inventory?.reload()
    }

    private func resetMissingGift(id: Int64) {
        self.appearance = self.appearance.clearingGift()
        let key = String(self.context.account.id.int64)
        self.mutationDisposable.add(updatePatchgramSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
            var settings = settings
            if var value = settings.moneyAppearanceByAccount[key], value.gift?.id == id {
                value = value.clearingGift()
                settings.moneyAppearanceByAccount[key] = value
            }
            return settings
        }).start())
    }

    private func save(_ appearance: PatchgramMoneyAppearance) {
        if appearance.syncWithGiftStatus && (!self.appearance.syncWithGiftStatus || !self.appearance.enabled) { self.requestedStatusGiftId = nil }
        self.appearance = appearance
        self.refreshStatusGiftIfNeeded()
        let key = String(self.context.account.id.int64)
        self.mutationDisposable.add(updatePatchgramSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.moneyAppearanceByAccount[key] = appearance
            return settings
        }).start())
        self.render()
    }

    private func toggleChanged(_ enabled: Bool) {
        guard self.appearanceLoaded else { return }
        var value = self.appearance
        value.enabled = enabled
        self.save(value)
    }

    @objc private func chooseAccount() {
        let contexts = self.accounts
        self.mutationDisposable.add((combineLatest(contexts.map { $0.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0.account.peerId)) }) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            var items: [ContextMenuItem] = []
            for (index, context) in contexts.enumerated() {
                guard let peer = peers[index] else { continue }
                let title = (context.account.testingEnvironment ? "[T] " : "") + peer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder)
                let avatar = peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 30.0, height: 30.0))
                items.append(.action(ContextMenuActionItem(text: title, icon: { _ in nil }, additionalLeftIcon: { theme in
                    self.context === context ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : nil
                }, iconSource: ContextMenuActionItemIconSource(size: CGSize(width: 30.0, height: 30.0), signal: avatar), iconPosition: .left, action: { [weak self] _, done in
                    done(.default)
                    self?.subscribe(context: context)
                })))
            }
            let menu = makeContextController(presentationData: self.presentationData, source: .reference(CustomizeMoneyAccountMenuSource(sourceView: self.accountButton)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            self.presentInGlobalOverlay(menu, with: nil)
        }))
    }

    private func precisionTitle(_ value: PatchgramMoneyBalancePrecision) -> String {
        switch value {
        case .disabled: return patchgramLocalized("Disabled")
        case .tenths: return patchgramLocalized("To Tenths")
        case .hundredths: return patchgramLocalized("To Hundredths")
        }
    }

    private func chooseBalancePrecision(sourceView: UIView) {
        guard self.appearanceLoaded else { return }
        let values = PatchgramMoneyBalancePrecision.allCases
        let select: (PatchgramMoneyBalancePrecision) -> Void = { [weak self] precision in
            guard let self else { return }
            var value = self.appearance
            value.balancePrecision = precision
            self.save(value)
        }
        if PatchgramDesign.isLegacyDesignEnabled {
            let sheet = ActionSheetController(presentationData: self.presentationData)
            let items: [ActionSheetItem] = values.map { precision in
                ActionSheetButtonItem(title: self.precisionTitle(precision), color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    select(precision)
                })
            }
            sheet.setItemGroups([
                ActionSheetItemGroup(items: items),
                ActionSheetItemGroup(items: [ActionSheetButtonItem(title: self.presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })])
            ])
            self.present(sheet, in: .window(.root))
        } else {
            let items: [ContextMenuItem] = values.map { precision in
                .action(ContextMenuActionItem(text: self.precisionTitle(precision), icon: { theme in
                    precision == self.appearance.balancePrecision ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
                }, action: { _, complete in
                    complete(.default)
                    select(precision)
                }))
            }
            let controller = makeContextController(presentationData: self.presentationData, source: .reference(CustomizeMoneyAccountMenuSource(sourceView: (sourceView as? ListActionItemComponent.View)?.accessoryView ?? sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            self.presentInGlobalOverlay(controller)
        }
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.layout = (layout, self.navigationLayout(layout: layout).navigationFrame.maxY)
        self.render()
    }

    private func render() {
        if self.isRendering { self.pendingRender = true; return }
        self.isRendering = true
        defer {
            self.isRendering = false
            if self.pendingRender {
                self.pendingRender = false
                DispatchQueue.main.async { [weak self] in self?.render() }
            }
        }
        guard self.isNodeLoaded, let (layout, navigationHeight) = self.layout else { return }
        let theme = self.presentationData.theme
        let width = layout.size.width - layout.safeInsets.left - layout.safeInsets.right - 32.0
        self.scrollView.frame = CGRect(x: layout.safeInsets.left, y: navigationHeight, width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, height: layout.size.height - navigationHeight)
        let gift = self.appearance.resolvedGift(statusGiftId: self.statusGiftId, ownedGifts: self.gifts)
        let animateAppearance = self.hasRenderedAppearance && (gift != self.renderedGift || self.appearance.enabled != self.renderedEnabled || self.appearance.syncWithGiftStatus != self.renderedSync)
        let precisionChanged = self.hasRenderedAppearance && self.renderedPrecision != self.appearance.balancePrecision
        let transition: ComponentTransition = animateAppearance ? .easeInOut(duration: 0.3) : .immediate
        // Precision animates only the card, not the selector or the surrounding settings.
        let cardTransition: ComponentTransition = precisionChanged ? .easeInOut(duration: 0.3) : transition
        self.hasRenderedAppearance = true
        self.renderedGift = gift
        self.renderedEnabled = self.appearance.enabled
        self.renderedSync = self.appearance.syncWithGiftStatus
        self.renderedPrecision = self.appearance.balancePrecision
        let cardSize = self.card.update(transition: cardTransition, component: AnyComponent(WalletCardComponent(
            theme: theme, context: self.context, gift: gift, balance: self.walletState?.balance.currentValue,
            balanceDecimalPlaces: self.appearance.balancePrecision.decimalPlaces,
            fiatCurrency: self.walletState?.fiat.selectedCurrency ?? .usd, fiatRate: self.walletState?.fiat.selectedRate,
            dateTimeFormat: self.presentationData.dateTimeFormat, name: self.accountName,
            address: self.walletState?.walletAddress ?? "", isVisible: true, qrPressed: {}
        )), environment: {}, containerSize: CGSize(width: width, height: layout.size.height))
        if let view = self.card.view {
            if view.superview == nil { self.scrollView.addSubview(view) }
            view.frame = CGRect(origin: CGPoint(x: 16.0, y: 16.0), size: cardSize)
            view.isUserInteractionEnabled = false
        }
        let colors = gift.flatMap(WalletGiftColors.init)
        let buttonWidth = (width - 10.0) * 0.5
        var y = 16.0 + cardSize.height + 12.0
        for (index, button) in [self.addFunds, self.send].enumerated() {
            let title = index == 0 ? self.presentationData.strings.Wallet_AddFunds : self.presentationData.strings.Wallet_Send
            let buttonColor = colors?.outer ?? theme.list.itemCheckColors.fillColor
            let textColor = colors?.text ?? theme.list.itemCheckColors.foregroundColor
            let size = button.update(transition: transition, component: AnyComponent(ButtonComponent(
                background: ButtonComponent.Background(style: PatchgramDesign.isLegacyDesignEnabled ? .legacy : .glass, color: buttonColor, foreground: textColor, pressedColor: buttonColor.withMultipliedAlpha(0.9)),
                content: AnyComponentWithIdentity(id: "title", component: AnyComponent(Text(text: title, font: Font.semibold(17.0), color: textColor))),
                action: {}
            )), environment: {}, containerSize: CGSize(width: buttonWidth, height: 52.0))
            if let view = button.view {
                if view.superview == nil { self.scrollView.addSubview(view) }
                view.frame = CGRect(origin: CGPoint(x: 16.0 + CGFloat(index) * (buttonWidth + 10.0), y: y), size: size)
                view.isUserInteractionEnabled = false
            }
        }
        y += 76.0
        var appearanceItems: [AnyComponentWithIdentity<Empty>] = []
        func toggleItem(id: String, title: String, isOn: Bool, action: @escaping (Bool) -> Void) -> AnyComponentWithIdentity<Empty> {
            return AnyComponentWithIdentity(id: id, component: AnyComponent(ListActionItemComponent(
                theme: theme, style: .glass,
                title: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: patchgramLocalized(title),
                        font: Font.regular(self.presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemPrimaryTextColor)),
                    maximumNumberOfLines: 1
                )),
                accessory: .toggle(ListActionItemComponent.Toggle(style: .regular,
                    isOn: isOn, isEnabled: self.appearanceLoaded, action: action)), action: nil
            )))
        }
        appearanceItems.append(AnyComponentWithIdentity(id: "balancePrecision", component: AnyComponent(ListActionItemComponent(
            theme: theme, style: .glass,
            title: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: patchgramLocalized("Balance Precision"), font: Font.regular(self.presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemPrimaryTextColor)), maximumNumberOfLines: 1)),
            accessory: .custom(ListActionItemComponent.CustomAccessory(component: AnyComponentWithIdentity(id: "precisionLabel", component: AnyComponent(HStack([
                AnyComponentWithIdentity(id: "value", component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: self.precisionTitle(self.appearance.balancePrecision), font: Font.regular(self.presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemSecondaryTextColor)), maximumNumberOfLines: 1))),
                AnyComponentWithIdentity(id: "arrow", component: AnyComponent(BundleIconComponent(name: "Item List/DisclosureArrow", tintColor: theme.list.itemSecondaryTextColor)))
            ], spacing: 7.0))), insets: UIEdgeInsets(top: 0.0, left: 8.0, bottom: 0.0, right: 16.0))),
            action: { [weak self] view in self?.chooseBalancePrecision(sourceView: view) }
        ))))
        appearanceItems.append(toggleItem(id: "allBalance", title: "All beside Balance", isOn: self.appearance.showAllBalanceButton,
            action: { [weak self] enabled in
                guard let self, self.appearanceLoaded else { return }
                var value = self.appearance
                value.showAllBalanceButton = enabled
                self.save(value)
            }))
        appearanceItems.append(toggleItem(id: "giftColors", title: "Use a Gift Colors", isOn: self.appearance.enabled,
            action: { [weak self] enabled in self?.toggleChanged(enabled) }))
        if self.appearance.enabled {
            appearanceItems.append(toggleItem(id: "syncGiftStatus", title: "Sync with Gift Status", isOn: self.appearance.syncWithGiftStatus,
                action: { [weak self] enabled in
                    guard let self, self.appearanceLoaded else { return }
                    var value = self.appearance
                    value.syncWithGiftStatus = enabled
                    self.save(value)
                }))
        }
        let giftColorsSectionSize = self.giftColorsSection.update(
            transition: precisionChanged ? .immediate : transition, component: AnyComponent(ListSectionComponent(
                theme: theme, style: .glass, header: nil, footer: nil, items: appearanceItems
            )), environment: {}, containerSize: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        if let view = self.giftColorsSection.view {
            if view.superview == nil { self.scrollView.addSubview(view) }
            transition.setFrame(view: view, frame: CGRect(x: 16.0, y: y, width: giftColorsSectionSize.width, height: giftColorsSectionSize.height))
        }
        y += giftColorsSectionSize.height + 10.0
        if self.appearance.enabled && !self.appearance.syncWithGiftStatus {
            let forceGiftsUpdate = self.forceGiftsUpdate
            self.forceGiftsUpdate = false
            // A list that is not on screen yet (the first time Use a Gift Colors is switched on the view does not even
            // exist, so its frame is zero) is laid out in place at once and only fades in. Laid out with the
            // switch's animation it slid down from the top of the scroll view, over the settings, with its empty
            // state still growing.
            let isAppearing = self.giftsView.view?.superview == nil
            let giftsTransition: ComponentTransition = isAppearing ? .immediate : transition
            let size = self.giftsView.update(transition: giftsTransition, component: AnyComponent(CustomizeMoneyGiftListItemComponent(
                context: self.context, theme: theme, strings: self.presentationData.strings, subject: .profile,
                gifts: self.gifts, starGifts: [], selectedId: self.appearance.gift?.id,
                selectionUpdated: { [weak self] gift in
                    guard let self else { return }
                    self.save(self.appearance.selecting(gift))
                },
                onTabChange: {}, tag: nil, updated: { [weak self] _ in
                    self?.forceGiftsUpdate = true
                    self?.render()
                }
            )), environment: {}, forceUpdate: forceGiftsUpdate, containerSize: CGSize(width: width, height: .greatestFiniteMagnitude))
            if let view = self.giftsView.view {
                if view.superview == nil {
                    self.scrollView.addSubview(view)
                    if animateAppearance { view.alpha = 0.0 }
                }
                transition.setAlpha(view: view, alpha: 1.0)
                giftsTransition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: 16.0, y: y), size: size))
            }
            y += size.height
            self.scrollViewDidScroll(self.scrollView)
        } else if let view = self.giftsView.view {
            transition.setAlpha(view: view, alpha: 0.0, completion: { [weak self, weak view] _ in
                guard let self, !self.appearance.enabled || self.appearance.syncWithGiftStatus else { return }
                view?.removeFromSuperview()
            })
        }
        self.footer.text = self.didLoadInventory ? self.text("Only your owned collectible gifts are shown. This appearance is saved for this account on this device.", "Здесь только ваши коллекционные подарки. Оформление сохраняется для этого аккаунта на устройстве.") : self.text("Loading your gifts…", "Загрузка ваших подарков…")
        self.footer.textColor = theme.list.itemSecondaryTextColor
        let footerSize = self.footer.sizeThatFits(CGSize(width: width - 32.0, height: .greatestFiniteMagnitude))
        transition.setFrame(view: self.footer, frame: CGRect(origin: CGPoint(x: 32.0, y: y + 12.0), size: footerSize))
        self.scrollView.contentSize = CGSize(width: self.scrollView.bounds.width, height: y + footerSize.height + 40.0 + layout.intrinsicInsets.bottom)
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let view = self.giftsView.view as? CustomizeMoneyGiftListItemComponent.View, view.superview != nil {
            let visible = view.bounds.intersection(view.convert(scrollView.bounds, from: scrollView))
            if view.visibleBounds != visible { view.updateVisibleBounds(visible) }
        }
    }
}

private final class CustomizeMoneyAccountMenuSource: ContextReferenceContentSource {
    private weak var sourceView: UIView?
    init(sourceView: UIView) { self.sourceView = sourceView }
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        guard let view = self.sourceView, let window = view.window else { return nil }
        return ContextControllerReferenceViewInfo(referenceView: view, contentAreaInScreenSpace: window.bounds.inset(by: window.safeAreaInsets), actionsPosition: .bottom)
    }
}

/// NavigationBarImpl renders custom display nodes, rather than UIKit custom views.
private final class CustomizeMoneyAccountButtonNode: ASDisplayNode {
    init(button: UIButton) {
        super.init()
        self.setViewBlock({ button })
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: 44.0, height: 44.0)
    }
}
