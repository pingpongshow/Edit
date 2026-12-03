import AppKit

struct Symbol {
    let name: String
    let location: Int
    let indent: Int
    let isMark: Bool
}

enum SymbolParser {
    private static let markRegex = try! NSRegularExpression(
        pattern: #"^[ \t]*(?://|#|--)[ \t]*MARK:[ \t]*(-[ \t]*)?(.*)$|^[ \t]*#pragma[ \t]+mark[ \t]+(-[ \t]*)?(.*)$"#,
        options: [.anchorsMatchLines])

    static func symbols(in text: NSString, language: Language) -> [Symbol] {
        let str = text as String
        let full = NSRange(location: 0, length: text.length)
        var out: [Symbol] = []
        if let re = language.functionRegex {
            re.enumerateMatches(in: str, options: [], range: full) { m, _, stop in
                guard let m = m, m.range.length > 0 else { return }
                let raw = text.substring(with: m.range)
                let lead = raw.prefix(while: { $0 == " " || $0 == "\t" })
                var indent = 0
                for ch in lead { indent += ch == "\t" ? 4 : 1 }
                var name = raw.trimmingCharacters(in: .whitespaces)
                if language.style == .markup {
                    name = name.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    if name.isEmpty { name = raw }
                }
                if name.hasSuffix("{") { name = String(name.dropLast()).trimmingCharacters(in: .whitespaces) }
                name = name.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
                if name.count > 90 { name = String(name.prefix(88)) + "…" }
                if language.style == .markdown {
                    let level = name.prefix(while: { $0 == "#" }).count
                    indent = max(0, level - 1) * 4
                    name = String(name.drop(while: { $0 == "#" || $0 == " " }))
                }
                out.append(Symbol(name: name, location: m.range.location, indent: indent, isMark: false))
                if out.count > 5000 { stop.pointee = true }
            }
        }
        markRegex.enumerateMatches(in: str, options: [], range: full) { m, _, _ in
            guard let m = m else { return }
            let g = m.range(at: 2).location != NSNotFound ? 2 : 4
            let r = m.range(at: g)
            let name = r.location != NSNotFound ? text.substring(with: r).trimmingCharacters(in: .whitespaces) : ""
            let hasDash = m.range(at: g - 1).location != NSNotFound
            out.append(Symbol(name: name.isEmpty ? (hasDash ? "—" : "MARK") : name, location: m.range.location, indent: 0, isMark: true))
        }
        return out.sorted { $0.location < $1.location }
    }
}

@MainActor
final class EditorViewController: NSViewController, NSTextViewDelegate, NSMenuItemValidation, NSSplitViewDelegate {
    let document: TextDocument
    private(set) var panes: [EditorPane] = []
    private let splitView = NSSplitView()
    private let navBar = NSStackView()
    private let statusBar = NSStackView()
    private let functionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let documentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let positionLabel = NSTextField(labelWithString: "L: 1 C: 1")
    private let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let encodingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lineEndingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let statsLabel = NSTextField(labelWithString: "")
    private let splitButton = NSButton()
    private var observers: [NSObjectProtocol] = []
    private var symbolWork: DispatchWorkItem?
    private(set) var symbols: [Symbol] = []

    // Per-editor display options
    var softWrap = Preferences.shared.softWrap
    var showInvisibles = Preferences.shared.showInvisibles
    var showLineNumbers = Preferences.shared.showLineNumbers
    var highlightLine = Preferences.shared.highlightCurrentLine
    var showPageGuide = Preferences.shared.showPageGuide
    private var lastPrefs: [Bool] = []

    init(document: TextDocument) {
        self.document = document
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    var primaryTextView: CodeTextView { panes[0].textView }

    var activeTextView: CodeTextView {
        if let fr = view.window?.firstResponder as? CodeTextView, panes.contains(where: { $0.textView === fr }) { return fr }
        return panes[0].textView
    }

    // MARK: - Layout

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        buildNavBar()
        buildStatusBar()

        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let navSep = NSBox(); navSep.boxType = .separator
        let statusSep = NSBox(); statusSep.boxType = .separator
        let stack = NSStackView(views: [navBar, navSep, splitView, statusSep, statusBar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultLow, for: .vertical)
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            navBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            splitView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            navSep.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusSep.widthAnchor.constraint(equalTo: stack.widthAnchor),
            navBar.heightAnchor.constraint(equalToConstant: 26),
            statusBar.heightAnchor.constraint(equalToConstant: 22),
        ])
        navSep.isHidden = !Preferences.shared.showNavBar
        statusSep.isHidden = !Preferences.shared.showStatusBar
        self.navSeparator = navSep
        self.statusSeparator = statusSep
        view = root

        addPane()
        lastPrefs = prefSnapshot()
        applyPreferences()
        observe()
        refreshStatus()
        refreshDocumentPopup()
        scheduleSymbolRefresh(delay: 0)
    }

    private var navSeparator: NSBox?
    private var statusSeparator: NSBox?

    private func smallPopup(_ p: NSPopUpButton) {
        p.isBordered = false
        p.controlSize = .small
        p.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        (p.cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        p.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    private func buildNavBar() {
        smallPopup(documentPopup)
        documentPopup.target = self
        documentPopup.action = #selector(documentPopupChanged(_:))
        documentPopup.toolTip = "Open documents"

        smallPopup(functionPopup)
        functionPopup.target = self
        functionPopup.action = #selector(functionPopupChanged(_:))
        functionPopup.toolTip = "Function menu"
        functionPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let fnIcon = NSImageView(image: NSImage(systemSymbolName: "curlybraces", accessibilityDescription: "Functions") ?? NSImage())
        fnIcon.contentTintColor = .secondaryLabelColor
        let docIcon = NSImageView(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: "Document") ?? NSImage())
        docIcon.contentTintColor = .secondaryLabelColor

        splitButton.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: "Split")
        splitButton.isBordered = false
        splitButton.target = self
        splitButton.action = #selector(toggleSplitEditor(_:))
        splitButton.toolTip = "Split the editor"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        navBar.setViews([docIcon, documentPopup, fnIcon, functionPopup, spacer, splitButton], in: .leading)
        navBar.orientation = .horizontal
        navBar.spacing = 6
        navBar.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        navBar.isHidden = !Preferences.shared.showNavBar
    }

    private func buildStatusBar() {
        let small = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        positionLabel.font = small
        positionLabel.textColor = .secondaryLabelColor
        positionLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        statsLabel.font = small
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.lineBreakMode = .byTruncatingTail
        statsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for p in [languagePopup, encodingPopup, lineEndingPopup] { smallPopup(p); p.target = self }
        languagePopup.addItems(withTitles: Language.all.map { $0.name })
        languagePopup.action = #selector(languagePopupChanged(_:))
        languagePopup.toolTip = "Language"
        encodingPopup.addItems(withTitles: Encodings.common.map { $0.name })
        encodingPopup.action = #selector(encodingPopupChanged(_:))
        encodingPopup.toolTip = "Text encoding used when saving"
        lineEndingPopup.addItems(withTitles: LineEnding.allCases.map { $0.title })
        lineEndingPopup.action = #selector(lineEndingPopupChanged(_:))
        lineEndingPopup.toolTip = "Line breaks used when saving"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        statusBar.setViews([positionLabel, languagePopup, encodingPopup, lineEndingPopup, spacer, statsLabel], in: .leading)
        statusBar.orientation = .horizontal
        statusBar.spacing = 12
        statusBar.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        statusBar.isHidden = !Preferences.shared.showStatusBar
    }

    private func addPane() {
        let pane = EditorPane(storage: document.storage, lineIndex: document.lineIndex)
        pane.textView.delegate = self
        pane.textView.language = document.language
        splitView.addArrangedSubview(pane.scrollView)
        panes.append(pane)
        applyPreferences(to: pane)
        document.highlighter.apply()
    }

    // MARK: - Observers

    private func observe() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .preferencesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferencesChanged() }
        })
        observers.append(nc.addObserver(forName: .documentTextChanged, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshStatus()
                self?.scheduleSymbolRefresh()
            }
        })
        observers.append(nc.addObserver(forName: .documentStatusChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                for p in self.panes { p.textView.language = self.document.language }
                self.refreshStatus()
                self.refreshDocumentPopup()
            }
        })
    }

    private func prefSnapshot() -> [Bool] {
        let p = Preferences.shared
        return [p.softWrap, p.showInvisibles, p.showLineNumbers, p.highlightCurrentLine, p.showPageGuide]
    }

    private func preferencesChanged() {
        let now = prefSnapshot()
        if now != lastPrefs {
            if now[0] != lastPrefs[0] { softWrap = now[0] }
            if now[1] != lastPrefs[1] { showInvisibles = now[1] }
            if now[2] != lastPrefs[2] { showLineNumbers = now[2] }
            if now[3] != lastPrefs[3] { highlightLine = now[3] }
            if now[4] != lastPrefs[4] { showPageGuide = now[4] }
            lastPrefs = now
        }
        navBar.isHidden = !Preferences.shared.showNavBar
        navSeparator?.isHidden = navBar.isHidden
        statusBar.isHidden = !Preferences.shared.showStatusBar
        statusSeparator?.isHidden = statusBar.isHidden
        applyPreferences()
    }

    func applyPreferences() {
        for p in panes { applyPreferences(to: p) }
    }

    private func applyPreferences(to pane: EditorPane) {
        pane.apply(theme: Theme.current, showLineNumbers: showLineNumbers, showInvisibles: showInvisibles,
                   highlightLine: highlightLine, pageGuide: showPageGuide)
        pane.setSoftWrap(softWrap)
    }

    // MARK: - Status

    func refreshStatus() {
        let tv = activeTextView
        let sel = tv.selectedRange()
        let idx = document.lineIndex
        let line = idx.lineIndex(at: sel.location)
        let lineStart = idx.starts[line]
        let col = tv.visualColumn(ns: tv.string as NSString, lineStart: lineStart, index: sel.location) + 1
        var pos = "L: \(line + 1)  C: \(col)"
        if sel.length > 0 { pos += "  (\(sel.length) selected)" }
        positionLabel.stringValue = pos

        languagePopup.selectItem(withTitle: document.language.name)
        let encIndex = Encodings.common.firstIndex { $0.encoding == document.encoding && $0.bom == document.hasBOM }
            ?? Encodings.common.firstIndex { $0.encoding == document.encoding }
        if let i = encIndex {
            encodingPopup.selectItem(at: i)
        } else {
            let name = Encodings.name(document.encoding, bom: document.hasBOM)
            if encodingPopup.item(withTitle: name) == nil { encodingPopup.addItem(withTitle: name) }
            encodingPopup.selectItem(withTitle: name)
        }
        lineEndingPopup.selectItem(withTitle: document.lineEnding.title)
        updateFunctionPopupSelection()
    }

    private func refreshDocumentPopup() {
        guard let wc = view.window?.windowController as? MainWindowController else {
            documentPopup.removeAllItems()
            documentPopup.addItem(withTitle: document.displayName ?? "Untitled")
            return
        }
        documentPopup.removeAllItems()
        for d in wc.documents {
            documentPopup.addItem(withTitle: (d.isDocumentEdited ? "• " : "") + (d.displayName ?? "Untitled"))
            documentPopup.lastItem?.representedObject = d
        }
        if let i = wc.documents.firstIndex(where: { $0 === document }) { documentPopup.selectItem(at: i) }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refreshDocumentPopup()
    }

    func documentListChanged() { refreshDocumentPopup() }

    // MARK: - Symbols

    func scheduleSymbolRefresh(delay: Double = 0.4) {
        symbolWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshSymbols() }
        symbolWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func refreshSymbols() {
        let snapshot = document.storage.mutableString.copy() as! NSString
        let lang = document.language
        DispatchQueue.global(qos: .utility).async {
            let syms = snapshot.length < 8_000_000 ? SymbolParser.symbols(in: snapshot, language: lang) : []
            var words = 0
            if snapshot.length < 3_000_000 {
                var inWord = false
                let len = snapshot.length
                var buf = [unichar](repeating: 0, count: len)
                snapshot.getCharacters(&buf, range: NSRange(location: 0, length: len))
                for c in buf {
                    let ws = c == 32 || c == 10 || c == 9 || c == 13
                    if !ws && !inWord { words += 1 }
                    inWord = !ws
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.symbols = syms
                self.rebuildFunctionPopup()
                let lines = self.document.lineIndex.lineCount
                let fmt = NumberFormatter()
                fmt.numberStyle = .decimal
                let f: (Int) -> String = { fmt.string(from: NSNumber(value: $0)) ?? "\($0)" }
                self.statsLabel.stringValue = "\(f(lines)) lines · \(f(words)) words · \(f(snapshot.length)) chars"
            }
        }
    }

    private func rebuildFunctionPopup() {
        functionPopup.removeAllItems()
        if symbols.isEmpty {
            functionPopup.addItem(withTitle: "No symbols")
            functionPopup.lastItem?.isEnabled = false
            functionPopup.isEnabled = false
            return
        }
        functionPopup.isEnabled = true
        let menu = functionPopup.menu!
        for (i, s) in symbols.enumerated() {
            let item = NSMenuItem(title: s.name, action: nil, keyEquivalent: "")
            item.tag = i
            if s.isMark {
                item.attributedTitle = NSAttributedString(string: s.name, attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)])
            } else {
                item.indentationLevel = min(15, s.indent / 4)
            }
            menu.addItem(item)
        }
        updateFunctionPopupSelection()
    }

    private func updateFunctionPopupSelection() {
        guard !symbols.isEmpty else { return }
        let caret = activeTextView.selectedRange().location
        var lo = 0, hi = symbols.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if symbols[mid].location <= caret { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        if found >= 0 { functionPopup.selectItem(withTag: found) } else { functionPopup.selectItem(at: 0) }
    }

    func reveal(_ range: NSRange) {
        let tv = activeTextView
        let len = document.storage.length
        let r = NSRange(location: min(range.location, len), length: min(range.length, len - min(range.location, len)))
        tv.setSelectedRange(r)
        tv.scrollRangeToVisibleCentered(r)
        view.window?.makeFirstResponder(tv)
        if r.length > 0 { tv.showFindIndicator(for: r) }
    }

    func jump(to symbol: Symbol) {
        let tv = activeTextView
        let ns = tv.string as NSString
        let lr = ns.lineRange(for: NSRange(location: min(symbol.location, ns.length), length: 0))
        var start = lr.location
        while start < NSMaxRange(lr), [32, 9].contains(ns.character(at: start)) { start += 1 }
        reveal(NSRange(location: start, length: 0))
    }

    // MARK: - Actions

    @objc func functionPopupChanged(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem, item.tag < symbols.count else { return }
        jump(to: symbols[item.tag])
    }

    @objc func documentPopupChanged(_ sender: NSPopUpButton) {
        guard let d = sender.selectedItem?.representedObject as? TextDocument,
              let wc = view.window?.windowController as? MainWindowController else { return }
        wc.select(d)
    }

    @objc func languagePopupChanged(_ sender: NSPopUpButton) {
        if let l = Language.named(sender.titleOfSelectedItem ?? "") { document.language = l }
    }

    @objc func setLanguageFromMenu(_ sender: NSMenuItem) {
        if let l = Language.named(sender.title) { document.language = l }
    }

    @objc func encodingPopupChanged(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        guard i >= 0, i < Encodings.common.count else { return }
        let e = Encodings.common[i]
        if e.encoding != document.encoding || e.bom != document.hasBOM {
            document.encoding = e.encoding
            document.hasBOM = e.bom
            document.updateChangeCount(.changeDone)
        }
    }

    @objc func lineEndingPopupChanged(_ sender: NSPopUpButton) {
        let le = LineEnding.allCases[max(0, sender.indexOfSelectedItem)]
        if le != document.lineEnding {
            document.lineEnding = le
            document.updateChangeCount(.changeDone)
        }
    }

    @objc func toggleSplitEditor(_ sender: Any?) {
        if panes.count > 1 {
            let p = panes.removeLast()
            p.scrollView.removeFromSuperview()
            p.detach()
            view.window?.makeFirstResponder(panes[0].textView)
        } else {
            let sel = primaryTextView.selectedRange()
            addPane()
            splitView.adjustSubviews()
            let h = splitView.bounds.height
            splitView.setPosition(h / 2, ofDividerAt: 0)
            panes[1].textView.setSelectedRange(sel)
            panes[1].textView.scrollRangeToVisible(sel)
        }
    }

    @objc func toggleSoftWrap(_ sender: Any?) { softWrap.toggle(); applyPreferences() }
    @objc func toggleInvisibles(_ sender: Any?) { showInvisibles.toggle(); applyPreferences() }
    @objc func toggleLineNumbers(_ sender: Any?) { showLineNumbers.toggle(); applyPreferences() }
    @objc func toggleHighlightLine(_ sender: Any?) { highlightLine.toggle(); applyPreferences() }
    @objc func togglePageGuide(_ sender: Any?) { showPageGuide.toggle(); applyPreferences() }
    @objc func toggleNavigationBar(_ sender: Any?) { Preferences.shared.showNavBar.toggle() }
    @objc func toggleStatusBar(_ sender: Any?) { Preferences.shared.showStatusBar.toggle() }

    @objc func nextFunction(_ sender: Any?) {
        let caret = activeTextView.selectedRange().location
        let lineEnd = NSMaxRange((activeTextView.string as NSString).lineRange(for: NSRange(location: caret, length: 0)))
        if let s = symbols.first(where: { $0.location >= lineEnd }) { jump(to: s) } else { NSSound.beep() }
    }

    @objc func previousFunction(_ sender: Any?) {
        let caret = activeTextView.selectedRange().location
        let lineStart = (activeTextView.string as NSString).lineRange(for: NSRange(location: caret, length: 0)).location
        if let s = symbols.last(where: { $0.location < lineStart }) { jump(to: s) } else { NSSound.beep() }
    }

    @objc func jumpToSymbolFromMenu(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < symbols.count else { return }
        jump(to: symbols[sender.tag])
    }

    @objc func showMarkupPreview(_ sender: Any?) { PreviewWindowController.show(for: document) }

    @objc func runScript(_ sender: Any?) { ScriptRunner.run(document: document) }

    @objc func executeLineInShell(_ sender: Any?) {
        ScriptRunner.executeLine(in: activeTextView, directory: document.fileURL?.deletingLastPathComponent())
    }

    @objc func compareAgainstSaved(_ sender: Any?) {
        guard let url = document.fileURL, let data = try? Data(contentsOf: url),
              let (s, _, _) = Encodings.decode(data) else { NSSound.beep(); return }
        DiffWindowController.show(old: LineEnding.normalize(s), new: document.storage.string,
                                  oldTitle: "\(url.lastPathComponent) (saved)", newTitle: "\(url.lastPathComponent) (current)")
    }

    @objc func markdownToHTML(_ sender: Any?) {
        let html = Markdown.toHTML(document.storage.string)
        (NSDocumentController.shared as? DocumentController)?.newDocument(text: Markdown.wrapPage(html, title: document.displayName ?? "Document"), language: .html)
    }

    // MARK: - NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? { document.undoManager }

    func textViewDidChangeSelection(_ notification: Notification) {
        refreshStatus()
    }

    // MARK: - Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleSoftWrap(_:)): item.state = softWrap ? .on : .off
        case #selector(toggleInvisibles(_:)): item.state = showInvisibles ? .on : .off
        case #selector(toggleLineNumbers(_:)): item.state = showLineNumbers ? .on : .off
        case #selector(toggleHighlightLine(_:)): item.state = highlightLine ? .on : .off
        case #selector(togglePageGuide(_:)): item.state = showPageGuide ? .on : .off
        case #selector(toggleSplitEditor(_:)): item.state = panes.count > 1 ? .on : .off
        case #selector(toggleNavigationBar(_:)): item.state = Preferences.shared.showNavBar ? .on : .off
        case #selector(toggleStatusBar(_:)): item.state = Preferences.shared.showStatusBar ? .on : .off
        case #selector(setLanguageFromMenu(_:)): item.state = item.title == document.language.name ? .on : .off
        case #selector(compareAgainstSaved(_:)): return document.fileURL != nil
        case #selector(nextFunction(_:)), #selector(previousFunction(_:)): return !symbols.isEmpty
        default: break
        }
        return true
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        60
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        splitView.bounds.height - 60
    }

    func tearDown() {
        for p in panes { p.detach() }
        panes.removeAll()
    }
}
