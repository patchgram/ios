import Foundation
import TelegramCore

public extension EngineRawMessage {
    func isRestricted(platform: String, contentSettings: ContentSettings) -> Bool {
        return self.restrictionReason(platform: platform, contentSettings: contentSettings) != nil
    }
    
    func restrictionReason(platform: String, contentSettings: ContentSettings) -> String? {
        if let attribute = self.restrictedContentAttribute {
            if let value = attribute.platformText(platform: platform, contentSettings: contentSettings) {
                return value
            }
        }
        return nil
    }
}

public extension RestrictedContentMessageAttribute {
    func platformText(platform: String, contentSettings: ContentSettings) -> String? {
        for rule in self.rules {
            // Only rules for every platform hide a message (`RestrictionRule.patchgramBlocksAccess`).
            if rule.patchgramBlocksAccess, rule.reason != "sensitive" {
                if !contentSettings.ignoresRestriction(reason: rule.reason, platform: rule.platform) {
                    let restrictionCode = rule.platform.isEmpty ? rule.reason : "\(rule.reason)-\(rule.platform)"
                    return rule.reason.isEmpty ? rule.text : "\(rule.text)\n(\(restrictionCode))"
                }
            }
        }
        return nil
    }
}
