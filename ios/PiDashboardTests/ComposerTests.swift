import XCTest
import UIKit
@testable import PiDashboard

@MainActor
final class ComposerTests: XCTestCase {
    private func tempFile(_ name: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func testTextAndCodeFilesAttachAsLabelledBlocks() throws {
        guard case .file(let f) = FileAttachment.read(try tempFile("main.go", Data("package main\n".utf8)))
        else { return XCTFail("text file should attach") }
        XCTAssertEqual(f.name, "main.go")
        XCTAssertEqual(PromptFile.compose("Review this", files: [f]),
                       "Review this\n\n<file name=\"main.go\">\npackage main\n\n</file>")
        XCTAssertEqual(PromptFile.compose("", files: [f]), "<file name=\"main.go\">\npackage main\n\n</file>")
        XCTAssertEqual(PromptFile.compose("plain", files: []), "plain")
    }

    func testBinaryFilesAreRefusedAndImagesBecomeImages() throws {
        guard case .failure(let why) = FileAttachment.read(try tempFile("blob.bin", Data([0, 159, 146, 150, 0])))
        else { return XCTFail("binary must be refused") }
        XCTAssertTrue(why.contains("blob.bin"))
        let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        guard case .image = FileAttachment.read(try tempFile("dot.png", png)) else { return XCTFail("png → image") }
    }

    func testLongFilesAreTruncated() throws {
        let big = String(repeating: "x", count: FileAttachment.maxChars + 10)
        guard case .file(let f) = FileAttachment.read(try tempFile("big.txt", Data(big.utf8))) else { return XCTFail() }
        XCTAssertTrue(f.text.hasSuffix("… (truncated)"))
        XCTAssertLessThan(f.text.count, FileAttachment.maxChars + 20)
    }

    func testQueryParsingAndCompletion() {
        XCTAssertEqual(ComposerQuery.parse("/comp"), .command("comp"))
        XCTAssertNil(ComposerQuery.parse("/compact now"))
        XCTAssertEqual(ComposerQuery.parse("look at @src/ma"), .file("src/ma"))
        XCTAssertNil(ComposerQuery.parse("mail me@ x"))
        XCTAssertEqual(ComposerQuery.complete("/comp", with: "compact"), "/compact ")
        XCTAssertEqual(ComposerQuery.complete("look at @src/ma", with: "src/main.go"), "look at @src/main.go ")
        XCTAssertEqual(ComposerQuery.complete("see @sr", with: "src/"), "see @src/")
    }

    func testCommandsFilesThinkingAndImages() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        store.outbox = { sent.append($0) }
        store.handle(["type": "commands_list", "sessionId": "s", "commands": [
            ["name": "review", "description": "Review the diff", "source": "skill"],
            ["name": "/compact", "source": "builtin"]]])
        XCTAssertEqual(store.commandSuggestions("s", prefix: "").map(\.name), ["compact", "reload", "new", "review"])
        XCTAssertEqual(store.commandSuggestions("s", prefix: "rev").map(\.name), ["review"])
        XCTAssertEqual(store.commandSuggestions("s", prefix: "ac").map(\.name), ["compact"])  // contains-match after prefix matches

        store.handle(["type": "files_list", "sessionId": "s", "query": "ma",
                      "files": [["path": "main.go", "isDirectory": false], ["path": "maps", "isDirectory": true]]])
        XCTAssertEqual(store.fileSuggestions["s"]?.files.map(\.path), ["main.go", "maps"])

        store.setThinkingLevel("s", level: "high")
        store.sendPrompt("", to: "s", images: [])                      // nothing to send
        store.sendPrompt("", to: "s", images: [PromptImage(mimeType: "image/jpeg", data: "QUJD")])
        XCTAssertEqual(sent.map { $0["type"]?.string }, ["set_thinking_level", "send_prompt"])
        XCTAssertEqual(sent[0]["level"]?.string, "high")
        XCTAssertEqual(sent[1]["images"], [["type": "image", "data": "QUJD", "mimeType": "image/jpeg"]])
    }
}
