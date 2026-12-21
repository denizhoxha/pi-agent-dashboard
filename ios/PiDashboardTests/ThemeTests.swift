import XCTest
@testable import PiDashboard

final class ThemeTests: XCTestCase {
    private func defaults(_ value: String?) -> UserDefaults {
        let d = UserDefaults(suiteName: "ThemeTests-\(UUID().uuidString)")!
        if let value { d.set(value, forKey: ThemeStore.key) }
        return d
    }

    func testDefaultsToMidnight() {
        XCTAssertEqual(ThemeStore(defaults: defaults(nil)).theme, .midnight)
    }

    func testRestoresSavedTheme() {
        XCTAssertEqual(ThemeStore(defaults: defaults("rose")).theme, .rose)
    }

    func testUnknownSavedValueFallsBack() {
        XCTAssertEqual(ThemeStore(defaults: defaults("neon")).theme, .midnight)
    }

    func testIconNames() {
        XCTAssertNil(AppTheme.midnight.iconName, "default theme uses the primary icon")
        XCTAssertEqual(AppTheme.ocean.iconName, "AppIcon-Ocean")
        XCTAssertEqual(Set(AppTheme.allCases.compactMap(\.iconName)),
                       ["AppIcon-Ocean", "AppIcon-Coral", "AppIcon-Saffron", "AppIcon-Rose"])
    }
}
