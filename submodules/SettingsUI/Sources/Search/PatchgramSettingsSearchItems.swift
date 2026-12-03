import Foundation
import Display
import TelegramCore
import AccountContext
import PatchgramDesignCore

/// Patchgram's own settings in the Settings search, one result per function.
///
/// Each result opens its function's `pg://` link, which pushes the page and highlights the row, so
/// search needs no knowledge of the Patchgram screens (which live in a module that depends on this
/// one). The list is generated from the published link catalog
/// (`PatchgramSettingsSearchCatalog.swift`). A function that needs Premium is listed only while
/// Premium is active, as its link opens nothing otherwise.
func patchgramSettingsSearchableItems(context: AccountContext) -> [SettingsSearchableItem] {
    let root = patchgramLocalized("Patchgram")
    return patchgramSettingsSearchEntries.compactMap { entry -> SettingsSearchableItem? in
        let url = "pg://" + entry.path
        guard let link = PatchgramSettingsDeepLink.parse(url) else {
            return nil
        }
        let title = patchgramSettingsSearchLabel(entry.title)
        // Found in either language whatever the menu language is.
        var alternate: [String] = []
        for languageCode in ["en", "ru"] {
            let value = patchgramLocalized(entry.title, languageCode: languageCode)
            if value != title && !alternate.contains(value) {
                alternate.append(value)
            }
        }
        return SettingsSearchableItem(
            id: "patchgram/" + entry.path,
            title: title,
            alternate: alternate,
            icon: .patchgram,
            breadcrumbs: [root] + entry.parents.map(patchgramSettingsSearchLabel),
            isVisible: link.isAvailable,
            present: { context, navigationController, _ in
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
            }
        )
    }
}

/// Some parents are section headers, whose keys are upper case ("MY PROFILE"); a breadcrumb reads
/// them in sentence case like every other one.
private func patchgramSettingsSearchLabel(_ key: String) -> String {
    let value = patchgramLocalized(key)
    guard value.count > 3, value == value.uppercased(), value != value.lowercased() else {
        return value
    }
    let lowercased = value.lowercased()
    return lowercased.prefix(1).uppercased() + lowercased.dropFirst()
}

/// One function found by the Patchgram menu's search (the button in its header).
public struct PatchgramSettingsSearchResult: Equatable {
    /// The function's `pg://` link: opening it pushes the page and highlights the row.
    public let url: String
    public let title: String
    /// Where the row lives, in the menu language: "Messages › Round Videos & Voice Messages".
    public let breadcrumbs: [String]
    /// The icon its row is drawn with: an asset name, or `system:<SF Symbol>`.
    public let icon: String
}

/// The Patchgram menu's own search: every published function (the same catalog the Settings
/// search uses), matched by its title in the menu language, English or Russian, or by the pages it
/// sits under. The pages themselves come first, then functions in catalog order. Functions whose link
/// would open nothing (Premium ones without Premium) are left out.
public func patchgramSettingsSearchResults(query: String) -> [PatchgramSettingsSearchResult] {
    let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if words.isEmpty {
        return []
    }
    var results: [PatchgramSettingsSearchResult] = []
    for entry in patchgramSettingsSearchEntries {
        let url = "pg://" + entry.path
        guard let link = PatchgramSettingsDeepLink.parse(url), link.isAvailable else {
            continue
        }
        let title = patchgramSettingsSearchLabel(entry.title)
        let breadcrumbs = entry.parents.map(patchgramSettingsSearchLabel)
        var haystack = [title.lowercased()]
        for languageCode in ["en", "ru"] {
            haystack.append(patchgramLocalized(entry.title, languageCode: languageCode).lowercased())
            for parent in entry.parents {
                haystack.append(patchgramLocalized(parent, languageCode: languageCode).lowercased())
            }
        }
        haystack.append(contentsOf: breadcrumbs.map { $0.lowercased() })
        let text = haystack.joined(separator: "\n")
        // Every word must appear somewhere: "seconds last" finds "In last seen" under "Seconds in
        // messages", and a word that is only in a breadcrumb narrows to that page.
        if words.allSatisfy({ text.contains($0) }) {
            results.append(PatchgramSettingsSearchResult(url: url, title: title, breadcrumbs: breadcrumbs, icon: entry.icon))
        }
    }
    // A title match ranks above a breadcrumb-only match.
    let lowered = words
    func titleMatches(_ result: PatchgramSettingsSearchResult) -> Bool {
        let title = result.title.lowercased()
        return lowered.allSatisfy { title.contains($0) }
    }
    return results.filter(titleMatches) + results.filter { !titleMatches($0) }
}
