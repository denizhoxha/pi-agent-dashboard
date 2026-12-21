import SwiftUI
import XCTest
@testable import PiDashboard

/// The real composer field, hosted in a window, driven the way a hardware keyboard drives it.
@MainActor
final class ComposerTextViewTests: XCTestCase {
    private final class Box: ObservableObject {
        @Published var text = ""
        var sent: [String] = []
    }

    private struct Harness: View {
        @ObservedObject var box: Box
        var body: some View {
            ComposerTextView(text: $box.text, placeholder: "Message") {
                box.sent.append(box.text)
                box.text = ""
            }
        }
    }

    private func host(_ box: Box) throws -> (UIWindow, ReturnAwareTextView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.rootViewController = UIHostingController(rootView: Harness(box: box))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        func find(_ v: UIView) -> ReturnAwareTextView? {
            if let t = v as? ReturnAwareTextView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        let field = try XCTUnwrap(find(window))
        field.becomeFirstResponder()
        return (window, field)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    func testReturnSendsWhatIsInTheFieldAndClearsIt() throws {
        let box = Box()
        let (window, field) = try host(box)
        field.insertText("Ship the whole sentence please")
        field.handleReturnKey([])
        settle()
        XCTAssertEqual(box.sent, ["Ship the whole sentence please"])
        XCTAssertEqual(field.text, "", "field cleared after sending")
        XCTAssertTrue(field.isFirstResponder, "field keeps focus")
        _ = window
    }

    func testReturnUsesTheFieldEvenWhenTheBindingLagsBehind() throws {
        let box = Box()
        let (window, field) = try host(box)
        field.insertText("Ship")
        settle()
        field.text = "Ship it now"                 // text the binding has not been told about yet
        field.handleReturnKey([])
        settle()
        XCTAssertEqual(box.sent, ["Ship it now"])
        _ = window
    }

    func testShiftReturnAddsALineAndCommandReturnIsLeftAlone() throws {
        let box = Box()
        let (window, field) = try host(box)
        field.insertText("line one")
        XCTAssertTrue(field.handleReturnKey(.shift))
        field.insertText("line two")
        settle()
        XCTAssertEqual(box.text, "line one\nline two")
        XCTAssertTrue(box.sent.isEmpty)
        XCTAssertFalse(field.handleReturnKey(.command))
        XCTAssertTrue(box.sent.isEmpty)
        _ = window
    }
}
