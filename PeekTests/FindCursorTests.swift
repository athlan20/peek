import XCTest
@testable import Peek

/// 找鼠标：晃动判定和设置读写。
final class FindCursorTests: XCTestCase {
    /// 以 `step` 秒为间隔，在 x 轴上来回扫 `sweeps` 笔，每笔 `distance` 点、分 5 步走完。返回第一次触发的笔号。
    private func sweep(_ detector: inout ShakeDetector, sweeps: Int, distance: CGFloat, step: TimeInterval,
                       start: TimeInterval = 0) -> Int? {
        var x: CGFloat = 500
        var t = start
        _ = detector.feed(x: x, time: t)
        for i in 0..<sweeps {
            let dir: CGFloat = i.isMultiple(of: 2) ? 1 : -1
            for _ in 0..<5 {
                x += dir * distance / 5
                t += step
                if detector.feed(x: x, time: t) { return i }
            }
        }
        return nil
    }

    func testFastShakeTriggers() {
        var d = ShakeDetector()
        // 每笔 100 点、50 ms：第 5 笔开头完成第 4 次折返。
        XCTAssertEqual(sweep(&d, sweeps: 8, distance: 100, step: 0.01), 4)
    }

    func testShortWigglesDoNotTrigger() {
        var d = ShakeDetector()
        XCTAssertNil(sweep(&d, sweeps: 20, distance: 30, step: 0.01))
    }

    func testSlowBackAndForthDoesNotTrigger() {
        var d = ShakeDetector()
        // 每笔 0.5 秒：1 秒窗口里最多 2 次折返。
        XCTAssertNil(sweep(&d, sweeps: 12, distance: 200, step: 0.1))
    }

    func testOneDirectionDoesNotTrigger() {
        var d = ShakeDetector()
        var triggered = false
        for i in 0..<200 { triggered = triggered || d.feed(x: CGFloat(i * 20), time: Double(i) * 0.005) }
        XCTAssertFalse(triggered)
    }

    func testCooldownPreventsRepeatThenAllowsAgain() {
        var d = ShakeDetector()
        XCTAssertNotNil(sweep(&d, sweeps: 6, distance: 100, step: 0.01, start: 0))
        // 紧接着继续晃：冷却 1 秒内不再触发。
        XCTAssertNil(sweep(&d, sweeps: 12, distance: 100, step: 0.01, start: 0.3))
        // 冷却过后再晃又能触发。
        XCTAssertNotNil(sweep(&d, sweeps: 8, distance: 100, step: 0.01, start: 5))
    }

    func testHotKeyDefaultsAndPersists() throws {
        let name = "cc.yuntianyou.peek.tests.findcursor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.findCursorHotKey, .findCursorDefault)
        XCTAssertEqual(KeyCombo.findCursorDefault.displayString, "⌃⌥⌘M")
        XCTAssertFalse(store.isModuleEnabled("findCursor"))
        let combo = KeyCombo(keyCode: 0x03, modifiers: KeyCombo.findCursorDefault.modifiers)
        store.findCursorHotKey = combo
        XCTAssertEqual(store.findCursorHotKey, combo)
        // 和截图快捷键互不影响。
        XCTAssertEqual(store.screenshotHotKey, .screenshotDefault)
        defaults.set(0, forKey: SettingsStore.findCursorHotKeyModifiersKey)
        XCTAssertEqual(store.findCursorHotKey, .findCursorDefault)
    }
}
