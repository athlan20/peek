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
        XCTAssertEqual(store.switcherTrigger, .commandTab)
        store.switcherTrigger = .optionTab
        XCTAssertEqual(store.switcherTrigger, .optionTab)
        defaults.set("bogus", forKey: SettingsStore.switcherTriggerKey)
        XCTAssertEqual(store.switcherTrigger, .commandTab)
    }

    @MainActor
    func testModuleRegisteredInDefaultList() {
        XCTAssertTrue(FeatureModules.shared.modules.contains { $0.id == SwitcherModule.moduleID })
    }

    // MARK: - 窗口过滤与标题

    func testFilterKeepsOnlyStandardWindows() {
        XCTAssertTrue(WindowFilter.isListed(subrole: "AXStandardWindow"))
        XCTAssertFalse(WindowFilter.isListed(subrole: "AXDialog"))
        XCTAssertFalse(WindowFilter.isListed(subrole: "AXFloatingWindow"))
        XCTAssertFalse(WindowFilter.isListed(subrole: nil))
    }

    private func desc(_ key: Int, _ title: String = "t", min: Bool = false, full: Bool = false) -> WindowDescriptor<Int> {
        WindowDescriptor(key: key, title: title, isMinimized: min, isFullScreen: full)
    }

    func testBuilderFallbackTitleUsesOrdinal() {
        let items = WindowListBuilder.build([desc(1, "Inbox"), desc(2, "  "), desc(3, "")]) { "Win \($0)" }
        XCTAssertEqual(items.map(\.title), ["Inbox", "Win 2", "Win 3"])
    }

    func testBuilderKeepsFlags() {
        let items = WindowListBuilder.build([desc(1, min: true), desc(2, full: true)]) { "\($0)" }
        XCTAssertTrue(items[0].isMinimized)
        XCTAssertTrue(items[1].isFullScreen)
    }

    // MARK: - 数字角标

    func testBadgeHiddenBelowTwoWindows() {
        XCTAssertNil(WindowBadge.text(count: 0))
        XCTAssertNil(WindowBadge.text(count: 1))
        XCTAssertEqual(WindowBadge.text(count: 2), "2")
        XCTAssertEqual(WindowBadge.text(count: 99), "99")
        XCTAssertEqual(WindowBadge.text(count: 100), "99+")
        XCTAssertEqual(WindowBadge.text(count: 1000), "99+")
    }

    func testBadgeFromState() {
        var state = SwitcherWindowState<Int>()
        XCTAssertNil(state.badge(for: 1))  // 数据还没回来
        state.update(pid: 1, items: items([1]))
        XCTAssertNil(state.badge(for: 1))
        state.update(pid: 1, items: items([1, 2, 3]))
        XCTAssertEqual(state.badge(for: 1), "3")
    }

    func testNumberKeyCodes() {
        XCTAssertEqual(WindowBadge.number(forKeyCode: kVK_ANSI_1), 1)
        XCTAssertEqual(WindowBadge.number(forKeyCode: kVK_ANSI_9), 9)
        XCTAssertEqual(WindowBadge.number(forKeyCode: kVK_ANSI_Keypad3), 3)
        XCTAssertNil(WindowBadge.number(forKeyCode: kVK_ANSI_0))
        XCTAssertNil(WindowBadge.number(forKeyCode: kVK_ANSI_Keypad0))
        XCTAssertNil(WindowBadge.number(forKeyCode: kVK_ANSI_A))
    }

    // MARK: - 展开态

    private func items(_ keys: [Int]) -> [WindowItem<Int>] {
        WindowListBuilder.build(keys.map { desc($0) }) { "Win \($0)" }
    }

    func testExpandNeedsTwoWindows() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1]))
        XCTAssertFalse(state.expand(pid: 1))
        XCTAssertFalse(state.isExpanded)
        XCTAssertFalse(state.expand(pid: 99))
        state.update(pid: 2, items: items([1, 2, 3]))
        XCTAssertTrue(state.expand(pid: 2, selecting: 2))
        XCTAssertEqual(state.selectedWindow?.key, 3)
    }

    func testExpandedNavigationWrapsAndUpCollapsesAtTop() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3]))
        state.expand(pid: 1)
        state.windowNext(); state.windowNext()
        XCTAssertEqual(state.selectedWindow?.key, 3)
        state.windowNext()
        XCTAssertEqual(state.selectedWindow?.key, 1)
        state.windowPrevious()
        XCTAssertEqual(state.selectedWindow?.key, 3)
        state.windowUp()
        XCTAssertEqual(state.selectedWindow?.key, 2)
        state.windowUp()
        XCTAssertEqual(state.selectedWindow?.key, 1)
        XCTAssertTrue(state.isExpanded)
        state.windowUp()
        XCTAssertFalse(state.isExpanded)
        XCTAssertNil(state.selectedWindow)
    }

    func testRefreshKeepsSelectedWindowByIdentity() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3]))
        state.expand(pid: 1, selecting: 1)
        state.update(pid: 1, items: items([3, 2, 1]))
        XCTAssertEqual(state.selectedWindow?.key, 2)
        state.update(pid: 1, items: items([3, 1]))  // 选中的 2 没了
        XCTAssertEqual(state.selectedWindow?.key, 1)
        XCTAssertEqual(state.expansion?.index, 1)
    }

    func testRefreshCollapsesWhenLessThanTwoWindows() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2]))
        state.expand(pid: 1)
        state.update(pid: 1, items: items([1]))
        XCTAssertFalse(state.isExpanded)
    }

    func testRefreshOtherAppDoesNotTouchExpansion() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2]))
        state.expand(pid: 1)
        state.update(pid: 2, items: items([7]))
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.expandedPID, 1)
    }

    func testRemoveExpandedAppCollapses() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2]))
        state.expand(pid: 1)
        state.remove(pid: 1)
        XCTAssertFalse(state.isExpanded)
        XCTAssertTrue(state.items(for: 1).isEmpty)
        XCTAssertNil(state.badge(for: 1))
    }

    func testExplicitSelectAndCollapse() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3]))
        state.expand(pid: 1)
        state.selectWindow(2)
        XCTAssertEqual(state.selectedWindow?.key, 3)
        state.selectWindow(9)
        XCTAssertEqual(state.selectedWindow?.key, 3)
        state.collapse()
        XCTAssertFalse(state.isExpanded)
    }

    func testSelectNumberExpandsAndSelectsRow() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([10, 20, 30]))
        XCTAssertTrue(state.selectNumber(2, pid: 1))
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedWindow?.key, 20)
        // 已展开：直接跳行。
        XCTAssertTrue(state.selectNumber(3, pid: 1))
        XCTAssertEqual(state.selectedWindow?.key, 30)
        XCTAssertTrue(state.selectNumber(1, pid: 1))
        XCTAssertEqual(state.selectedWindow?.key, 10)
    }

    func testSelectNumberOutOfRangeSingleWindowOrNoDataDoesNothing() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([10, 20]))
        state.update(pid: 2, items: items([5]))
        XCTAssertFalse(state.selectNumber(3, pid: 1))
        XCTAssertFalse(state.selectNumber(0, pid: 1))
        XCTAssertFalse(state.isExpanded)
        XCTAssertFalse(state.selectNumber(1, pid: 2))
        XCTAssertFalse(state.selectNumber(1, pid: 99))
        XCTAssertFalse(state.isExpanded)
        state.selectNumber(2, pid: 1)
        XCTAssertFalse(state.selectNumber(5, pid: 1))
        XCTAssertEqual(state.selectedWindow?.key, 20)
    }

    // MARK: - 关窗后的刷新

    func testAfterCloseSelectionFallsOnNextWindow() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3, 4]))
        state.expand(pid: 1, selecting: 1)
        state.update(pid: 1, items: items([1, 3, 4]))  // 2 被关
        XCTAssertEqual(state.selectedWindow?.key, 3)
        XCTAssertEqual(state.badge(for: 1), "3")
    }

    func testAfterCloseLastRowSelectionFallsOnPrevious() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3]))
        state.expand(pid: 1, selecting: 2)
        state.update(pid: 1, items: items([1, 2]))
        XCTAssertEqual(state.selectedWindow?.key, 2)
    }

    func testAfterCloseLeavingOneOrZeroCollapsesAndDropsBadge() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2]))
        state.expand(pid: 1, selecting: 1)
        state.update(pid: 1, items: items([1]))
        XCTAssertFalse(state.isExpanded)
        XCTAssertNil(state.badge(for: 1))
        state.update(pid: 1, items: items([]))
        XCTAssertTrue(state.items(for: 1).isEmpty)
    }

    func testWindowStillThereAfterCloseKeepsState() {
        var state = SwitcherWindowState<Int>()
        state.update(pid: 1, items: items([1, 2, 3]))
        state.expand(pid: 1, selecting: 1)
        state.update(pid: 1, items: items([1, 2, 3]))  // 弹了保存提示，窗口还在
        XCTAssertEqual(state.selectedWindow?.key, 2)
        XCTAssertTrue(state.isExpanded)
    }

    // MARK: - 展开延迟设置

    func testExpandDelayClamp() {
        XCTAssertEqual(ExpandDelay.clamped(100), 200)
        XCTAssertEqual(ExpandDelay.clamped(5000), 1000)
        XCTAssertEqual(ExpandDelay.clamped(400), 400)
    }

    func testExpandDelayStoreCompatibility() throws {
        let name = "cc.yuntianyou.peek.tests.switcher-delay-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.switcherExpandDelay, 400)
        store.switcherExpandDelay = 700
        XCTAssertEqual(store.switcherExpandDelay, 700)
        defaults.set(5, forKey: SettingsStore.switcherExpandDelayKey)
        XCTAssertEqual(store.switcherExpandDelay, 200)
        defaults.set(99999, forKey: SettingsStore.switcherExpandDelayKey)
        XCTAssertEqual(store.switcherExpandDelay, 1000)
    }

    // MARK: - 状态机：展开相关按键

    func testDownExpandsAndUpCollapsesWhenCollapsed() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_DownArrow, .option)), SwitcherKeyResult(swallow: true, command: .expand))
        XCTAssertEqual(m.handle(down(kVK_UpArrow, .option)).command, .collapse)
        // ↓ 允许自动重复。
        XCTAssertEqual(m.handle(down(kVK_DownArrow, .option, repeat: true)).command, .expand)
    }

    func testExpandedKeysMapToWindowCommands() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        m.windowsExpanded = true
        XCTAssertEqual(m.handle(down(kVK_DownArrow, .option)).command, .windowNext)
        XCTAssertEqual(m.handle(down(kVK_UpArrow, .option)).command, .windowUp)
        // Tab 展开时也只在应用之间切。
        XCTAssertEqual(m.handle(down(kVK_Tab, .option)).command, .next)
        XCTAssertEqual(m.handle(down(kVK_Tab, [.option, .shift])).command, .previous)
        XCTAssertEqual(m.handle(down(kVK_RightArrow, .option)).command, .next)
        XCTAssertEqual(m.handle(down(kVK_LeftArrow, .option)).command, .previous)
        XCTAssertEqual(m.handle(down(kVK_ANSI_W, .option)).command, .letter("W"))
    }

    func testEscapeCollapsesWhenExpandedOtherwiseCancels() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        m.windowsExpanded = true
        XCTAssertEqual(m.handle(down(kVK_Escape, .option)).command, .collapse)
        XCTAssertTrue(m.isActive)
        m.windowsExpanded = false
        XCTAssertEqual(m.handle(down(kVK_Escape, .option)).command, .cancel)
        XCTAssertFalse(m.isActive)
    }

    func testBackspaceClosesWindowWhenExpandedAndQuitsOtherwise() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_Delete, .option)).command, .quit)
        XCTAssertNil(m.handle(down(kVK_ForwardDelete, .option)).command)
        m.windowsExpanded = true
        let result = m.handle(down(kVK_Delete, .option))
        XCTAssertTrue(result.swallow)
        XCTAssertEqual(result.command, .closeWindow)
        XCTAssertEqual(m.handle(down(kVK_ForwardDelete, .option)).command, .closeWindow)
        XCTAssertTrue(m.isActive)
    }

    func testCloseKeysIgnoreAutoRepeat() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        m.windowsExpanded = true
        let a = m.handle(down(kVK_Delete, .option, repeat: true))
        XCTAssertTrue(a.swallow)
        XCTAssertNil(a.command)
        XCTAssertNil(m.handle(down(kVK_ForwardDelete, .option, repeat: true)).command)
    }

    func testNumberKeysMapInBothStates() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertEqual(m.handle(down(kVK_ANSI_1, .option)), SwitcherKeyResult(swallow: true, command: .number(1)))
        XCTAssertEqual(m.handle(down(kVK_ANSI_Keypad9, .option)).command, .number(9))
        m.windowsExpanded = true
        XCTAssertEqual(m.handle(down(kVK_ANSI_4, .option)).command, .number(4))
        XCTAssertTrue(m.isActive)
    }

    func testNumberKeysDoNotRepeatAndZeroIgnored() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        let repeated = m.handle(down(kVK_ANSI_2, .option, repeat: true))
        XCTAssertTrue(repeated.swallow)
        XCTAssertNil(repeated.command)
        let zero = m.handle(down(kVK_ANSI_0, .option))
        XCTAssertTrue(zero.swallow)
        XCTAssertNil(zero.command)
    }

    func testNumberKeyPassesThroughWhenIdle() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        XCTAssertEqual(m.handle(down(kVK_ANSI_1, .option)), SwitcherKeyResult(swallow: false, command: nil))
    }

    func testCommitWhileExpandedAndResetClearsExpanded() {
        var m = SwitcherKeyMachine(trigger: .optionTab)
        _ = m.handle(down(kVK_Tab, .option))
        m.windowsExpanded = true
        XCTAssertEqual(m.handle(down(kVK_Return, .option)).command, .commit)
        m.reset()
        XCTAssertFalse(m.windowsExpanded)
        _ = m.handle(down(kVK_Tab, .option))
        XCTAssertFalse(m.windowsExpanded)
    }
}
