import Foundation

/// GitHub Release 说明解析成给用户看的条目列表。
///
/// 说明文件约定（`docs/release-notes/vX.Y.Z.md`）：
/// ```
/// ## 中文
/// - 新增……
/// ## English
/// - New ...
/// ```
/// 按界面语言只取对应的一段；没有分段时取全部。去掉 HTML 注释、`Full Changelog` 链接行和标题行，
/// 列表符号去掉，每行一条。条目里保留行内 Markdown（粗体、链接），由界面渲染。
struct ReleaseNotes: Equatable, Sendable {
    let items: [String]

    var isEmpty: Bool { items.isEmpty }

    enum Language: Sendable { case zh, en }

    static func parse(_ raw: String, language: Language) -> ReleaseNotes {
        let lines = stripComments(raw).components(separatedBy: .newlines)

        // 按语言标题切段；标题之前的内容不属于任何一段。
        var sections: [Language: [String]] = [:]
        var current: Language?
        var sawLanguageHeading = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if let lang = headingLanguage(title) {
                    current = lang
                    sawLanguageHeading = true
                    continue
                }
            }
            if let current { sections[current, default: []].append(line) }
        }

        let chosen: [String]
        if sawLanguageHeading {
            chosen = sections[language] ?? sections[language == .zh ? .en : .zh] ?? []
        } else {
            chosen = lines
        }
        return ReleaseNotes(items: chosen.compactMap(item(from:)))
    }

    /// 当前界面语言。跟随系统时看 app 实际用的本地化。
    static func currentLanguage(locale: Locale = L10n.currentLocale(), bundle: Bundle = .main) -> Language {
        let id = locale == .autoupdatingCurrent
            ? (bundle.preferredLocalizations.first ?? "en")
            : locale.identifier
        return id.hasPrefix("zh") ? .zh : .en
    }

    // MARK: - 内部

    private static func headingLanguage(_ title: String) -> Language? {
        switch title.lowercased() {
        case "中文", "简体中文", "chinese", "zh", "zh-hans": .zh
        case "english", "英文", "en": .en
        default: nil
        }
    }

    private static func stripComments(_ text: String) -> String {
        var result = text
        while let start = result.range(of: "<!--") {
            guard let end = result.range(of: "-->", range: start.upperBound..<result.endIndex) else {
                result.removeSubrange(start.lowerBound..<result.endIndex)
                break
            }
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result
    }

    private static func item(from line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
        if text.localizedCaseInsensitiveContains("Full Changelog") { return nil }
        if text.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { return nil }  // 分隔线
        for marker in ["- ", "* ", "+ "] where text.hasPrefix(marker) {
            text = String(text.dropFirst(marker.count))
            break
        }
        // 有序列表：`1. xxx`
        if let dot = text.firstIndex(of: "."), text[..<dot].allSatisfy(\.isNumber), !text[..<dot].isEmpty {
            let rest = text[text.index(after: dot)...]
            if rest.hasPrefix(" ") { text = rest.trimmingCharacters(in: .whitespaces) }
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
