import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AlertComponent

// 12.0's action sheet, for the places 12.9 replaced one with an alert.
//
// None of the drawing is ported here: `ActionSheetController` and everything under it in `Display` is
// byte-identical to the 12.0 tree, so all this does is assemble the two groups 12.0 assembles — the
// body, and Cancel on its own underneath it.
//
// It takes the same `TextAlertAction` a call site already writes its alert buttons in, so a site
// declares its actions once and hands them to whichever branch the design flag picks.
public func patchgramLegacyActionSheetController(
    sharedContext: SharedAccountContext,
    forceTheme: PresentationTheme? = nil,
    headerItem: ActionSheetItem? = nil,
    text: String? = nil,
    actions: [TextAlertAction],
    cancelAction: TextAlertAction? = nil
) -> ViewController {
    var presentationData = sharedContext.currentPresentationData.with { $0 }
    if let forceTheme {
        presentationData = presentationData.withUpdated(theme: forceTheme)
    }

    let controller = ActionSheetController(presentationData: presentationData)

    var items: [ActionSheetItem] = []
    if let headerItem {
        items.append(headerItem)
    }
    if let text, !text.isEmpty {
        items.append(ActionSheetTextItem(title: text))
    }
    for action in actions {
        let color: ActionSheetButtonColor
        switch action.type {
        case .destructiveAction, .defaultDestructiveAction:
            color = .destructive
        case .genericAction, .defaultAction:
            color = .accent
        }
        // 12.0 writes `dismissAnimated()` by hand at the top of every button's action. Doing it here
        // is what keeps a call site from being the one that forgets.
        items.append(ActionSheetButtonItem(title: action.title, color: color, action: { [weak controller] in
            controller?.dismissAnimated()
            action.action()
        }))
    }

    // Cancel is a group of its own, and it is accent and bold — not the grey it looks like it should
    // be. Straight from 12.0's own cancel groups.
    let cancelTitle = cancelAction?.title ?? presentationData.strings.Common_Cancel
    controller.setItemGroups([
        ActionSheetItemGroup(items: items),
        ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: cancelTitle, color: .accent, font: .bold, action: { [weak controller] in
                controller?.dismissAnimated()
                cancelAction?.action()
            })
        ])
    ])

    // A deliberate departure from 12.0. Several callers hang `completion(false)` on cancel and wait on
    // it — the chat list's swipe stays open until it arrives — and 12.0 hangs that on the Cancel
    // button alone, so dismissing the sheet by tapping outside it drops the call. `dismissed` carries
    // `cancelled`, true only for the tap-outside and swipe-down paths
    // (`ActionSheetControllerNode.swift:200`, `:222`) and false for `dismissAnimated()`, so a button
    // that has already run its own action cannot run the cancel one as well.
    controller.dismissed = { cancelled in
        if cancelled {
            cancelAction?.action()
        }
    }

    return controller
}

// The same sheet for a call site whose buttons are written as `AlertScreen.Action`.
public func patchgramLegacyActionSheetController(
    sharedContext: SharedAccountContext,
    forceTheme: PresentationTheme? = nil,
    headerItem: ActionSheetItem? = nil,
    text: String? = nil,
    actions: [AlertScreen.Action],
    cancelAction: TextAlertAction? = nil
) -> ViewController {
    return patchgramLegacyActionSheetController(
        sharedContext: sharedContext,
        forceTheme: forceTheme,
        headerItem: headerItem,
        text: text,
        actions: actions.map { action -> TextAlertAction in
            let type: TextAlertActionType
            switch action.type {
            case .generic:
                type = .genericAction
            case .default:
                type = .defaultAction
            case .destructive:
                type = .destructiveAction
            case .defaultDestructive:
                type = .defaultDestructiveAction
            }
            return TextAlertAction(type: type, title: action.title, action: action.action)
        },
        cancelAction: cancelAction
    )
}
