import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}

// The client keeps no local list of restriction reasons of its own: the reasons Telegram's app
// configuration exempts (`ignore_restriction_reasons`) are honoured as given, whatever category
// they are, and nothing else is.
let exempted = ["sensitive", "copyright", "appleterms", "terms", "law", "porn", "unrelated"]
let configuration = ContentSettings(ignoreContentRestrictionReasons: Set(exempted), addContentRestrictionReasons: ["custom-platform"])
for reason in exempted {
    expect(configuration.ignoresRestriction(reason: reason, platform: "ios"), "server exemption is honoured: \(reason)")
}
expect(configuration.ignoreContentRestrictionReasons == Set(exempted), "server exemptions are kept unchanged")
expect(configuration.addContentRestrictionReasons == ["custom-platform"], "additional platform rules are preserved")
for reason in ["law", "porn", "terms", "copyright"] {
    expect(!ContentSettings.default.ignoresRestriction(reason: reason, platform: "ios"), "a reason the server does not exempt stays restricted: \(reason)")
}
expect(ContentSettings.default.ignoreContentRestrictionReasons.isEmpty, "default exempts nothing")
print("Content restrictions follow the server's exemptions only")
