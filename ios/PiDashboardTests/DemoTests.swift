import XCTest
@testable import PiDashboard

@MainActor
final class DemoTests: XCTestCase {
    func testDemoSeedsSessionsTranscriptAndQuestionWithoutAServer() {
        let store = DashboardStore(profile: .demo)
        XCTAssertTrue(store.isDemo)
        store.start()
        XCTAssertEqual(store.connection, .connected)
        XCTAssertEqual(store.sessions.count, 4)
        XCTAssertEqual(store.pendingPrompts("demo-release-notes").count, 1)
        let rows = ChatRow.build(from: store.transcript("demo-dark-mode").timeline, showThinking: true, showTools: true)
        XCTAssertTrue(rows.contains { if case .activity = $0 { return true }; return false })
        XCTAssertEqual(ServerProfile.demo.displayName, "Demo")
    }

    func testAnsweringTheDemoQuestionClearsIt() {
        let store = DashboardStore(profile: .demo)
        store.start()
        let q = store.pendingPrompts("demo-release-notes")[0]
        store.answer(q, answer: "1.4.0 (unreleased)")
        XCTAssertTrue(store.pendingPrompts("demo-release-notes").isEmpty)
        guard case .assistant(let m)? = store.transcript("demo-release-notes").items.last else { return XCTFail() }
        XCTAssertTrue(m.text.contains("1.4.0"))
    }
}
