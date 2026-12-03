import Carbon.HIToolbox
import XCTest
@testable import Peek

/// 应用切换的纯逻辑：拼音首字母、MRU、选中与字母轮换、按键状态机、设置兼容。
final class SwitcherTests: XCTestCase {
    // MARK: - 拼音首字母

    func testChineseInitials() {
        XCTAssertEqual(PinyinInitials.initials(of: "微信"), "WX")
        XCTAssertEqual(PinyinInitials.initials(of: "钉钉"), "DD")
        XCTAssertEqual(PinyinInitials.initials(of: "企业微信"), "QYWX")
        XCTAssertEqual(PinyinInitials.initials(of: "访达"), "FD")
    }

    func testEnglishInitialsTakeWordStarts() {
        XCTAssertEqual(PinyinInitials.initials(of: "Safari"), "S")
        XCTAssertEqual(PinyinInitials.initials(of: "Google Chrome"), "GC")
        XCTAssertEqual(PinyinInitials.initials(of: "visual studio code"), "VSC")
    }

    func testMixedAndSymbolNames() {
        XCTAssertEqual(PinyinInitials.firstLetter(of: "1Password"), "P")
        XCTAssertEqual(PinyinInitials.firstLetter(of: "QQ音乐")?.description, "Q")
        XCTAssertEqual(PinyinInitials.firstLetter(of: "微信"), "W")
        XCTAssertNil(PinyinInitials.firstLetter(of: "123"))
        XCTAssertNil(PinyinInitials.firstLetter(of: ""))
    }

    // MARK: - MRU

    func testMRUActivatedMovesToFront() {
        var mru = MRUList([1, 2, 3])
        mru.activated(3)
        XCTAssertEqual(mru.order, [3, 1, 2])
        mru.activated(9)
        XCTAssertEqual(mru.order, [9, 3, 1, 2])
    }

    func testMRUSortedDropsDeadAndAppendsUnknown() {
        var mru = MRUList([1, 2, 3])
        mru.activated(2)
        XCTAssertEqual(mru.sorted(live: [1, 3, 5, 4]), [1, 3, 5, 4])
        XCTAssertEqual(mru.sorted(live: [3, 2, 5, 1, 4]), [2, 1, 3, 5, 4])
        mru.remove(1)
        XCTAssertEqual(mru.sorted(live: [1, 2, 3]), [2, 3, 1])
    }

    func testMRUInitialDeduplicates() {
        XCTAssertEqual(MRUList([1, 2, 1, 3]).order, [1, 2, 3])
    }

    // MARK: - 选中与字母轮换

    private func entries(_ pairs: [(Int32, String)]) -> [SwitcherEntry] {
        pairs.map { SwitcherEntry(id: $0.0, name: $0.1, letter: PinyinInitials.firstLetter(of: $0.1)) }
    }

    private var sample: [SwitcherEntry] {
        entries([(1, "Finder"), (2, "Safari"), (3, "微信"), (4, "Slack"), (5, "Notes"), (6, "Sublime Text")])
    }

    func testInitialSelection() {
        XCTAssertEqual(SwitcherSelection(entries: sample).index, 1)
        XCTAssertEqual(SwitcherSelection(entries: sample, reverse: true).index, 5)
        XCTAssertEqual(SwitcherSelection(entries: sample, skipsFirst: false).index, 0)
        XCTAssertEqual(SwitcherSelection(entries: Array(sample.prefix(1))).index, 0)
        XCTAssertTrue(SwitcherSelection(entries: []).isEmpty)
    }

    func testNextPreviousWrap() {
        var sel = SwitcherSelection(entries: sample)
        sel.previous(); sel.previous()
        XCTAssertEqual(sel.index, 5)
        sel.next()
        XCTAssertEqual(sel.index, 0)
    }

    func testLetterJumpAndCycle() {
        var sel = SwitcherSelection(entries: sample)
        XCTAssertTrue(sel.jump(to: "S"))
        XCTAssertEqual(sel.current?.name, "Safari")
        XCTAssertTrue(sel.jump(to: "S"))
        XCTAssertEqual(sel.current?.name, "Slack")
        XCTAssertTrue(sel.jump(to: "S"))
        XCTAssertEqual(sel.current?.name, "Sublime Text")
        XCTAssertTrue(sel.jump(to: "S"))
        XCTAssertEqual(sel.current?.name, "Safari")
    }

    func testLetterJumpChineseAndLowercase() {
        var sel = SwitcherSelection(entries: sample)
        XCTAssertTrue(sel.jump(to: "w"))
        XCTAssertEqual(sel.current?.name, "微信")
    }

    func testNoMatchKeepsSelection() {
        var sel = SwitcherSelection(entries: sample)
        XCTAssertFalse(sel.jump(to: "Z"))
        XCTAssertEqual(sel.index, 1)
    }

    func testNavigationRestartsCycle() {
        var sel = SwitcherSelection(entries: sample)
        sel.jump(to: "S")      // Safari
        sel.jump(to: "S")      // Slack
        sel.next()             // Notes
        sel.jump(to: "S")      // 重新从第一个匹配开始
        XCTAssertEqual(sel.current?.name, "Safari")
    }

    func testRemoveKeepsSelectionOnNext() {
        var sel = SwitcherSelection(entries: sample)
        sel.select(2)
        sel.remove(id: 3)
        XCTAssertEqual(sel.current?.name, "Slack")
        sel.select(4)
        sel.remove(id: 5)  // 选中的是最后一个，被删后落到上一个
        XCTAssertEqual(sel.current?.name, "Sublime Text")
        XCTAssertEqual(sel.entries.count, 4)
    }

    func testRemoveBeforeSelectionShiftsIndex() {
        var sel = SwitcherSelection(entries: sample)
        sel.select(3)  // Slack
        sel.remove(id: 1)
        XCTAssertEqual(sel.current?.name, "Slack")
    }

    func testRemoveLastEmpties() {
        var sel = SwitcherSelection(entries: Array(sample.prefix(1)))
        sel.remove(id: 1)
        XCTAssertTrue(sel.isEmpty)
        XCTAssertNil(sel.current)
    }

    // MARK: - 按键状态机

    private func down(_ key: Int, _ mods: SwitcherModifiers, repeat isRepeat: Bool = false) -> SwitcherKeyInput {
        SwitcherKeyInput(kind: .down, keyCode: key, modifiers: mods, isRepeat: isRepeat)
    }

    func testIdleKeysPassThrough() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        XCTAssertEqual(m.handle(down(kVK_Tab, [])), SwitcherKeyResult(swallow: false, command: nil))
        XCTAssertEqual(m.handle(down(kVK_Tab, .command)), SwitcherKeyResult(swallow: false, command: nil))
        XCTAssertEqual(m.handle(down(kVK_ANSI_A, .option)), SwitcherKeyResult(swallow: false, command: nil))
        XCTAssertEqual(m.handle(down(kVK_Tab, [.option, .control])), SwitcherKeyResult(swallow: false, command: nil))
        XCTAssertFalse(m.isActive)
    }

    func testOpenWithTrigger() {
        var m = SwitcherKeyMachine(trigger: .commandTab)
        XCTAssertEqual(m.handle(down(kVK_Tab, .command)), SwitcherKeyResult(swallow: true, command: .open(reverse: false)))
        XCTAssertTrue(m.isActive)

        var m2 = SwitcherKeyMachine(trigger: .optionTab)
        XCTAssertEqual(m2.handle(down(kVK_Tab, [.option, .shift])), SwitcherKeyResult(swallow: true, command: .open(reverse: true)))
    }

    func testActiveSwallowsEverythingAndMapsCommands() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_Tab, .option)).command, .next)
        XCTAssertEqual(m.handle(down(kVK_Tab, [.option, .shift])).command, .previous)
        XCTAssertEqual(m.handle(down(kVK_RightArrow, .option)).command, .next)
        XCTAssertEqual(m.handle(down(kVK_LeftArrow, .option)).command, .previous)
        XCTAssertEqual(m.handle(down(kVK_ANSI_W, .option)).command, .letter("W"))
        XCTAssertEqual(m.handle(down(kVK_Delete, .option)).command, .quit)
        let other = m.handle(down(kVK_F5, .option))
        XCTAssertTrue(other.swallow)
        XCTAssertNil(other.command)
        XCTAssertTrue(m.isActive)
    }

    func testRepeatOnlyNavigates() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_Tab, .option, repeat: true)).command, .next)
        XCTAssertNil(m.handle(down(kVK_Delete, .option, repeat: true)).command)
        XCTAssertNil(m.handle(down(kVK_ANSI_S, .option, repeat: true)).command)
        XCTAssertNil(m.handle(down(kVK_Return, .option, repeat: true)).command)
    }

    func testReleaseModifierCommitsAndPassesFlags() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        let held = m.handle(SwitcherKeyInput(kind: .flagsChanged, keyCode: 58, modifiers: [.option, .shift]))
        XCTAssertEqual(held, SwitcherKeyResult(swallow: false, command: nil))
        let released = m.handle(SwitcherKeyInput(kind: .flagsChanged, keyCode: 58, modifiers: []))
        XCTAssertEqual(released, SwitcherKeyResult(swallow: false, command: .commit))
        XCTAssertFalse(m.isActive)
    }

    func testReturnAndEscapeEndSession() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_Return, .option)).command, .commit)
        XCTAssertFalse(m.isActive)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_Escape, .option)).command, .cancel)
        XCTAssertFalse(m.isActive)
        // 会话已结束，修饰键松开不会再提交。
        let released = m.handle(SwitcherKeyInput(kind: .flagsChanged, keyCode: 58, modifiers: []))
        XCTAssertNil(released.command)
    }

    func testKeyUpSwallowedOnlyForSwallowedKeyDown() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        _ = m.handle(down(kVK_Escape, .option))
        let tabUp = m.handle(SwitcherKeyInput(kind: .up, keyCode: kVK_Tab, modifiers: .option))
        XCTAssertTrue(tabUp.swallow)
        let escUp = m.handle(SwitcherKeyInput(kind: .up, keyCode: kVK_Escape, modifiers: .option))
        XCTAssertTrue(escUp.swallow)
        let strayUp = m.handle(SwitcherKeyInput(kind: .up, keyCode: kVK_ANSI_A, modifiers: []))
        XCTAssertFalse(strayUp.swallow)
    }

    func testLetterKeyCodeIgnoresInputMethod() {
        XCTAssertEqual(SwitcherKeyMachine.letter(forKeyCode: kVK_ANSI_Q), "Q")
        XCTAssertEqual(SwitcherKeyMachine.letter(forKeyCode: kVK_ANSI_Z), "Z")
        XCTAssertNil(SwitcherKeyMachine.letter(forKeyCode: kVK_ANSI_1))
    }

    // MARK: - 设置

    func testStoreDefaultsAndRoundTrip() throws {
        let name = "cc.yuntianyou.peek.tests.switcher-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.isModuleEnabled("switcher"))
        XCTAssertEqual(store.switcherTrigger, .optionTab)
        store.switcherTrigger = .commandTab
        XCTAssertEqual(store.switcherTrigger, .commandTab)
        defaults.set("bogus", forKey: SettingsStore.switcherTriggerKey)
        XCTAssertEqual(store.switcherTrigger, .optionTab)
    }

    @MainActor
    func testModuleRegisteredInDefaultList() {
        XCTAssertTrue(FeatureModules.shared.modules.contains { $0.id == SwitcherModule.moduleID })
    }
}
