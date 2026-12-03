import Foundation
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

private let patchgramBadgeNamePlaceholder = "{name}"
private let patchgramMaxRenderedBadgeDescriptionLength: Int = 512

public extension PatchgramVerification {
    /// The badge whose description accompanies the name: first before the name, otherwise
    /// first after it. Filtering preserves the configured order within each badge strip.
    var descriptionItem: PatchgramBadgeItem? {
        return self.items.first(where: { $0.placement == .left })
            ?? self.items.first(where: { $0.placement == .right })
    }

    /// Uses the selected badge's own text. Only the synthesized entitlement badge can fall
    /// back to the built-in entitlement description; granted badges may have no description.
    func descriptionTemplate(defaultEntitlementDescription: String) -> String? {
        guard let item = self.descriptionItem else {
            return nil
        }
        if item.id == "primary", self.tier != .none {
            return item.description ?? defaultEntitlementDescription
        }
        return item.description
    }
}

/// A Patchgram badge line, with `{name}` filled in from the peer as it is named right now.
///
/// The backend sends the template rather than the finished sentence, so the name is put in at
/// render time: a peer who renames on Telegram is named correctly on the next redraw instead of
/// carrying whatever name was stored when the badge was written.
///
/// Text without the placeholder comes back byte-for-byte — which covers both the lines the
/// currently deployed backend still expands itself and every snapshot already cached on device.
public func patchgramBadgeDescription(_ description: String, peer: EnginePeer?, strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder) -> String {
    guard description.contains(patchgramBadgeNamePlaceholder) else {
        return description
    }
    guard let peer else {
        return patchgramBadgeDescriptionWithoutName(description)
    }
    let name = peer.displayTitle(strings: strings, displayOrder: nameDisplayOrder)
    guard !name.isEmpty else {
        return patchgramBadgeDescriptionWithoutName(description)
    }
    let substituted = description.replacingOccurrences(of: patchgramBadgeNamePlaceholder, with: name)
    // The wire value is capped, but it is the template that gets capped — a long name substituted
    // into it lands past the limit, so the finished line is trimmed here rather than on decode.
    if substituted.count > patchgramMaxRenderedBadgeDescriptionLength {
        return String(substituted.prefix(patchgramMaxRenderedBadgeDescriptionLength))
    }
    return substituted
}

/// With nobody to name, the placeholder leaves along with the space it was sitting in, rather than
/// being shown to the reader as `{name}`. Mirrors what the backend does for the one badge line that
/// is shared by every badge and so belongs to no one.
private func patchgramBadgeDescriptionWithoutName(_ description: String) -> String {
    let collapsed = description.replacingOccurrences(of: "\\s*\\{name\\}\\s*", with: " ", options: .regularExpression)
    return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
}
