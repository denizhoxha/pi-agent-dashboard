import XCTest
@testable import PiDashboard

@MainActor
final class ComposerTests: XCTestCase {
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
