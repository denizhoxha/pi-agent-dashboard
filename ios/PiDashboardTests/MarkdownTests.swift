import XCTest
@testable import PiDashboard

final class MarkdownTests: XCTestCase {
    typealias Block = MarkdownDocument.Block

    func testParagraphsSplitOnBlankLines() {
        let blocks = MarkdownDocument.parse("one\ntwo\n\nthree")
        XCTAssertEqual(blocks, [.paragraph("one\ntwo"), .paragraph("three")])
    }

    func testHeadingAndRule() {
        let blocks = MarkdownDocument.parse("## Title\n---\ntext")
        XCTAssertEqual(blocks, [.heading(level: 2, text: "Title"), .rule, .paragraph("text")])
    }

    func testBulletNumberAndTaskLists() {
        let blocks = MarkdownDocument.parse("- **a**: one\n  wrapped\n- b\n  - nested\n\n1. first\n2. second\n- [x] done\n- [ ] todo")
        guard case .list(let items) = blocks.first else { return XCTFail("expected list, got \(blocks)") }
        XCTAssertEqual(items.map(\.text), ["**a**: one\nwrapped", "b", "nested", "first", "second", "done", "todo"])
        XCTAssertEqual(items.map(\.indent), [0, 0, 1, 0, 0, 0, 0])
        XCTAssertEqual(items[3].marker, .number("1"))
        XCTAssertEqual(items[5].marker, .task(true))
        XCTAssertEqual(items[6].marker, .task(false))
        XCTAssertEqual(blocks.count, 1)
    }

    func testTable() {
        let md = "| Step | Commit |\n|---|:--|\n| 1 | `47f3dfb` |\n| 2 | d25fb2d |\nafter"
        let blocks = MarkdownDocument.parse(md)
        XCTAssertEqual(blocks, [
            .table(header: ["Step", "Commit"], rows: [["1", "`47f3dfb`"], ["2", "d25fb2d"]]),
            .paragraph("after"),
        ])
    }

    func testFencedCodeKeepsMarkdownLiteral() {
        let blocks = MarkdownDocument.parse("before\n```swift\n- not a list\n| not | table |\n```\nafter")
        XCTAssertEqual(blocks, [
            .paragraph("before"),
            .code(language: "swift", code: "- not a list\n| not | table |"),
            .paragraph("after"),
        ])
    }

    func testUnterminatedFenceWhileStreaming() {
        XCTAssertEqual(MarkdownDocument.parse("```\nlet x = 1"), [.code(language: "", code: "let x = 1")])
    }

    func testQuote() {
        XCTAssertEqual(MarkdownDocument.parse("> a\n> b\nc"), [.quote("a\nb"), .paragraph("c")])
    }
}
