import XCTest
import Foundation
import Postbox
import TelegramCore
import RichTextEditorCore
@testable import ChatRichTextEditorComposer

/// A folded quote's `collapsed` flag on its way to the wire. The composer's send chain is
///
///   editor `Document` → `ChatInputContent` → `isEntityExpressible()` → `InstantPage` → Api.PageBlock
///
/// These tests cover every hop up to the `InstantPage` the Api encoder reads. The last hop is
/// TelegramCore's (`InstantPage.swift`, `apiInputBlock`), pinned by `InstantPageBlockQuoteCollapsedWireTests`:
/// an empty or single-paragraph quote encodes as `pageBlockBlockquote` and every other shape as
/// `pageBlockBlockquoteBlocks`, and both carry `collapsed` in `flags.0`.
final class CollapsedQuoteWireProbeTests: XCTestCase {
    private func para(_ id: String, _ text: String) -> Block {
        .paragraph(ParagraphBlock(id: BlockID(id), runs: [TextRun(text: text)]))
    }
    private func foldedQuote(children: [Block], author: String = "") -> Document {
        Document(blocks: [.blockQuote(BlockQuote(
            id: BlockID("q"), children: children, collapsed: true,
            author: author.isEmpty ? [] : [TextRun(text: author)]))])
    }
    /// The composer's own send chain, up to the shape the Api encoder branches on.
    private func sent(_ document: Document) -> (collapsed: Bool?, innerBlocks: Int, entityExpressible: Bool) {
        let content = chatInputContent(fromDocument: document, media: [:], emojiFiles: [:])
        let page = instantPage(from: content)
        guard case let .blockQuote(blocks, _, collapsed)? = page.blocks.first else {
            return (nil, -1, content.isEntityExpressible())
        }
        return (collapsed, blocks.count, content.isEntityExpressible())
    }

    /// A folded quote of plain paragraphs is the entity set's collapsible quote
    /// (`.BlockQuote(isCollapsed: true)`), so the composer sends it — and saves an edit of it — as text
    /// with entities, which folds for every shape and every client. Only what the entity set cannot hold
    /// (an author line) still takes the RICH path, where the wire gap below applies. (Until 2026-11-24 every
    /// folded quote took the rich path, which is what the 2026-09-15 report was.)
    func test_aFoldedQuoteOfPlainParagraphsTakesTheEntityPath() {
        XCTAssertTrue(sent(foldedQuote(children: [para("a", "one")])).entityExpressible)
        XCTAssertTrue(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).entityExpressible)
        XCTAssertFalse(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).entityExpressible)
    }

    /// Every client hop preserves the flag, whatever the quote's shape.
    func test_theClientChainPreservesTheFlagForEveryShape() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).collapsed, true)
    }

    /// The quote's block count, which picks its wire constructor, survives the chain: one paragraph
    /// stays `pageBlockBlockquote`'s shape, two blocks take `pageBlockBlockquoteBlocks`.
    func test_theClientChainKeepsTheQuotesBlockCount() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).innerBlocks, 1)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).innerBlocks, 1,
                       "an author line rides in the caption and does not change the block count")
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).innerBlocks, 2)
    }
}
