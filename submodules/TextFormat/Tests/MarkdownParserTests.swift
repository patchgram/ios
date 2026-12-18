import XCTest
import UIKit
import Markdown

/// `parseMarkdownIntoAttributedString` formats localized strings with arguments the server or other people control
/// (the bot connection banner's device and location, among others), so any argument must come out as text.
final class MarkdownParserTests: XCTestCase {
    private let attributes: MarkdownAttributes = {
        let font = UIFont.systemFont(ofSize: 15.0)
        let bold = UIFont.boldSystemFont(ofSize: 15.0)
        return MarkdownAttributes(
            body: MarkdownAttributeSet(font: font, textColor: .black),
            bold: MarkdownAttributeSet(font: bold, textColor: .black),
            link: MarkdownAttributeSet(font: font, textColor: .blue),
            linkAttribute: { _ in nil }
        )
    }()

    private func parse(_ string: String) -> String {
        return parseMarkdownIntoAttributedString(string, attributes: self.attributes).string
    }

    func testMarkupKeepsItsLook() {
        XCTAssertEqual(self.parse("a **b** c"), "a b c")
        XCTAssertEqual(self.parse("Bot [@bot](peer) connected"), "Bot @bot connected")
        XCTAssertEqual(self.parse("***b**"), "*b")
        XCTAssertEqual(self.parse("*a*"), "*a*")
        XCTAssertEqual(self.parse("\\*a"), "*a")
    }

    // "**" with no closing pair used to lose text, and a "**" at the end of what was left threw NSRangeException.
    func testUnclosedBoldIsText() {
        XCTAssertEqual(self.parse("***x"), "***x")
        XCTAssertEqual(self.parse("**abc"), "**abc")
        XCTAssertEqual(self.parse("**x"), "**x")
        XCTAssertEqual(self.parse("x***y z"), "x***y z")
        XCTAssertEqual(self.parse("Bot [@bot](peer) from ***x in а"), "Bot @bot from ***x in а")
    }

    // The escape before "*" is removed by UTF-16 length; a character count cut the emoji before it in half.
    func testEscapeAfterEmoji() {
        XCTAssertEqual(self.parse("🙂\\*a"), "🙂*a")
        XCTAssertEqual(self.parse("👨‍👩‍👧 \\*a"), "👨‍👩‍👧 *a")
    }

    func testAnyArgumentIsText() {
        let alphabet = ["[", "]", "(", ")", "*", "\\", "а", "🙂", " ", "e\u{301}", "x", "_", "-"]
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 20000 {
            let argument = (0 ..< Int.random(in: 0 ... 10, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! }.joined()
            _ = self.parse("Bot [@bot](peer) wants to connect from \(argument) in \(argument).")
            _ = self.parse(argument)
        }
    }
}
