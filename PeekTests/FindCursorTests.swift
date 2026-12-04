import XCTest
@testable import Peek

/// 找鼠标：双击 ⌘ 判定。
final class FindCursorTests: XCTestCase {
    /// 按一下 ⌘：在 `at` 按下，`hold` 秒后松开。返回松开时是否判定为双击。
    private func tap(_ d: inout DoubleTapDetector, at t: TimeInterval, hold: TimeInterval = 0.08) -> Bool {
        XCTAssertFalse(d.modifiersChanged(key: true, others: false, time: t))
        return d.modifiersChanged(key: false, others: false, time: t + hold)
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
        XCTAssertFalse(d.modifiersChanged(key: true, others: false, time: 0.2))
        d.keyPressed()
        XCTAssertFalse(d.modifiersChanged(key: false, others: false, time: 0.25))
    }

    func testCopyTwiceDoesNotTrigger() {
        var d = DoubleTapDetector()
        for start in [0.0, 0.2] {
            XCTAssertFalse(d.modifiersChanged(key: true, others: false, time: start))
            d.keyPressed()
            XCTAssertFalse(d.modifiersChanged(key: false, others: false, time: start + 0.08))
        }
    }

    func testOtherModifierCancels() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        // 第二下变成 ⌘⇧。
        XCTAssertFalse(d.modifiersChanged(key: true, others: false, time: 0.2))
        XCTAssertFalse(d.modifiersChanged(key: true, others: true, time: 0.22))
        XCTAssertFalse(d.modifiersChanged(key: true, others: false, time: 0.24))
        XCTAssertFalse(d.modifiersChanged(key: false, others: false, time: 0.26))
    }

    func testKeyPressBetweenTapsCancels() {
        var d = DoubleTapDetector()
        XCTAssertFalse(tap(&d, at: 0))
        d.keyPressed()
        XCTAssertFalse(tap(&d, at: 0.2))
    }

    // MARK: - 甩鼠标

    /// 在 x 轴上来回扫 `sweeps` 笔，每笔 `distance` 点、分 5 步、每步 `step` 秒。返回第一次触发的笔号。
    private func sweep(_ d: inout ShakeDetector, sweeps: Int, distance: CGFloat, step: TimeInterval,
                       start: TimeInterval = 0) -> Int? {
        var x: CGFloat = 500
        var t = start
        _ = d.feed(x: x, time: t)
        for i in 0..<sweeps {
            let dir: CGFloat = i.isMultiple(of: 2) ? 1 : -1
            for _ in 0..<5 {
                x += dir * distance / 5
                t += step
                if d.feed(x: x, time: t) { return i }
            }
        }
        return nil
    }

    func testFastShakeTriggers() {
        var d = ShakeDetector()
        XCTAssertEqual(sweep(&d, sweeps: 8, distance: 100, step: 0.01), 4)
    }

    func testShortWigglesDoNotTrigger() {
        var d = ShakeDetector()
        XCTAssertNil(sweep(&d, sweeps: 20, distance: 30, step: 0.01))
    }

    func testSlowBackAndForthDoesNotTrigger() {
        var d = ShakeDetector()
        XCTAssertNil(sweep(&d, sweeps: 12, distance: 200, step: 0.1))
    }

    func testShakeCooldown() {
        var d = ShakeDetector()
        XCTAssertNotNil(sweep(&d, sweeps: 6, distance: 100, step: 0.01, start: 0))
        XCTAssertNil(sweep(&d, sweeps: 12, distance: 100, step: 0.01, start: 0.3))
        XCTAssertNotNil(sweep(&d, sweeps: 8, distance: 100, step: 0.01, start: 5))
    }

    // MARK: - 设置

    func testSettingsDefaultsAndPersist() throws {
        let name = "cc.yuntianyou.peek.tests.findcursor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.isModuleEnabled("findCursor"))
        XCTAssertEqual(store.findCursorStyle, .aurora)
        XCTAssertEqual(store.findCursorDoubleTap, .command)
        XCTAssertTrue(store.findCursorShake)
        XCTAssertEqual(store.findCursorHotKey, .findCursorDefault)
        XCTAssertEqual(KeyCombo.findCursorDefault.displayString, "⌃⌥⌘M")

        store.findCursorStyle = .focus
        store.findCursorDoubleTap = .off
        store.findCursorShake = false
        let combo = KeyCombo(keyCode: 0x03, modifiers: KeyCombo.findCursorDefault.modifiers)
        store.findCursorHotKey = combo
        XCTAssertEqual(store.findCursorStyle, .focus)
        XCTAssertEqual(store.findCursorDoubleTap, .off)
        XCTAssertFalse(store.findCursorShake)
        XCTAssertEqual(store.findCursorHotKey, combo)
        XCTAssertEqual(store.screenshotHotKey, .screenshotDefault)

        defaults.set("bogus", forKey: SettingsStore.findCursorStyleKey)
        defaults.set("bogus", forKey: SettingsStore.findCursorDoubleTapKey)
        XCTAssertEqual(store.findCursorStyle, .aurora)
        XCTAssertEqual(store.findCursorDoubleTap, .command)
    }
}
