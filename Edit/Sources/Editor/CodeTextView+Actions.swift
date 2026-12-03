import AppKit

/// Text, Edit, Go and Markup menu commands. They live on the text view so they work in
/// every editor, the Scratchpad, and split panes alike.
extension CodeTextView {
    // MARK: - Helpers

    var ns: NSString { string as NSString }

    /// Range of whole lines touched by the selection.
    func selectedLinesRange() -> NSRange {
        var sel = selectedRange()
        let s = ns
        if sel.length > 0 && NSMaxRange(sel) <= s.length && s.character(at: NSMaxRange(sel) - 1) == 10 {
            sel.length -= 1
        }
        return s.lineRange(for: sel)
    }

    /// Applies a line transform to the selected lines (or the current line).
    func transformLines(wholeDocumentIfNoSelection: Bool = false, _ f: ([String]) -> [String]) {
        guard isEditable else { NSSound.beep(); return }
        let range = (wholeDocumentIfNoSelection && selectedRange().length == 0)
            ? NSRange(location: 0, length: ns.length)
            : selectedLinesRange()
        var text = ns.substring(with: range)
        let trailingNewline = text.hasSuffix("\n")
        if trailingNewline { text.removeLast() }
        var out = f(text.components(separatedBy: "\n")).joined(separator: "\n")
        if trailingNewline { out += "\n" }
        if out == ns.substring(with: range) { return }
        replaceText(in: range, with: out)
        if trailingNewline {
            let r = selectedRange()
            setSelectedRange(NSRange(location: r.location, length: max(0, r.length - 1)))
        }
    }

    /// Applies a transform to the selection (or the whole document if nothing is selected).
    func transformSelection(_ f: (String) -> String?) {
        guard isEditable else { NSSound.beep(); return }
        let sel = selectedRange()
        let range = sel.length == 0 ? NSRange(location: 0, length: ns.length) : sel
        let text = ns.substring(with: range)
        guard let out = f(text) else { NSSound.beep(); return }
        if out == text { return }
        replaceText(in: range, with: out, select: sel.length > 0)
        if sel.length == 0 { setSelectedRange(NSRange(location: min(sel.location, ns.length), length: 0)) }
    }

    // MARK: - Case

    @objc func changeCaseUpper(_ sender: Any?) { transformSelection { $0.uppercased() } }
    @objc func changeCaseLower(_ sender: Any?) { transformSelection { $0.lowercased() } }
    @objc func changeCaseTitle(_ sender: Any?) { transformSelection { TextTransforms.titleCase($0) } }
    @objc func changeCaseSentence(_ sender: Any?) { transformSelection { TextTransforms.sentenceCase($0) } }
    @objc func changeCaseToggle(_ sender: Any?) { transformSelection { TextTransforms.toggleCase($0) } }

    // MARK: - Indentation & comments

    @objc func shiftLeft(_ sender: Any?) { transformLines { TextTransforms.shiftLeft($0, tabWidth: tabWidth) } }
    @objc func shiftRight(_ sender: Any?) { transformLines { TextTransforms.shiftRight($0, unit: indentUnit) } }

    @objc func toggleComment(_ sender: Any?) {
        if let lc = language.lineComments.first {
            transformLines { lines in
                let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard !nonBlank.isEmpty else { return lines }
                let allCommented = nonBlank.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(lc) }
                if allCommented {
                    return lines.map { line in
                        let lead = TextUtils.leadingWhitespace(line)
                        var rest = String(line.dropFirst(lead.count))
                        guard rest.hasPrefix(lc) else { return line }
                        rest.removeFirst(lc.count)
                        if rest.hasPrefix(" ") { rest.removeFirst() }
                        return lead + rest
                    }
                }
                let minIndent = nonBlank.map { TextUtils.leadingWhitespace($0).count }.min() ?? 0
                return lines.map { line in
                    if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                    let idx = line.index(line.startIndex, offsetBy: minIndent)
                    return String(line[..<idx]) + lc + " " + String(line[idx...])
                }
            }
        } else if let (open, close) = language.blockComment ?? (language.style == .markup || language.style == .markdown ? ("<!--", "-->") : nil) {
            let sel = selectedRange().length > 0 ? selectedRange() : selectedLinesRange()
            var text = ns.substring(with: sel)
            var trailing = ""
            if text.hasSuffix("\n") { text.removeLast(); trailing = "\n" }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let out: String
            if trimmed.hasPrefix(open) && trimmed.hasSuffix(close) {
                var inner = String(trimmed.dropFirst(open.count).dropLast(close.count))
                if inner.hasPrefix(" ") { inner.removeFirst() }
                if inner.hasSuffix(" ") { inner.removeLast() }
                out = TextUtils.leadingWhitespace(text) + inner
            } else {
                out = open + " " + text + " " + close
            }
            replaceText(in: sel, with: out + trailing)
        } else {
            NSSound.beep()
        }
    }

    // MARK: - Wrapping

    @objc func hardWrap(_ sender: Any?) {
        Prompt.text(title: "Hard Wrap", message: "Wrap the selected paragraphs (or the whole document) at column:",
                    defaultValue: "\(pageGuideColumn)", ok: "Wrap", window: window) { [weak self] v in
            guard let self = self, let col = Int(v.trimmingCharacters(in: .whitespaces)), col > 4 else { NSSound.beep(); return }
            self.transformLines(wholeDocumentIfNoSelection: true) {
                TextTransforms.hardWrap($0.joined(separator: "\n"), column: col).components(separatedBy: "\n")
            }
        }
    }

    @objc func removeLineBreaks(_ sender: Any?) {
        transformLines(wholeDocumentIfNoSelection: true) {
            TextTransforms.unwrap($0.joined(separator: "\n")).components(separatedBy: "\n")
        }
    }

    @objc func joinLines(_ sender: Any?) {
        if selectedRange().length == 0 {
            // Join the current line with the next one.
            let lr = ns.lineRange(for: NSRange(location: selectedRange().location, length: 0))
            guard NSMaxRange(lr) < ns.length else { NSSound.beep(); return }
            let next = ns.lineRange(for: NSRange(location: NSMaxRange(lr), length: 0))
            let combined = NSRange(location: lr.location, length: NSMaxRange(next) - lr.location)
            var lines = ns.substring(with: combined).components(separatedBy: "\n")
            let hadNL = lines.last == ""
            if hadNL { lines.removeLast() }
            let joined = TextTransforms.joinLines(lines)[0] + (hadNL ? "\n" : "")
            replaceText(in: combined, with: joined, select: false)
            setSelectedRange(NSRange(location: lr.location + (lines[0] as NSString).length, length: 0))
        } else {
            transformLines { TextTransforms.joinLines($0) }
        }
    }

    // MARK: - Lines

    @objc func sortLinesAscending(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.sort($0, .ascending) } }
    @objc func sortLinesDescending(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.sort($0, .descending) } }
    @objc func sortLinesCaseInsensitive(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.sort($0, .caseInsensitive) } }
    @objc func sortLinesNumeric(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.sort($0, .numeric) } }
    @objc func sortLinesByLength(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.sort($0, .length) } }
    @objc func reverseLines(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { $0.reversed() } }
    @objc func shuffleLines(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { $0.shuffled() } }
    @objc func removeDuplicateLines(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.removeDuplicates($0) } }
    @objc func keepDuplicateLinesOnly(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.keepDuplicatesOnly($0) } }
    @objc func deleteBlankLines(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.deleteBlank($0) } }
    @objc func stripTrailingWhitespace(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.stripTrailing($0) } }
    @objc func addLineNumbers(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.addLineNumbers($0) } }
    @objc func removeLineNumbers(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.removeLineNumbers($0) } }
    @objc func entab(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.entab($0, tabWidth: tabWidth) } }
    @objc func detab(_ sender: Any?) { transformLines(wholeDocumentIfNoSelection: true) { TextTransforms.detab($0, tabWidth: tabWidth) } }

    @objc func prefixSuffixLines(_ sender: Any?) {
        Prompt.form(title: "Prefix/Suffix Lines", message: "Add text to the start and end of each selected line (or every line).",
                    fields: [("Prefix:", ""), ("Suffix:", "")], ok: "Apply", window: window) { [weak self] v in
            self?.transformLines(wholeDocumentIfNoSelection: true) { lines in lines.map { v[0] + $0 + v[1] } }
        }
    }

    @objc func processLinesContaining(_ sender: Any?) {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Delete matching lines", "Keep only matching lines", "Copy matching lines to new document"])
        let grep = NSButton(checkboxWithTitle: "Use grep (regular expression)", target: nil, action: nil)
        let caseBox = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
        let extra = NSStackView(views: [popup, grep, caseBox])
        extra.orientation = .vertical
        extra.alignment = .leading
        Prompt.form(title: "Process Lines Containing", message: "Find lines containing:",
                    fields: [("", "")], extra: extra, ok: "Process", window: window) { [weak self] v in
            guard let self = self, !v[0].isEmpty else { return }
            let pattern = grep.state == .on ? v[0] : NSRegularExpression.escapedPattern(for: v[0])
            guard let re = try? NSRegularExpression(pattern: pattern, options: caseBox.state == .on ? [] : [.caseInsensitive]) else {
                NSSound.beep(); return
            }
            let matches: (String) -> Bool = { re.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil }
            switch popup.indexOfSelectedItem {
            case 0: self.transformLines(wholeDocumentIfNoSelection: true) { $0.filter { !matches($0) } }
            case 1: self.transformLines(wholeDocumentIfNoSelection: true) { $0.filter(matches) }
            default:
                let lines = self.string.components(separatedBy: "\n").filter(matches)
                (NSDocumentController.shared as? DocumentController)?.newDocument(text: lines.joined(separator: "\n") + "\n")
            }
        }
    }

    // MARK: - Characters

    @objc func zapGremlins(_ sender: Any?) { transformSelection { TextTransforms.zapGremlins($0) } }
    @objc func convertToASCII(_ sender: Any?) { transformSelection { TextTransforms.toASCII($0) } }
    @objc func straightenQuotes(_ sender: Any?) { transformSelection { TextTransforms.straightenQuotes($0) } }
    @objc func educateQuotes(_ sender: Any?) { transformSelection { TextTransforms.educateQuotes($0) } }
    @objc func rot13(_ sender: Any?) { transformSelection { TextTransforms.rot13($0) } }
    @objc func urlEscape(_ sender: Any?) { transformSelection { TextTransforms.urlEscape($0) } }
    @objc func urlUnescape(_ sender: Any?) { transformSelection { TextTransforms.urlUnescape($0) } }
    @objc func htmlEscape(_ sender: Any?) { transformSelection { TextTransforms.htmlEscape($0) } }
    @objc func htmlUnescape(_ sender: Any?) { transformSelection { TextTransforms.htmlUnescape($0) } }
    @objc func base64Encode(_ sender: Any?) { transformSelection { TextTransforms.base64Encode($0) } }
    @objc func base64Decode(_ sender: Any?) { transformSelection { TextTransforms.base64Decode($0) } }
    @objc func reformatJSON(_ sender: Any?) {
        transformSelection { [indentUnit] in TextTransforms.reformatJSON($0, indent: indentUnit, minify: false) }
    }
    @objc func minifyJSON(_ sender: Any?) { transformSelection { TextTransforms.reformatJSON($0, indent: "", minify: true) } }

    // MARK: - Edit menu extras

    @objc func duplicateLine(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length > 0 {
            let text = ns.substring(with: sel)
            replaceText(in: NSRange(location: NSMaxRange(sel), length: 0), with: text, select: true)
            return
        }
        let lr = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let text = ns.substring(with: lr)
        let insert = text.hasSuffix("\n") ? text : "\n" + text
        let at = text.hasSuffix("\n") ? lr.location : NSMaxRange(lr)
        replaceText(in: NSRange(location: at, length: 0), with: insert, select: false)
        setSelectedRange(NSRange(location: sel.location + (text as NSString).length + (text.hasSuffix("\n") ? 0 : 1), length: 0))
    }

    @objc func deleteLine(_ sender: Any?) {
        let r = selectedLinesRange()
        replaceText(in: r, with: "", select: false)
    }

    @objc func moveLineUp(_ sender: Any?) {
        let r = selectedLinesRange()
        guard r.location > 0 else { NSSound.beep(); return }
        let prev = ns.lineRange(for: NSRange(location: r.location - 1, length: 0))
        var a = ns.substring(with: r)
        var b = ns.substring(with: prev)
        if !a.hasSuffix("\n") { a += "\n"; b = String(b.dropLast()) }
        replaceText(in: NSRange(location: prev.location, length: prev.length + r.length), with: a + b, select: false)
        setSelectedRange(NSRange(location: prev.location, length: max(0, (a as NSString).length - 1)))
    }

    @objc func moveLineDown(_ sender: Any?) {
        let r = selectedLinesRange()
        guard NSMaxRange(r) < ns.length else { NSSound.beep(); return }
        let next = ns.lineRange(for: NSRange(location: NSMaxRange(r), length: 0))
        var a = ns.substring(with: r)
        var b = ns.substring(with: next)
        if !b.hasSuffix("\n") { b += "\n"; a = String(a.dropLast()) }
        replaceText(in: NSRange(location: r.location, length: r.length + next.length), with: b + a, select: false)
        let aLen = (a as NSString).length
        setSelectedRange(NSRange(location: r.location + (b as NSString).length, length: max(0, a.hasSuffix("\n") ? aLen - 1 : aLen)))
    }

    @objc func insertDateTime(_ sender: Any?) {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        insertText(f.string(from: Date()), replacementRange: selectedRange())
    }

    @objc func insertISODate(_ sender: Any?) {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        insertText(f.string(from: Date()), replacementRange: selectedRange())
    }

    @objc func textStatistics(_ sender: Any?) {
        func stats(_ s: String) -> (chars: Int, words: Int, lines: Int) {
            var words = 0
            (s as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (s as NSString).length), options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
            let lines = s.isEmpty ? 0 : s.components(separatedBy: "\n").count
            return (s.count, words, lines)
        }
        let all = stats(string)
        var msg = "Characters: \(all.chars)\nWords: \(all.words)\nLines: \(all.lines)\nBytes (UTF-8): \(string.utf8.count)"
        let sel = selectedRange()
        if sel.length > 0 {
            let s = stats(ns.substring(with: sel))
            msg += "\n\nSelection\nCharacters: \(s.chars)\nWords: \(s.words)\nLines: \(s.lines)"
        }
        Prompt.info("Text Statistics", msg, window: window)
    }

    // MARK: - Go

    @objc func goToLine(_ sender: Any?) {
        Prompt.text(title: "Go to Line", message: "Enter a line number (or line:column):", ok: "Go", window: window) { [weak self] v in
            guard let self = self else { return }
            let parts = v.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let line = parts.first, line > 0 else { NSSound.beep(); return }
            self.revealLine(line, column: parts.count > 1 ? parts[1] : nil, selectLine: parts.count < 2)
        }
    }

    func revealLine(_ line: Int, column: Int? = nil, selectLine: Bool = true) {
        let s = ns
        var start = 0
        var n = 1
        while n < line && start < s.length {
            let r = s.lineRange(for: NSRange(location: start, length: 0))
            start = NSMaxRange(r)
            n += 1
        }
        var range = s.lineRange(for: NSRange(location: min(start, s.length), length: 0))
        if let col = column {
            range = NSRange(location: min(range.location + max(0, col - 1), NSMaxRange(range)), length: 0)
        } else if !selectLine {
            range.length = 0
        }
        setSelectedRange(range)
        scrollRangeToVisibleCentered(range)
        window?.makeFirstResponder(self)
    }

    func scrollRangeToVisibleCentered(_ range: NSRange) {
        guard let lm = layoutManager, let tc = textContainer, let sv = enclosingScrollView else {
            scrollRangeToVisible(range); return
        }
        let gr = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        lm.ensureLayout(forGlyphRange: NSRange(location: 0, length: NSMaxRange(gr)))
        let rect = lm.boundingRect(forGlyphRange: gr, in: tc)
        let visible = sv.contentView.bounds
        if !visible.insetBy(dx: 0, dy: 30).contains(NSPoint(x: visible.minX + 1, y: rect.midY + textContainerOrigin.y)) {
            let y = max(0, rect.midY + textContainerOrigin.y - visible.height / 2)
            sv.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
            sv.reflectScrolledClipView(sv.contentView)
        }
        scrollRangeToVisible(range)
    }

    @objc func balance(_ sender: Any?) {
        let s = ns
        let sel = selectedRange()
        guard s.length > 0 else { NSSound.beep(); return }
        var from = sel.location - 1
        if sel.location > 0, NSMaxRange(sel) < s.length,
           let close = TextUtils.openers[s.character(at: sel.location - 1)], s.character(at: NSMaxRange(sel)) == close {
            from = sel.location - 2
        }
        guard from >= 0, let open = TextUtils.findUnmatchedOpen(s, from: from),
              let close = TextUtils.findMatchingClose(s, openIndex: open) else { NSSound.beep(); return }
        setSelectedRange(NSRange(location: open + 1, length: close - open - 1))
        scrollRangeToVisible(selectedRange())
    }

    // MARK: - Markup

    private var isMarkdown: Bool { language.style == .markdown }

    func wrapSelection(prefix: String, suffix: String, placeholder: String = "") {
        let sel = selectedRange()
        let inner = sel.length > 0 ? ns.substring(with: sel) : placeholder
        replaceText(in: sel, with: prefix + inner + suffix, select: false)
        setSelectedRange(NSRange(location: sel.location + (prefix as NSString).length, length: (inner as NSString).length))
    }

    @objc func markupBold(_ sender: Any?) { isMarkdown ? wrapSelection(prefix: "**", suffix: "**") : wrapSelection(prefix: "<strong>", suffix: "</strong>") }
    @objc func markupItalic(_ sender: Any?) { isMarkdown ? wrapSelection(prefix: "*", suffix: "*") : wrapSelection(prefix: "<em>", suffix: "</em>") }
    @objc func markupCode(_ sender: Any?) { isMarkdown ? wrapSelection(prefix: "`", suffix: "`") : wrapSelection(prefix: "<code>", suffix: "</code>") }
    @objc func markupParagraph(_ sender: Any?) { wrapSelection(prefix: "<p>", suffix: "</p>") }
    @objc func markupListItem(_ sender: Any?) { isMarkdown ? transformLines { $0.map { "- " + $0 } } : wrapSelection(prefix: "<li>", suffix: "</li>") }
    @objc func markupBlockquote(_ sender: Any?) { isMarkdown ? transformLines { $0.map { "> " + $0 } } : wrapSelection(prefix: "<blockquote>", suffix: "</blockquote>") }

    @objc func markupHeading(_ sender: Any?) {
        let level = max(1, min(6, (sender as? NSMenuItem)?.tag ?? 1))
        if isMarkdown {
            transformLines { $0.map { line in
                let stripped = line.drop(while: { $0 == "#" || $0 == " " })
                return String(repeating: "#", count: level) + " " + stripped
            } }
        } else {
            wrapSelection(prefix: "<h\(level)>", suffix: "</h\(level)>")
        }
    }

    @objc func markupLink(_ sender: Any?) {
        Prompt.text(title: "Insert Link", message: "URL:", defaultValue: "https://", ok: "Insert", window: window) { [weak self] url in
            guard let self = self else { return }
            if self.isMarkdown {
                self.wrapSelection(prefix: "[", suffix: "](\(url))", placeholder: "link text")
            } else {
                self.wrapSelection(prefix: "<a href=\"\(url)\">", suffix: "</a>", placeholder: "link text")
            }
        }
    }

    @objc func markupWrapInTag(_ sender: Any?) {
        Prompt.text(title: "Wrap in Tag", message: "Tag (with optional attributes), e.g. div class=\"note\":", defaultValue: "span", ok: "Wrap", window: window) { [weak self] tag in
            let t = tag.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            guard !t.isEmpty, let name = t.split(separator: " ").first else { return }
            self?.wrapSelection(prefix: "<\(t)>", suffix: "</\(name)>")
        }
    }

    @objc func closeCurrentTag(_ sender: Any?) {
        let caret = selectedRange().location
        let before = ns.substring(to: caret)
        let voids: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
        guard let re = try? NSRegularExpression(pattern: #"<(/?)([A-Za-z][\w:.-]*)[^<>]*?(/?)>"#) else { return }
        var stack: [String] = []
        for m in re.matches(in: before, range: NSRange(location: 0, length: (before as NSString).length)) {
            let b = before as NSString
            let closing = m.range(at: 1).length > 0
            let name = b.substring(with: m.range(at: 2))
            let selfClosing = m.range(at: 3).length > 0
            if closing {
                if let idx = stack.lastIndex(where: { $0.lowercased() == name.lowercased() }) { stack.removeSubrange(idx...) }
            } else if !selfClosing && !voids.contains(name.lowercased()) {
                stack.append(name)
            }
        }
        guard let top = stack.last else { NSSound.beep(); return }
        insertText("</\(top)>", replacementRange: selectedRange())
    }

    // MARK: - Validation

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editingActions: Set<Selector> = [
            #selector(changeCaseUpper(_:)), #selector(changeCaseLower(_:)), #selector(changeCaseTitle(_:)),
            #selector(shiftLeft(_:)), #selector(shiftRight(_:)), #selector(toggleComment(_:)), #selector(hardWrap(_:)),
            #selector(sortLinesAscending(_:)), #selector(zapGremlins(_:)), #selector(duplicateLine(_:)),
            #selector(deleteLine(_:)), #selector(moveLineUp(_:)), #selector(moveLineDown(_:)),
        ]
        if let a = item.action, editingActions.contains(a) { return isEditable }
        if item.action == #selector(toggleComment(_:)) {
            return isEditable
        }
        return super.validateMenuItem(item)
    }
}
