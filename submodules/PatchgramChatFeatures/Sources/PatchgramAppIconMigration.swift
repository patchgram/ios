import Foundation

/// One-way upgrade from artwork that is no longer shipped. Normal icon choices stay intact.
public func patchgramReplacementForRemovedAppIcon(_ name: String?) -> (needed: Bool, name: String?) {
    guard let name, name.hasPrefix("Patchgram") else {
        return (false, name)
    }
    switch name {
    case "PatchgramGrey": return (true, "Grey")
    case "PatchgramPurple": return (true, "Purple")
    case "PatchgramPremium": return (false, name)
    default: return (true, nil)
    }
}
