import XCTest
@testable import SettingsUI

/// A session's `app_version` is any string another client sent in `initConnection`. The list of sessions drops the
/// build number in parentheses; a ")" before the " (" used to trap there and crash Settings > Devices.
final class RecentSessionAppVersionTests: XCTestCase {
    func testOrdinaryVersionsKeepTheirLook() {
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("10.2 (1234)"), "10.2")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("10.2 (1234) APPSTORE"), "10.2")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("10.2 (1234) BETA"), "10.2 Beta")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("5.4.1 x64"), "5.4.1 x64")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("12.0 "), "12.0")

        XCTAssertEqual(RecentSessionAppVersion.cleaned("10.2 (1234) APPSTORE"), "10.2 (1234)")
        XCTAssertEqual(RecentSessionAppVersion.cleaned("10.2 BETA"), "10.2 Beta")
    }

    func testClosingParenthesisBeforeTheOpeningOneDoesNotTrap() {
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber(") а ("), ") а (")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber(") а("), ") а(")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("Telegram ) а ("), "Telegram ) а (")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("🙂) 🙂 ("), "🙂) 🙂 (")
        // A ")" after the " (" still closes it.
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("1.0) x (2) y"), "1.0) x y")
    }

    func testAnyStringIsShown() {
        let samples = ["", " ", "(", ")", ")(", ") (", " (", " ()", "a (1", "a (1))", "((()))", " ( ) ( )", "\u{301}) (\u{301})",
                       "👨‍👩‍👧) ( 👨‍👩‍👧", String(repeating: ") а (", count: 2000), String(repeating: "я", count: 10000)]
        for sample in samples {
            _ = RecentSessionAppVersion.withoutBuildNumber(sample)
            _ = RecentSessionAppVersion.cleaned(sample)
        }
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber(" ()"), "")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("a (1"), "a (1")
        XCTAssertEqual(RecentSessionAppVersion.withoutBuildNumber("a (1))"), "a)")
    }
}
