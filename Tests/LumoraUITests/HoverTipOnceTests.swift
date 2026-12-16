import XCTest
@testable import LumoraUI

/// The "show a button's tooltip only once per day" behavior is driven by
/// `TipTracker`, which keys off date + button id in UserDefaults.
final class HoverTipOnceTests: XCTestCase {

    func testTipShownOnlyOncePerDay() {
        let id = "test.tip.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: TipTracker.shared.cacheKey(for: id)) }

        XCTAssertFalse(TipTracker.shared.isShown(id), "should not be shown before first hover")
        TipTracker.shared.markShown(id)
        XCTAssertTrue(TipTracker.shared.isShown(id), "should be marked shown after first hover")
    }

    func testDailyKeyStableWithinDay() {
        let id = "stable.id"
        // Two lookups in the same run/day must resolve to the same key.
        XCTAssertEqual(TipTracker.shared.cacheKey(for: id), TipTracker.shared.cacheKey(for: id))
        XCTAssertTrue(TipTracker.shared.cacheKey(for: id).contains(id))
    }
}
