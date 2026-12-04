import XCTest
@testable import Peek

/// 找鼠标：双击 ⌘ 判定。
final class FindCursorTests: XCTestCase {
    /// 按一下 ⌘：在 `at` 按下，`hold` 秒后松开。返回松开时是否判定为双击。
    private func tap(_ d: inout DoubleTapDetector, at t: TimeInterval, hold: TimeInterval = 0.08) -> Bool {
        XCTAssertFalse(d.modifiersChanged(command: true, others: false, time: t))
        return d.modifiersChanged(command: false, others: false, time: t + hold)
    }

    func testDoubleTapTriggers() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        XCTAssertTrue(tap(&d, at: 0.25))
    }

    func testTripleTapTriggersOnlyOnce() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        XCTAssertTrue(tap(&d, at: 0.2))
        XCTAssertFalse(tap(&d, at: 0.4))
    }

    func testSlowSecondTapDoesNotTrigger() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        XCTAssertFalse(tap(&d, at: 0.6))
        // 但它可以作为新一轮的第一下。
        XCTAssertTrue(tap(&d, at: 0.85))
    }

    func testLongHoldDoesNotCount() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0, hold: 0.6))
        XCTAssertFalse(tap(&d, at: 0.75))
    }

    func testCommandShortcutBetweenTapsCancels() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        // 第二下是 ⌘C：按住时按了别的键。
        XCTAssertFalse(d.modifiersChanged(command: true, others: false, time: 0.2))
        d.keyPressed()
        XCTAssertFalse(d.modifiersChanged(command: false, others: false, time: 0.25))
    }

    func testCopyTwiceDoesNotTrigger() {
        var d = DoubleTapDetector()
        for start in [0.0, 0.2] {
            XCTAssertFalse(d.modifiersChanged(command: true, others: false, time: start))
            d.keyPressed()
            XCTAssertFalse(d.modifiersChanged(command: false, others: false, time: start + 0.08))
        }
    }

    func testOtherModifierCancels() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        // 第二下变成 ⌘⇧。
        XCTAssertFalse(d.modifiersChanged(command: true, others: false, time: 0.2))
        XCTAssertFalse(d.modifiersChanged(command: true, others: true, time: 0.22))
        XCTAssertFalse(d.modifiersChanged(command: true, others: false, time: 0.24))
        XCTAssertFalse(d.modifiersChanged(command: false, others: false, time: 0.26))
    }

    func testKeyPressBetweenTapsCancels() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        d.keyPressed()
        XCTAssertFalse(tap(&d, at: 0.2))
    }

    func testModuleDefaultsOff() throws {
        let name = "cc.yuntianyou.peek.tests.findcursor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(SettingsStore(defaults: defaults).isModuleEnabled("findCursor"))
    }
}
