import AppKit

enum TextUtils {
    static let openers: [unichar: unichar] = [40: 41, 91: 93, 123: 125]
    static let closers: [unichar: unichar] = [41: 40, 93: 91, 125: 123]

    static func findUnmatchedOpen(_ ns: NSString, from index: Int) -> Int? {
        var depth: [unichar: Int] = [41: 0, 93: 0, 125: 0]
        var i = min(index, ns.length - 1)
        var steps = 0
        while i >= 0 && steps < 2_000_000 {
            let c = ns.character(at: i)
            if closers[c] != nil {
                depth[c, default: 0] += 1
            } else if let close = openers[c] {
                if depth[close, default: 0] > 0 { depth[close]! -= 1 } else { return i }
            }
            i -= 1
            steps += 1
        }
        return nil
    }

    static func findMatchingClose(_ ns: NSString, openIndex: Int) -> Int? {
        guard openIndex < ns.length, let close = openers[ns.character(at: openIndex)] else { return nil }
        let open = ns.character(at: openIndex)
        var d = 0
        var i = openIndex + 1
        while i < ns.length {
            let c = ns.character(at: i)
            if c == open { d += 1 } else if c == close {
                if d == 0 { return i }
                d -= 1
            }
            i += 1
        }
        return nil
    }

    static func findMatchingOpen(_ ns: NSString, closeIndex: Int) -> Int? {
        guard closeIndex >= 0, closeIndex < ns.length, let open = closers[ns.character(at: closeIndex)] else { return nil }
        let close = ns.character(at: closeIndex)
        var d = 0
        var i = closeIndex - 1
        var steps = 0
        while i >= 0 && steps < 1_000_000 {
            let c = ns.character(at: i)
            if c == close { d += 1 } else if c == open {
                if d == 0 { return i }
                d -= 1
            }
            i -= 1
            steps += 1
        }
        return nil
    }

    static func leadingWhitespace(_ s: String) -> String {
        String(s.prefix(while: { $0 == " " || $0 == "\t" }))
    }
}

@MainActor
final class CodeTextView: NSTextView {
    var language: Language = .plainText
    var theme: Theme = .classic
    var highlightCurrentLine = true { didSet { needsDisplay = true } }
    var showPageGuide = false { didSet { needsDisplay = true } }
    var pageGuideColumn = 80
    var tabWidth = 4
    var insertSpacesForTab = false
    var autoIndent = true
    var autoPair = false
    var balanceWhileTyping = true

    var indentUnit: String { insertSpacesForTab ? String(repeating: " ", count: tabWidth) : "\t" }

    func configureCommon() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        usesFontPanel = false
        allowsDocumentBackgroundColorChange = false
        usesAdaptiveColorMappingForDarkAppearance = false
        textContainerInset = NSSize(width: 4, height: 4)
        drawsBackground = true
    }

    func applyTheme(_ t: Theme) {
        theme = t
        backgroundColor = t.background
        insertionPointColor = t.text
        selectedTextAttributes = [.backgroundColor: t.selection]
        needsDisplay = true
    }

    var charWidth: CGFloat {
        (" " as NSString).size(withAttributes: [.font: font ?? Preferences.shared.font]).width
    }

    // MARK: - Drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let lm = layoutManager, let tc = textContainer else { return }
        if highlightCurrentLine {
            let sel = selectedRange()
            let ns = string as NSString
            if sel.location <= ns.length {
                var lineRect: NSRect
                if sel.location == ns.length && (ns.length == 0 || ns.character(at: ns.length - 1) == 10) {
                    lineRect = lm.extraLineFragmentRect
                } else {
                    let lr = ns.lineRange(for: NSRange(location: sel.location, length: 0))
                    let gr = lm.glyphRange(forCharacterRange: NSRange(location: lr.location, length: max(0, lr.length)), actualCharacterRange: nil)
                    lineRect = lm.boundingRect(forGlyphRange: gr.length > 0 ? gr : NSRange(location: gr.location, length: 0), in: tc)
                    if gr.length == 0, gr.location < lm.numberOfGlyphs {
                        lineRect = lm.lineFragmentRect(forGlyphAt: gr.location, effectiveRange: nil)
                    }
                }
                if !lineRect.isEmpty || lineRect.height > 0 {
                    let r = NSRect(x: 0, y: lineRect.minY + textContainerOrigin.y, width: bounds.width, height: lineRect.height)
                    if r.intersects(rect) {
                        theme.currentLine.setFill()
                        r.fill()
                    }
                }
            }
        }
        if showPageGuide {
            let x = textContainerOrigin.x + tc.lineFragmentPadding + charWidth * CGFloat(pageGuideColumn)
            theme.pageGuide.setFill()
            NSRect(x: floor(x), y: rect.minY, width: 1, height: rect.height).fill()
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if highlightCurrentLine { setNeedsDisplay(visibleRect) }
    }

    // MARK: - Editing helpers

    /// Undoable replacement of a range of text.
    func replaceText(in range: NSRange, with s: String, select: Bool = true) {
        guard let storage = textStorage else { return }
        let range = NSRange(location: min(range.location, storage.length),
                            length: min(range.length, storage.length - min(range.location, storage.length)))
        guard shouldChangeText(in: range, replacementString: s) else { return }
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: NSAttributedString(string: s, attributes: typingAttributes))
        storage.endEditing()
        didChangeText()
        if select {
            setSelectedRange(NSRange(location: range.location, length: (s as NSString).length))
        } else {
            setSelectedRange(NSRange(location: range.location + (s as NSString).length, length: 0))
        }
    }

    // MARK: - Typing behavior

    override func insertNewline(_ sender: Any?) {
        guard autoIndent, !hasMarkedText() else { super.insertNewline(sender); return }
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let lineToCaret = ns.substring(with: NSRange(location: lineRange.location, length: sel.location - lineRange.location))
        let indent = TextUtils.leadingWhitespace(lineToCaret)
        var extra = ""
        let trimmed = lineToCaret.trimmingCharacters(in: .whitespaces)
        if let last = trimmed.last, "{[(".contains(last) || (language.indentAfterColon && last == ":") {
            extra = indentUnit
        }
        let nextChar: unichar = NSMaxRange(sel) < ns.length ? ns.character(at: NSMaxRange(sel)) : 0
        if !extra.isEmpty, let last = trimmed.last.map({ String($0).utf16.first! }), TextUtils.openers[last] == nextChar {
            let insert = "\n" + indent + extra + "\n" + indent
            insertText(insert, replacementRange: sel)
            setSelectedRange(NSRange(location: sel.location + 1 + (indent + extra).utf16.count, length: 0))
            return
        }
        insertText("\n" + indent + extra, replacementRange: sel)
    }

    override func insertTab(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length > 0 && ns.substring(with: sel).contains("\n") {
            shiftRight(sender)
            return
        }
        if insertSpacesForTab {
            let lineStart = ns.lineRange(for: NSRange(location: sel.location, length: 0)).location
            let col = visualColumn(ns: ns, lineStart: lineStart, index: sel.location)
            let n = tabWidth - (col % tabWidth)
            insertText(String(repeating: " ", count: n), replacementRange: sel)
            return
        }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        shiftLeft(sender)
    }

    func visualColumn(ns: NSString, lineStart: Int, index: Int) -> Int {
        var col = 0
        var i = lineStart
        while i < index && i < ns.length {
            if ns.character(at: i) == 9 { col += tabWidth - (col % tabWidth) } else { col += 1 }
            i += 1
        }
        return col
    }

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`"]

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let s = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
        guard replacementRange.location == NSNotFound, !hasMarkedText(), (s as NSString).length == 1 else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        let ns = string as NSString
        let sel = selectedRange()
        let next: unichar? = (sel.length == 0 && sel.location < ns.length) ? ns.character(at: sel.location) : nil
        let ch = s.utf16.first!

        if autoPair {
            // Type-over closing characters
            if let n = next, n == ch, ")]}\"'`".utf16.contains(ch) {
                setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                return
            }
            if let close = CodeTextView.pairs[s] {
                if sel.length > 0 {
                    let inner = ns.substring(with: sel)
                    insertText(s + inner + close, replacementRange: sel)
                    setSelectedRange(NSRange(location: sel.location + 1, length: (inner as NSString).length))
                    return
                }
                let isQuote = s == "\"" || s == "'" || s == "`"
                let prev: unichar? = sel.location > 0 ? ns.character(at: sel.location - 1) : nil
                let nextOK = next == nil || next == 10 || next == 32 || next == 9 || ")]};,".utf16.contains(next!)
                let prevOK = !isQuote || prev == nil || !SyntaxScanner.isIdent(prev!)
                if nextOK && prevOK {
                    super.insertText(s + close, replacementRange: replacementRange)
                    setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                    return
                }
            }
        }

        // Outdent a closing brace typed on an otherwise blank line.
        if autoIndent && (s == "}" || s == "]") && sel.length == 0 {
            let lr = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let before = ns.substring(with: NSRange(location: lr.location, length: sel.location - lr.location))
            if !before.isEmpty && before.trimmingCharacters(in: .whitespaces).isEmpty,
               let openIdx = TextUtils.findUnmatchedOpen(ns, from: sel.location - 1) {
                let openLine = ns.lineRange(for: NSRange(location: openIdx, length: 0))
                let openIndent = TextUtils.leadingWhitespace(ns.substring(with: openLine))
                if openIndent != before {
                    insertText(openIndent + s, replacementRange: NSRange(location: lr.location, length: before.utf16.count))
                    flashMatch(at: lr.location + openIndent.utf16.count)
                    return
                }
            }
        }

        super.insertText(insertString, replacementRange: replacementRange)
        if balanceWhileTyping && ")]}".utf16.contains(ch) {
            flashMatch(at: selectedRange().location - 1)
        }
    }

    private func flashMatch(at closeIndex: Int) {
        let ns = string as NSString
        if let m = TextUtils.findMatchingOpen(ns, closeIndex: closeIndex) {
            showFindIndicator(for: NSRange(location: m, length: 1))
        } else {
            NSSound.beep()
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        let ns = string as NSString
        if sel.length == 0 && sel.location > 0 && !hasMarkedText() {
            if autoPair && sel.location < ns.length {
                let a = ns.substring(with: NSRange(location: sel.location - 1, length: 1))
                let b = ns.substring(with: NSRange(location: sel.location, length: 1))
                if CodeTextView.pairs[a] == b {
                    replaceText(in: NSRange(location: sel.location - 1, length: 2), with: "", select: false)
                    return
                }
            }
            if insertSpacesForTab {
                let lr = ns.lineRange(for: NSRange(location: sel.location, length: 0))
                let before = ns.substring(with: NSRange(location: lr.location, length: sel.location - lr.location))
                if !before.isEmpty && before.allSatisfy({ $0 == " " }) {
                    let n = before.count % tabWidth == 0 ? tabWidth : before.count % tabWidth
                    replaceText(in: NSRange(location: sel.location - n, length: n), with: "", select: false)
                    return
                }
            }
        }
        super.deleteBackward(sender)
    }

    override func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string) else { super.paste(sender); return }
        let normalized = LineEnding.normalize(s)
        insertText(normalized, replacementRange: selectedRange())
    }

    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let extra: [(String, Selector)] = [
            ("Toggle Comment", #selector(toggleComment(_:))),
            ("Shift Left", #selector(shiftLeft(_:))),
            ("Shift Right", #selector(shiftRight(_:))),
            ("Balance", #selector(balance(_:))),
        ]
        menu.insertItem(.separator(), at: 0)
        for (i, e) in extra.enumerated().reversed() {
            _ = i
            menu.insertItem(NSMenuItem(title: e.0, action: e.1, keyEquivalent: ""), at: 0)
        }
        return menu
    }
}
