import Foundation
let cases: [(String?, Bool, String?)] = [
    (nil, false, nil),
    ("Default", false, "Default"),
    ("Grey", false, "Grey"),
    ("Purple", false, "Purple"),
    ("PatchgramPremium", false, "PatchgramPremium"),
    ("PatchgramDefault", true, nil),
    ("PatchgramGrey", true, "Grey"),
    ("PatchgramPurple", true, "Purple"),
    ("PatchgramUnknown", true, nil),
    ("OtherIcon", false, "OtherIcon")
]
for (original, required, expected) in cases {
    let target = patchgramReplacementForRemovedAppIcon(original)
    precondition(target.needed == required && target.name == expected, "Preserve style when upgrading from removed artwork")
    if target.needed {
        precondition(!patchgramReplacementForRemovedAppIcon(target.name).needed, "Migration must not repeat on the replacement icon")
    }
}
print("App icon migration: legacy styles, primary/normal icons and idempotence passed")
