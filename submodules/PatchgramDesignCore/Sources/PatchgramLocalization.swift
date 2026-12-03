import Foundation
import TelegramCore
import TelegramUIPreferences

private final class PatchgramLocalizationBundleMarker {
}

private let patchgramMenuLanguageDefaultsKey = "patchgram.menuLanguage"
private let patchgramLocalizationLock = NSLock()
private var patchgramMenuLanguage: PatchgramMenuLanguage = PatchgramMenuLanguage(
    rawValue: Int32(UserDefaults.standard.integer(forKey: patchgramMenuLanguageDefaultsKey))
) ?? .english

private let patchgramLocalizationBundle: Bundle? = {
    let owningBundle = Bundle(for: PatchgramLocalizationBundleMarker.self)
    guard let url = owningBundle.url(forResource: "PatchgramLocalizationBundle", withExtension: "bundle") else {
        return nil
    }
    return Bundle(url: url)
}()

// Per-language bundles, looked up once. This runs for every fork string (some 1500 call sites, many
// rebuilt on each settings update), and the lookup — finding the .lproj and resolving a Bundle for
// it — cost far more than the string itself. A missing language is remembered as nil too.
private var patchgramLanguageBundles: [String: Bundle?] = [:]

private func patchgramLanguageBundle(_ languageCode: String) -> Bundle? {
    patchgramLocalizationLock.lock()
    defer {
        patchgramLocalizationLock.unlock()
    }
    if let cached = patchgramLanguageBundles[languageCode] {
        return cached
    }
    var languageBundle: Bundle?
    if let bundle = patchgramLocalizationBundle, let languageURL = bundle.url(forResource: languageCode, withExtension: "lproj") {
        languageBundle = Bundle(url: languageURL)
    }
    patchgramLanguageBundles[languageCode] = .some(languageBundle)
    return languageBundle
}

public func patchgramSetMenuLanguage(_ language: PatchgramMenuLanguage) {
    patchgramLocalizationLock.lock()
    patchgramMenuLanguage = language
    patchgramLocalizationLock.unlock()
    UserDefaults.standard.set(language.rawValue, forKey: patchgramMenuLanguageDefaultsKey)
}

public func patchgramCurrentMenuLanguage() -> PatchgramMenuLanguage {
    patchgramLocalizationLock.lock()
    let language = patchgramMenuLanguage
    patchgramLocalizationLock.unlock()
    return language
}

public func patchgramLocalized(_ key: String) -> String {
    patchgramLocalizationLock.lock()
    let language = patchgramMenuLanguage
    patchgramLocalizationLock.unlock()

    let languageCode: String
    switch language {
    case .english:
        languageCode = "en"
    case .russian:
        languageCode = "ru"
    }

    return patchgramLocalized(key, languageCode: languageCode)
}

/// Localizes a stock-client surface using its selected app language, independently of the
/// Patchgram menu language. Lowercase mode still applies to the result.
public func patchgramLocalized(_ key: String, languageCode: String) -> String {
    let languageCode = languageCode.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? "en"
    guard let languageBundle = patchgramLanguageBundle(languageCode) else {
        // English is the key itself — the catalogue only carries translations away from it — so
        // this is the ordinary path for it, not a failure. Lowercase mode applies here too, which
        // is why the mode looked like it only worked in Russian.
        return patchgramApplyLowercaseMode(key)
    }
    return patchgramApplyLowercaseMode(languageBundle.localizedString(forKey: key, value: key, table: "PatchgramLocalizable"))
}

/// Patchgram "Lowercase mode", for this fork's own menus. The rest of the interface is answered
/// where its strings are read; these are read here, so this is where they are answered.
///
/// The whole string, not just its first letter: a title is capitalised word by word ("Private
/// Chats"), and lowering only the first of them reads as a typo rather than as a choice.
public func patchgramApplyLowercaseMode(_ string: String) -> String {
    return patchgramLowercased(string)
}

public func patchgramLocalizedFormat(_ key: String, _ arguments: CVarArg...) -> String {
    return String(format: patchgramLocalized(key), arguments: arguments)
}

public func patchgramMenuLanguageTitle(_ language: PatchgramMenuLanguage) -> String {
    switch language {
    case .english:
        return "English"
    case .russian:
        return "Русский"
    }
}

/// Patchgram: the app's own name, as it should read to the user.
///
/// The bundled strings already say Patchgram, but a client running on a downloaded language pack
/// reads that pack instead, and the packs come from Telegram — so anything that names the app in one
/// of them names the wrong app. This answers for the few places where that name is addressed to the
/// user as *this* app: the permission alerts, which ask them to go and switch this app on in
/// Settings, where it is listed under its own name.
///
/// Deliberately not applied to everything. The login strings name the Telegram app on purpose,
/// because that is the app the code arrives in.
/// Matched without regard to case, and answered in the case it was found in: "Lowercase mode" lowers
/// the whole string before this is reached, so an exact match on "Telegram" finds nothing there and
/// the alert keeps the other app's name in the one mode where nothing else does.
public func patchgramAppNamed(_ string: String) -> String {
    var result = string
    var searchStart = result.startIndex
    while searchStart < result.endIndex, let range = result.range(of: "telegram", options: [.caseInsensitive], range: searchStart ..< result.endIndex) {
        let matched = String(result[range])
        let replacement: String
        if matched == matched.uppercased() {
            replacement = "PATCHGRAM"
        } else if matched.first?.isUppercase == true {
            replacement = "Patchgram"
        } else {
            replacement = "patchgram"
        }
        let continueOffset = result.distance(from: result.startIndex, to: range.lowerBound) + replacement.count
        result.replaceSubrange(range, with: replacement)
        searchStart = result.index(result.startIndex, offsetBy: continueOffset)
    }
    return result
}
