enum ShortcutCatalog {
    private static let englishGroups = makeGroups(.english)
    private static let chineseGroups = makeGroups(.chinese)
    private static let englishTargets = makeMappingTargets(.english)
    private static let chineseTargets = makeMappingTargets(.chinese)

    static func mappingTargets(language: AppUILanguage) -> [SettingChoice] {
        language == .english ? englishTargets : chineseTargets
    }

    private static func usesReaderBindings(_ group: ShortcutGroup.Context, _ item: ShortcutItem) -> Bool {
        switch group {
        case .files, .reading, .search, .view, .highlights, .selection: true
        case .dictionary: item.id == "K"
        case .conversation: item.id == "i"
        default: false
        }
    }

    // A few uppercase keys fall through to a lowercase command, but others (e.g. N) have
    // their own action. Treat the former as aliases, even in hand-written mappings.
    private static func baseKey(_ key: String) -> String {
        if VimKeyMap.command(for: key) == nil, let fallback = VimKeyMap.lowercaseFallback(for: key) {
            return fallback
        }
        return key
    }

    static func groups(language: AppUILanguage, bindings: ReaderKeyBindings = ReaderKeyBindings()) -> [ShortcutGroup] {
        var groups = language == .english ? englishGroups : chineseGroups
        guard !bindings.mappings.isEmpty else { return groups }
        var aliases: [String: [String]] = [:]
        for (key, target) in bindings.mappings.sorted(by: { $0.key < $1.key }) where target != ReaderKeyBindings.disabled {
            aliases[target, default: []].append(key)
        }
        func strokes(_ key: String) -> [String] {
            var result = bindings.mappings[key] == nil ? [key] : []
            if let mapped = aliases[key] { result += mapped }
            return result
        }
        func keys(_ token: String) -> [String] {
            let count = token.hasPrefix("[num]") ? "[num]" : String(token.prefix(while: \.isNumber))
            if !count.isEmpty, count != token {
                return keys(String(token.dropFirst(count.count))).map { count + $0 }
            }
            guard ReaderKeyBindings.sequenceCommand(for: token) != nil else {
                var result = strokes(token)
                if token.utf8.count == 1 {
                    let shifted = token.uppercased()
                    if shifted != token, let mapped = aliases[shifted], baseKey(shifted) == token { result += mapped }
                }
                return result
            }
            // Show aliases for each stroke without forming their Cartesian product.
            let parts = token.map { strokes(String($0)) }
            var result: [String] = []
            let primary = parts.compactMap(\.first)
            if primary.count == parts.count {
                result.append(primary.joined())
                for (index, alternatives) in parts.enumerated() {
                    for alias in alternatives.dropFirst() {
                        var keys = primary
                        keys[index] = alias
                        result.append(keys.joined())
                    }
                }
            }
            if let mapped = aliases[token] { result += mapped }
            return result
        }
        for index in groups.indices {
            let context = groups[index].id
            groups[index].items = groups[index].items.compactMap { item in
                guard usesReaderBindings(context, item) else { return item }
                var updated = item
                updated.keys = item.keys.flatMap(keys)
                updated.countedMotions = item.countedMotions.flatMap(keys)
                if updated.keys.isEmpty, let motion = updated.countedMotions.first {
                    updated.keys = ["3" + motion]
                }
                return updated.keys.isEmpty ? nil : updated
            }
        }
        return groups
    }

    // Build from the unmodified catalog: choosing a target always invokes its built-in
    // action, even if that key has itself been remapped or disabled.
    private static func makeMappingTargets(_ language: AppUILanguage) -> [SettingChoice] {
        var targets = [SettingChoice(value: ReaderKeyBindings.disabled, title: language.text(.mappingDisable))]
        var seen: Set<String> = []
        func append(_ key: String, _ action: String) {
            targets.append(SettingChoice(value: key, title: "\(key)  ·  \(action)"))
        }
        for group in groups(language: language) {
            for item in group.items where usesReaderBindings(group.id, item) {
                for key in item.keys where key.utf8.count == 1 || ReaderKeyBindings.sequenceCommand(for: key) != nil {
                    guard seen.insert(key).inserted else { continue }
                    let title = mappingAction(key).map(language.text) ?? item.action
                    append(key, title)
                    let shifted = key.uppercased()
                    if shifted != key, baseKey(shifted) == key { append(shifted, title) }
                }
            }
        }
        append("g", language.text(.mappingPrefix))
        return targets
    }

    // Disambiguate actions grouped together in the reference, and shorten long descriptions.
    private static func mappingAction(_ key: String) -> AppText? {
        switch key {
        case "o": .mappingOpen
        case "Z": .quickOpenPDF
        case "[", "H", "gT": .previousTab
        case "]", "L", "gt": .nextTab
        case "j": .mappingScrollDown
        case "k": .mappingScrollUp
        case "h": .mappingScrollLeft
        case "l": .mappingScrollRight
        case "d": .mappingLargeDown
        case "u": .mappingLargeUp
        case "D": .mappingExtraLargeDown
        case "U": .mappingExtraLargeUp
        case "f": .mappingPageDown
        case "b": .mappingPageUp
        case "gg": .mappingFirstPage
        case "G": .mappingLastPage
        case "F": .linkJump
        case "p": .linkPreview
        case "K": .mappingDictionary
        case "n": .mappingNextMatch
        case "N": .mappingPreviousMatch
        case "+", "=": .mappingZoomIn
        case "-": .mappingZoomOut
        case "M": .searchHighlights
        case "gn": .mappingNextHighlight
        case "gN": .mappingPreviousHighlight
        case "s": .wordJump
        case "w": .mappingNextWord
        case "e": .mappingWordEnd
        case "^": .mappingLineStart
        case "$": .mappingLineEnd
        default: nil
        }
    }

    private static func makeGroups(_ language: AppUILanguage) -> [ShortcutGroup] {
        func text(_ english: String, _ chinese: String) -> String {
            language == .english ? english : chinese
        }

        func group(_ id: ShortcutGroup.Context, _ english: String, _ chinese: String,
                   _ image: String, _ items: [ShortcutItem]) -> ShortcutGroup {
            ShortcutGroup(id: id, title: text(english, chinese), systemImage: image, items: items)
        }

        func item(_ keys: [String], _ english: String, _ chinese: String,
                  context: String? = nil, counts: [String] = []) -> ShortcutItem {
            ShortcutItem(keys: keys, action: text(english, chinese), context: context, countedMotions: counts)
        }

        let selection = text("Reader · Selection", "正文 · 已选文字")
        func setting(_ keys: [String], _ action: AppText) -> ShortcutItem {
            ShortcutItem(keys: keys, action: language.text(action), context: nil, countedMotions: [])
        }
        return [
            group(.settings, "Settings", "设置", "gearshape", [
                setting(["Cmd ,"], .shortcutOpenSettings),
                setting(["Cmd F"], .shortcutSearchSettings),
                setting(["Tab", "Shift Tab"], .shortcutFocusControls),
                setting(["↑", "↓"], .shortcutSelectResult),
                setting(["Return"], .shortcutOpenResult),
                setting(["Esc"], .shortcutDismissSearch)
            ]),
            group(.files, "Files and Tabs", "文件与标签页", "doc.on.doc", [
                item(["o"], "Open a PDF using the default open mode", "按默认打开方式打开 PDF", context: text("Reader · No selection", "正文 · 无选区")),
                item(["O"], "Always open PDFs in new tabs", "始终在新标签页打开 PDF"),
                item(["Z"], "Quick Open uses fuzzy search to find PDFs in your home folder. With fzf available, first use checks Documents, Downloads and Desktop. macOS may ask for access. Results open in the default mode.", "快速打开：模糊搜索主目录中的 PDF。若 fzf 可用，首次使用时会检查文稿、下载和桌面文件夹，macOS 可能询问访问权限。结果按默认方式打开。"),
                item(["x"], "Close current tab", "关闭当前标签页"),
                item(["X"], "Restore closed PDF", "恢复已关闭的 PDF"),
                item(["[", "]"], "Switch tabs", "切换标签页"),
                item(["H", "L"], "Switch tabs", "切换标签页"),
                item(["gt", "gT"], "Switch tabs from reader", "从阅读区切换标签页"),
                item(["T"], "Search open tabs", "搜索已打开的标签页"),
                item(["Cmd O"], "Open PDF", "打开 PDF"),
                setting(["Cmd Shift O"], .fileFailureReport),
                item(["Cmd W"], "Close tab", "关闭标签页"),
                item(["Cmd Shift N"], "Edit this PDF’s reading notes", "编辑当前 PDF 的阅读笔记"),
                item(["Cmd Option N"], "Show this PDF’s reading notes", "查看当前 PDF 的阅读笔记"),
                item(["Cmd Shift M"], "Edit the selected highlight’s note", "编辑当前选中高亮的批注"),
                item(["Cmd [", "Cmd ]"], "Switch tabs", "切换标签页")
            ]),
            group(.reading, "Reading", "阅读", "arrow.up.and.down", [
                item(["j", "k"], "Smooth scroll", "平滑滚动"),
                item(["u", "d"], "Large smooth scroll", "大幅平滑滚动"),
                item(["U", "D"], "Extra large smooth scroll", "超大幅平滑滚动"),
                item(["h", "l"], "Horizontal scroll", "横向滚动"),
                item(["f", "b"], "Move exactly one page", "精确翻一页"),
                item(["Space"], "Move forward one page", "向前翻一页"),
                item(["10j", "5f", "3n"], "Repeat a reader motion with a count (up to 1,000)", "按次数执行正文移动（最多 1,000 次）",
                     counts: ["j", "k", "u", "d", "U", "D", "h", "l", "f", "b", "Space", "n", "N"]),
                item(["gg", "G", "[num]G", "[num]gg"], "Jump to first, last, or numbered page", "跳到首页、末页或指定页"),
                item(["F"], "Type a visible PDF link’s label to follow it", "输入可见 PDF 链接的标签以打开"),
                item(["p"], "Type a visible internal link’s label to preview its target", "输入可见内部链接的标签以预览目标"),
                item(["Ctrl O", "Ctrl I"], "Jump backward or forward", "向后或向前跳转")
            ]),
            ShortcutGroup(id: .picker, title: language.text(.pickerCommands), systemImage: "list.bullet", items: [
                setting(["↑", "↓", "Ctrl K", "Ctrl J", "Ctrl P", "Ctrl N"], .pickerMove),
                setting(["Return"], .pickerConfirm),
                setting(["Esc"], .pickerCancel),
                setting(["Cmd 0", "Cmd 1", "Cmd 2", "Cmd 3", "Cmd 4", "Cmd 5"], .pickerColor),
                setting(["Cmd Shift E"], .exportHighlights)
            ]),
            group(.dictionary, "Local Dictionary", "本地词典", "character.book.closed", [
                item(["K"], "Look up the selected word or use word hints if nothing is selected", "查询选中的单词；未选中时进入选词模式"),
                item(["p"], "Play the headword recording in the selected accent", "按当前口音播放词头录音"),
                item(["j", "k"], "Scroll dictionary entry", "滚动词典内容"),
                item(["h", "l"], "Scroll dictionary horizontally", "左右滚动词典内容"),
                item(["d", "u"], "Scroll half a dictionary viewport", "滚动半个词典视口"),
                item(["f", "b", "Space"], "Scroll a dictionary viewport", "滚动一个词典视口"),
                item(["gg", "G"], "Go to the top or bottom of the entry", "移到词条顶部或底部"),
                item(["Cmd ["], "Return to the previous dictionary entry", "返回上一词条"),
                item(["Esc"], "Close dictionary", "关闭词典")
            ]),
            group(.preview, "Link Preview", "链接预览", "rectangle.on.rectangle", [
                item(["j", "k"], "Scroll focused preview", "滚动获得焦点的预览"),
                item(["h", "l"], "Scroll preview horizontally", "横向滚动预览"),
                item(["d", "u", "f", "b"], "Scroll preview in larger steps", "大幅滚动预览"),
                item(["=", "+", "-"], "Zoom preview", "缩放预览"),
                item(["p", "Enter"], "Close preview and jump to the target", "关闭预览并跳转到目标位置"),
                item(["x"], "Close focused preview and focus reader", "关闭获得焦点的预览并回到正文"),
                item(["Esc"], "Close preview and keep your reading position", "关闭预览并保留正文位置")
            ]),
            group(.search, "Search", "搜索", "magnifyingglass", [
                item(["/"], "Start search", "开始搜索"),
                item(["*"], "Search selected text", "搜索选中文字"),
                item(["Enter"], "Commit search query", "确认搜索词"),
                item(["Esc"], "Cancel search or clear search state", "取消搜索或清除搜索状态"),
                item(["n", "N"], "Jump to next or previous match", "跳到下一个或上一个匹配项"),
                item(["v"], "Turn active match into text selection", "把当前匹配项变成文本选择"),
                item(["y"], "Copy active match when available", "复制当前匹配项")
            ]),
            group(.view, "View", "视图", "rectangle.expand.vertical", [
                item(["=", "+", "-"], "Smooth zoom", "平滑缩放"),
                item(["z"], "Fit width", "适合宽度"),
                item(["0"], "Fit page", "适合整页"),
                item(["t"], "Show or hide contents", "显示或隐藏目录"),
                item(["Tab"], "Tap to focus Contents, opening it if hidden", "短按切换到目录，目录隐藏时先打开", context: text("Reader", "正文")),
                item(["Hold Tab"], "Open the gallery from the reader or Contents", "从正文或目录打开画廊")
            ]),
            group(.gallery, "Page Gallery", "沉浸画廊", "square.grid.3x3", [
                item(["Hold Tab"], "Keep Tab held: h/l move one page, k/j move three. Esc cancels.", "保持长按 Tab，h/l 移动一页，k/j 移动三页，Esc 取消。"),
                item(["h", "l"], "Move to previous or next page", "移动到上一页或下一页"),
                item(["k", "j"], "Move backward or forward three pages", "向前或向后移动三页"),
                item(["Release Tab"], "Commit selected page and focus reader", "确认选中页并聚焦正文"),
                item(["Esc"], "Cancel gallery; restore original position and focus", "取消画廊，恢复原阅读位置和焦点")
            ]),
            group(.highlights, "Highlights and AI", "高亮与 AI", "highlighter", [
                item(["m"], "Highlight selection", "高亮选中文本", context: selection),
                item(["y"], "Copy selected text", "复制选中文本", context: selection),
                item(["c"], "Cycle highlight color", "切换高亮颜色"),
                item(["d"], "Delete highlight under selection", "删除选中位置下的高亮", context: selection),
                setting(["Cmd Z"], .undoAnnotation),
                setting(["Cmd Shift Z"], .redoAnnotation),
                setting(["M"], .searchHighlights),
                item(["gn", "gN"], "Select next or previous highlight", "选中下一条或上一条高亮"),
                item(["a"], "Explain selected text or highlight", "解释选中文本或高亮"),
                item(["A"], "Search AI explanations", "搜索 AI 解释历史"),
                item(["i"], "Chat with AI about selection", "围绕选中文本进行 AI 对话", context: selection),
                item(["I"], "Search AI conversations", "搜索 AI 对话历史")
            ]),
            group(.explanation, "AI Explanation", "AI 解释", "sparkles", [
                item(["j", "k"], "Scroll explanation", "滚动解释内容"),
                item(["m"], "Save explained text as highlight", "把解释文本保存为高亮"),
                item(["c"], "Cycle highlight color", "切换高亮颜色"),
                item(["Esc"], "Dismiss explanation", "关闭解释")
            ]),
            group(.conversation, "AI Conversation", "AI 对话", "bubble.left.and.bubble.right", [
                item(["i"], "Open conversation for selection", "为选中文本打开对话"),
                item(["Enter"], "Send message", "发送消息"),
                item(["Shift Enter"], "Insert newline", "换行"),
                item(["Esc"], "Close conversation", "关闭对话")
            ]),
            group(.selection, "Text Selection", "文本选择", "selection.pin.in.out", [
                item(["s"], "Type a visible word prefix, then its label to select", "输入可见单词的开头，再按标签选中"),
                item(["o"], "Switch the selection endpoint being adjusted", "切换正在调整的选区端点", context: selection),
                item(["gv"], "Restore the last text selection", "恢复上次文本选区"),
                setting(["viw"], .selectInnerWord),
                setting(["vip"], .selectInnerParagraph),
                ShortcutItem(keys: ["{"], action: language.text(.previousParagraph), context: nil, countedMotions: ["{"]),
                ShortcutItem(keys: ["}"], action: language.text(.nextParagraph), context: nil, countedMotions: ["}"]),
                item(["h", "j", "k", "l"], "Move selection endpoint", "移动选择端点"),
                item(["w", "b", "e"], "Move by word", "按单词移动"),
                item(["^", "$"], "Move to first text / end of visual line", "移到视觉行首个文字／行尾"),
                item(["3w", "3j"], "Repeat a selection motion with a count", "按次数调整选区", counts: ["h", "j", "k", "l", "w", "b", "e", "^", "$"]),
                item(["Esc"], "Clear text selection", "清除文本选择")
            ]),
            group(.contents, "Contents", "目录", "list.bullet.indent", [
                item(["j", "k", "[num]j", "[num]k"], "Move outline selection", "移动目录选择"),
                item(["h", "←", "[num]h"], "Close containing folds (same as zc)", "折叠所选路径（等同 zc）"),
                item(["l", "→", "[num]l"], "Open a closed fold; otherwise select next row", "展开收起的一层，否则移动到下一行"),
                item(["gg", "G", "[num]G", "[num]gg"], "Select first, last, or numbered row", "选择首行、末行或指定行"),
                item(["d", "u"], "Move half a viewport", "移动半个可见区域"),
                item(["D", "U", "f", "b", "Space"], "Move a full viewport", "移动一个可见区域"),
                item(["zo", "zc", "[num]zo", "[num]zc"], "Open or close folds at selection", "展开或折叠所选位置的指定层数"),
                item(["zr", "zm", "[num]zr", "[num]zm"], "Increase or decrease global fold level", "增加或减少全局折叠级别"),
                item(["zO"], "Open first closed fold at selection and all its descendants", "展开所选路径上首个收起分支及其全部子项"),
                item(["zC"], "Close all folds containing selection", "折叠包含所选位置的全部层级"),
                item(["zR", "zM"], "Open or close all folds", "展开或折叠全部目录"),
                item(["Option →", "Option ←"], "Expand or collapse entire branch (leaf: parent)", "展开或折叠整个分支（叶子条目作用于父项）"),
                item(["Option Shift →", "Option Shift ←"], "Expand or collapse all branches", "展开或折叠全部分支"),
                item(["Enter"], "Jump to selected item and focus reader", "跳到选中的条目并聚焦正文"),
                item(["Tab"], "Tap to focus the reader, keeping Contents open", "短按聚焦正文，保留目录显示"),
                item(["Esc"], "Clear pending input; otherwise focus reader", "清除待完成输入，否则聚焦正文"),
                item(["t"], "Hide contents and focus reader", "隐藏目录并聚焦正文"),
                item(["H", "L", "[", "]"], "Switch files from contents", "从目录切换文件")
            ])
        ]
    }
}
