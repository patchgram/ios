import Foundation
import XCTest
@testable import TelegramApi

/// `"\(apiValue)"` bypasses the logger's redaction, so an Api value describes itself by its
/// constructor name only, never by field values. This also keeps printing independent of Swift
/// reflection metadata, which TelegramApi's release build omits.
final class ApiDescriptionTests: XCTestCase {
    func testInterpolationShowsTheConstructorNameOnly() {
        let peer = Api.Peer.peerUser(Api.Peer.Cons_peerUser(userId: 987654321))
        XCTAssertEqual("\(peer)", "peerUser")
        XCTAssertEqual(String(describing: peer), "peerUser")
        XCTAssertFalse("\(peer)".contains("987654321"))
        XCTAssertEqual("\(Api.Bool.boolTrue)", "boolTrue")
    }

    func testEveryFixtureDescribesAsItsConstructor() {
        for fixture in schemaConstructorFixtures {
            let value = fixture.make()
            let constructor = String(fixture.name.split(separator: "#")[0].split(separator: ".").last!)
            XCTAssertEqual(String(describing: value), constructor, fixture.name)
        }
    }

    /// The logger with redaction on, over every constructor and function of the schema: no string is shown but the
    /// fields `Serialization.swift` lists, and no bytes. Diagnostic logs are made to be shared, so a method that gains
    /// a string must not leak it. Every string of the fixtures is "s<number>" or starts with "aü🙂".
    func testRedactedDescriptionsShowListedTextOnly() throws {
        let shownFields: Set<String> = [
            "type", "platform", "mimeType", "format", "thumbSize", "videoCodec", "surface",
            "langCode", "langPack", "iso2", "currency", "ipAddress"
        ]
        let text = try NSRegularExpression(pattern: "\\bs[0-9]+\\b|aü|[0-9a-f]{16}\\.\\.\\.[0-9]+b")
        let field = try NSRegularExpression(pattern: "(\\w+): ")
        var described = 0
        func check(_ name: String, _ description: String) {
            described += 1
            let string = description as NSString
            for match in text.matches(in: description, range: NSRange(location: 0, length: string.length)) {
                let before = NSRange(location: 0, length: match.range.location)
                let owner = field.matches(in: description, range: before).last.map { string.substring(with: $0.range(at: 1)) } ?? "?"
                XCTAssertTrue(shownFields.contains(owner), "\(name) shows \(owner)")
            }
        }
        for fixture in schemaConstructorFixtures {
            check(fixture.name, loggerDescription(redact: true, of: fixture.make()))
        }
        for fixture in schemaFunctionFixtures {
            check(fixture.name, loggerFunctionDescription(redact: true, of: fixture.make().0))
        }
        XCTAssertGreaterThan(described, 1000)
    }

    func testLoginSecretsAndSearchesAreRedacted() {
        XCTAssertEqual(
            loggerFunctionDescription(redact: true, of: Api.functions.auth.signIn(flags: 1, phoneNumber: "+15550100", phoneCodeHash: "hash", phoneCode: "12345", emailVerification: nil).0),
            "auth.signIn(flags: 1, phoneNumber: [[redacted]], phoneCodeHash: [[redacted]], phoneCode: [[redacted]], emailVerification: nil)"
        )
        XCTAssertEqual(
            loggerFunctionDescription(redact: true, of: Api.functions.contacts.search(flags: 0, q: "a name", limit: 20).0),
            "contacts.search(flags: 0, q: [[redacted]], limit: 20)"
        )
        let place = Api.GeoPoint.geoPoint(Api.GeoPoint.Cons_geoPoint(flags: 0, long: 37.6173, lat: 55.7558, accessHash: 1, accuracyRadius: nil))
        let description = loggerDescription(redact: true, of: place)
        XCTAssertFalse(description.contains("37.6") || description.contains("55.7"), description)
    }
}
