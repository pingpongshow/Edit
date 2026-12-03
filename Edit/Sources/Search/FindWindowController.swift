import AppKit

/// The Find & Replace window, with grep and multi-file search.
@MainActor
final class FindWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSMenuItemValidation {
    static let shared = FindWindowController()

    private let findField = NSTextField()
    private let replaceField = NSTextField()
    private let caseBox = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
    private let wordBox = NSButton(checkboxWithTitle: "Entire word", target: nil, action: nil)
    private let grepBox = NSButton(checkboxWithTitle: "Grep", target: nil, action: nil)
    private let selectionBox = NSButton(checkboxWithTitle: "Selected text only", target: nil, action: nil)
    private let wrapBox = NSButton(checkboxWithTitle: "Wrap around", target: nil, action: nil)
    private let patternsPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    private let multiBox = NSButton(checkboxWithTitle: "Multi-File Search", target: nil, action: nil)
    private let folderLabel = NSPathControl()
    private let filterField = NSTextField()
    private let statusLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private var folderURL: URL?
    private var running: MultiFileSearch?
    private var multiRows: [NSView] = []

    private static let savedPatterns: [(String, String)] = [
        ("Trailing whitespace", #"[ \t]+$"#),
        ("Leading whitespace", #"^[ \t]+"#),
        ("Blank lines", #"^[ \t]*\n"#),
        ("Duplicate words", #"\b(\w+)\s+\1\b"#),
        ("Email address", #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
        ("URL", #"https?://[^\s"'<>)]+"#),
        ("IPv4 address", #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#),
        ("Number", #"-?\b\d+(?:\.\d+)?\b"#),
        ("HTML tag", #"<[^>]+>"#),
        ("Quoted string", #""(?:[^"\\]|\\.)*""#),
        ("TODO / FIXME", #"\b(?:TODO|FIXME|XXX|HACK)\b.*$"#),
        ("Hex color", #"#[0-9A-Fa-f]{3,8}\b"#),
        ("Non-ASCII characters", #"[^\x00-\x7F]"#),
    ]

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 300),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Find"
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isFloatingPanel = false
        panel.isRestorable = false
        super.init(window: panel)
        panel.delegate = self
        build()
        panel.setFrameAutosaveName("FindWindow")
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - UI

    private func button(_ title: String, _ sel: Selector, key: String = "") -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.keyEquivalent = key
        return b
    }

    private func build() {
        let d = UserDefaults.standard
        for f in [findField, replaceField] {
            f.placeholderString = f === findField ? "Search for" : "Replace with"
            f.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            f.usesSingleLineMode = true
            f.cell?.isScrollable = true
            f.translatesAutoresizingMaskIntoConstraints = false
            f.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
            f.delegate = self
        }
        caseBox.state = d.bool(forKey: "find.case") ? .on : .off
        wordBox.state = d.bool(forKey: "find.word") ? .on : .off
        grepBox.state = d.bool(forKey: "find.grep") ? .on : .off
        wrapBox.state = (d.object(forKey: "find.wrap") as? Bool ?? true) ? .on : .off
        for b in [caseBox, wordBox, grepBox, wrapBox, selectionBox] {
            b.target = self
            b.action = #selector(optionChanged(_:))
        }

        patternsPopup.addItem(withTitle: "Patterns")
        for (name, _) in FindWindowController.savedPatterns { patternsPopup.addItem(withTitle: name) }
        patternsPopup.target = self
        patternsPopup.action = #selector(patternChosen(_:))
        patternsPopup.controlSize = .small

        let next = button("Next", #selector(findNext(_:)), key: "\r")
        let prev = button("Previous", #selector(findPrevious(_:)))
        let all = button("Find All", #selector(findAll(_:)))
        let replace = button("Replace", #selector(replace(_:)))
        let replaceAll = button("Replace All", #selector(replaceAll(_:)))
        let replaceFind = button("Replace & Find", #selector(replaceAndFind(_:)))

        multiBox.target = self
        multiBox.action = #selector(multiToggled(_:))
        folderLabel.pathStyle = .standard
        folderLabel.isEditable = false
        folderLabel.translatesAutoresizingMaskIntoConstraints = false
        folderLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        let choose = button("Choose…", #selector(chooseFolder(_:)))
        filterField.placeholderString = "File filter, e.g. *.swift, *.md (blank = all text files)"
        filterField.stringValue = Preferences.shared.multiFileFilter
        filterField.translatesAutoresizingMaskIntoConstraints = false
        filterField.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true

        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.lineBreakMode = .byTruncatingTail

        let findLabel = NSTextField(labelWithString: "Find:")
        let replaceLabel = NSTextField(labelWithString: "Replace:")
        let options1 = NSStackView(views: [caseBox, wordBox, grepBox, patternsPopup])
        let options2 = NSStackView(views: [selectionBox, wrapBox])
        let buttons1 = NSStackView(views: [next, prev, all])
        let buttons2 = NSStackView(views: [replace, replaceFind, replaceAll])
        let folderRow = NSStackView(views: [folderLabel, choose])
        let statusRow = NSStackView(views: [progress, statusLabel])
        for s in [options1, options2, buttons1, buttons2, folderRow, statusRow] { s.orientation = .horizontal; s.spacing = 10 }

        let grid = NSGridView(views: [
            [findLabel, findField],
            [replaceLabel, replaceField],
            [NSGridCell.emptyContentView, options1],
            [NSGridCell.emptyContentView, options2],
            [NSGridCell.emptyContentView, buttons1],
            [NSGridCell.emptyContentView, buttons2],
            [NSGridCell.emptyContentView, multiBox],
            [NSTextField(labelWithString: "Folder:"), folderRow],
            [NSTextField(labelWithString: "Filter:"), filterField],
            [NSGridCell.emptyContentView, statusRow],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        multiRows = [grid.row(at: 7).cell(at: 0).contentView!, folderRow, grid.row(at: 8).cell(at: 0).contentView!, filterField]

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
        ])
        window?.contentView = content
        updateMultiState()
    }

    private func updateMultiState() {
        let on = multiBox.state == .on
        for v in multiRows { (v as? NSControl)?.isEnabled = on; v.alphaValue = on ? 1 : 0.45 }
        folderLabel.url = folderURL
    }

    // MARK: - Showing

    @objc func showFindWindow(_ sender: Any?) {
        multiBox.state = .off
        updateMultiState()
        prefillFromSelection()
        presentWindow()
    }

    func showMultiFile(folder: URL?) {
        multiBox.state = .on
        if let f = folder { folderURL = f }
        if folderURL == nil { folderURL = MainWindowController.front?.folderURL ?? MainWindowController.front?.current?.fileURL?.deletingLastPathComponent() }
        updateMultiState()
        prefillFromSelection()
        presentWindow()
    }

    @objc func showMultiFileSearch(_ sender: Any?) {
        showMultiFile(folder: MainWindowController.front?.folderURL)
    }

    private func presentWindow() {
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
    }

    private func prefillFromSelection() {
        if let tv = targetTextView {
            let sel = tv.selectedRange()
            if sel.length > 0 && sel.length < 500 {
                let s = (tv.string as NSString).substring(with: sel)
                if !s.contains("\n") { findField.stringValue = grepBox.state == .on ? NSRegularExpression.escapedPattern(for: s) : s }
            }
            selectionBox.state = .off
        }
        if findField.stringValue.isEmpty, let s = NSPasteboard(name: .find).string(forType: .string) {
            findField.stringValue = s
        }
    }

    // MARK: - Target

    var targetTextView: CodeTextView? {
        for w in NSApp.orderedWindows where !(w is NSPanel) {
            if let wc = w.windowController as? MainWindowController, let e = wc.currentEditor { return e.activeTextView }
            if let tv = w.firstResponder as? CodeTextView { return tv }
        }
        return nil
    }

    private var options: SearchOptions {
        SearchOptions(caseSensitive: caseBox.state == .on, wholeWord: wordBox.state == .on, grep: grepBox.state == .on,
                      wrap: wrapBox.state == .on, selectionOnly: selectionBox.state == .on)
    }

    private func makeRegex() -> NSRegularExpression? {
        let find = findField.stringValue
        guard !find.isEmpty else { status("Enter something to find."); NSSound.beep(); return nil }
        let pb = NSPasteboard(name: .find)
        pb.clearContents()
        pb.setString(find, forType: .string)
        do {
            return try SearchEngine.regex(for: find, options: options)
        } catch {
            status("Invalid grep pattern: \((error as NSError).localizedDescription)")
            NSSound.beep()
            return nil
        }
    }

    private var template: String { SearchEngine.template(from: replaceField.stringValue, grep: grepBox.state == .on) }

    private func status(_ s: String) { statusLabel.stringValue = s }

    // MARK: - Find

    @objc func findNext(_ sender: Any?) {
        if multiBox.state == .on && (sender as? NSButton)?.keyEquivalent == "\r" { findAll(sender); return }
        _ = find(forward: true)
    }

    @objc func findPrevious(_ sender: Any?) { _ = find(forward: false) }

    @discardableResult
    func find(forward: Bool) -> Bool {
        guard let tv = targetTextView, let re = makeRegex() else { return false }
        let str = tv.string
        let len = (str as NSString).length
        let sel = tv.selectedRange()
        var match: NSRange?
        if forward {
            var start = NSMaxRange(sel)
            if sel.length == 0 { start = sel.location }
            match = re.firstMatch(in: str, options: [.withTransparentBounds], range: NSRange(location: start, length: len - start))?.range
            if let m = match, m.length == 0, m.location == sel.location, start < len {
                match = re.firstMatch(in: str, options: [.withTransparentBounds], range: NSRange(location: start + 1, length: len - start - 1))?.range
            }
            if match == nil && options.wrap {
                match = re.firstMatch(in: str, options: [], range: NSRange(location: 0, length: len))?.range
                if match != nil { status("Wrapped to the top.") }
            } else {
                status("")
            }
        } else {
            match = re.matches(in: str, options: [.withTransparentBounds], range: NSRange(location: 0, length: sel.location)).last?.range
            if match == nil && options.wrap {
                match = re.matches(in: str, options: [], range: NSRange(location: 0, length: len)).last?.range
                if match != nil { status("Wrapped to the bottom.") }
            } else {
                status("")
            }
        }
        guard let m = match else {
            status("Not found.")
            NSSound.beep()
            return false
        }
        tv.setSelectedRange(m)
        tv.scrollRangeToVisibleCentered(m)
        tv.showFindIndicator(for: m)
        return true
    }

    @objc func findAll(_ sender: Any?) {
        if multiBox.state == .on { multiFileFind(replace: false); return }
        guard let tv = targetTextView, let re = makeRegex() else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let range = options.selectionOnly && sel.length > 0 ? sel : nil
        let matches = MatchCollector.collect(in: ns, regex: re, range: range)
        guard !matches.isEmpty else { status("Not found."); NSSound.beep(); return }
        let doc = (tv.window?.windowController as? MainWindowController)?.current
        let title = doc?.displayName ?? tv.window?.title ?? "Untitled"
        let file = SearchResultFile(url: doc?.fileURL, document: doc, title: title, matches: matches)
        status("\(matches.count) matches.")
        SearchResultsWindowController.show(files: [file], title: "Search Results: “\(findField.stringValue)”",
                                           summary: "\(matches.count) occurrence\(matches.count == 1 ? "" : "s") in \(title)")
    }

    // MARK: - Replace

    @objc func replace(_ sender: Any?) { _ = replaceSelection() }

    @discardableResult
    private func replaceSelection() -> Bool {
        guard let tv = targetTextView, tv.isEditable, let re = makeRegex() else { return false }
        let str = tv.string
        let sel = tv.selectedRange()
        let len = (str as NSString).length
        guard let m = re.firstMatch(in: str, options: [.anchored, .withTransparentBounds], range: NSRange(location: sel.location, length: len - sel.location)),
              m.range == sel else {
            NSSound.beep()
            status("The selection doesn't match.")
            return false
        }
        let rep = re.replacementString(for: m, in: str, offset: 0, template: template)
        tv.replaceText(in: sel, with: rep)
        return true
    }

    @objc func replaceAndFind(_ sender: Any?) {
        if replaceSelection() { find(forward: true) } else { find(forward: true) }
    }

    @objc func replaceAll(_ sender: Any?) {
        if multiBox.state == .on { multiFileFind(replace: true); return }
        guard let tv = targetTextView, tv.isEditable, let re = makeRegex() else { return }
        let count = FindWindowController.replaceAll(in: tv, regex: re, template: template, selectionOnly: options.selectionOnly)
        if count == 0 { status("Not found."); NSSound.beep() } else { status("Replaced \(count) occurrence\(count == 1 ? "" : "s").") }
    }

    /// Replaces every match in a text view as a single undoable change. Returns the count.
    @discardableResult
    static func replaceAll(in tv: CodeTextView, regex re: NSRegularExpression, template: String, selectionOnly: Bool) -> Int {
        let str = tv.string
        let ns = str as NSString
        let sel = tv.selectedRange()
        let range = selectionOnly && sel.length > 0 ? sel : NSRange(location: 0, length: ns.length)
        let matches = re.matches(in: str, options: [.withTransparentBounds], range: range)
        guard !matches.isEmpty else { return 0 }
        let result = NSMutableString(string: ns.substring(with: range))
        for m in matches.reversed() {
            let rep = re.replacementString(for: m, in: str, offset: 0, template: template)
            result.replaceCharacters(in: NSRange(location: m.range.location - range.location, length: m.range.length), with: rep)
        }
        tv.replaceText(in: range, with: result as String, select: selectionOnly)
        if !selectionOnly {
            tv.setSelectedRange(NSRange(location: min(sel.location, (tv.string as NSString).length), length: 0))
        }
        return matches.count
    }

    // MARK: - Multi-file

    @objc private func multiToggled(_ sender: Any?) {
        if multiBox.state == .on && folderURL == nil {
            folderURL = MainWindowController.front?.folderURL ?? MainWindowController.front?.current?.fileURL?.deletingLastPathComponent()
        }
        updateMultiState()
    }

    @objc private func chooseFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Search"
        p.directoryURL = folderURL
        p.beginSheetModal(for: window!) { [weak self] r in
            guard r == .OK, let u = p.url else { return }
            self?.folderURL = u
            self?.multiBox.state = .on
            self?.updateMultiState()
        }
    }

    private func multiFileFind(replace: Bool) {
        guard let folder = folderURL else { chooseFolder(nil); return }
        guard let re = makeRegex() else { return }
        Preferences.shared.multiFileFilter = filterField.stringValue
        let filters = MultiFileSearch.parseFilters(filterField.stringValue)
        var open: [URL: MultiFileSearch.Snapshot] = [:]
        for case let d as TextDocument in NSDocumentController.shared.documents {
            if let u = d.fileURL { open[u.standardizedFileURL] = .init(text: d.storage.mutableString.copy() as! NSString, document: d) }
        }
        running?.cancel()
        let search = MultiFileSearch()
        running = search
        progress.startAnimation(nil)
        status("Searching \(folder.lastPathComponent)…")
        let pattern = findField.stringValue
        let tpl = template
        search.run(folder: folder, filters: filters, regex: re, open: open, progress: { [weak self] n in
            self?.status("Searching… \(n) files")
        }, completion: { [weak self] results, scanned in
            guard let self = self, self.running === search else { return }
            self.progress.stopAnimation(nil)
            self.running = nil
            let total = results.reduce(0) { $0 + $1.matches.count }
            if results.isEmpty {
                self.status("Not found in \(scanned) files.")
                NSSound.beep()
                return
            }
            if replace {
                self.confirmMultiReplace(results: results, total: total, regex: re, template: tpl)
            } else {
                self.status("\(total) matches in \(results.count) of \(scanned) files.")
                SearchResultsWindowController.show(files: results, title: "Search Results: “\(pattern)”",
                                                   summary: "\(total) occurrence\(total == 1 ? "" : "s") in \(results.count) file\(results.count == 1 ? "" : "s") — \(folder.path)")
            }
        })
    }

    private func confirmMultiReplace(results: [SearchResultFile], total: Int, regex: NSRegularExpression, template: String) {
        Prompt.confirm("Replace \(total) occurrences in \(results.count) files?",
                       "Open documents are changed in place and can be undone. Files that aren't open are rewritten on disk and can't be undone.",
                       ok: "Replace All", window: window) { [weak self] in
            var changedFiles = 0
            var errors: [String] = []
            for f in results {
                if let doc = f.document, let tv = MainWindowController.owner(of: doc)?.editor(for: doc)?.primaryTextView {
                    if FindWindowController.replaceAll(in: tv, regex: regex, template: template, selectionOnly: false) > 0 { changedFiles += 1 }
                    continue
                }
                guard let url = f.url else { continue }
                do {
                    let data = try Data(contentsOf: url)
                    guard let (raw, enc, bom) = Encodings.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
                    let le = LineEnding.detect(in: raw) ?? .lf
                    let text = LineEnding.normalize(raw)
                    let out = regex.stringByReplacingMatches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
                    var final = le == .lf ? out : out.replacingOccurrences(of: "\n", with: le.string)
                    if final == raw { continue }
                    guard var outData = final.data(using: enc) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
                    if bom && enc == .utf8 { outData.insert(contentsOf: [0xEF, 0xBB, 0xBF], at: 0) }
                    try outData.write(to: url, options: .atomic)
                    final = ""
                    changedFiles += 1
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            self?.status("Replaced in \(changedFiles) files." + (errors.isEmpty ? "" : " \(errors.count) failed."))
            if !errors.isEmpty { Prompt.info("Some files couldn't be changed", errors.prefix(20).joined(separator: "\n"), window: self?.window) }
        }
    }

    // MARK: - Menu commands (targeted directly from the Search menu)

    @objc func useSelectionForFind(_ sender: Any?) {
        guard let tv = targetTextView else { return }
        let sel = tv.selectedRange()
        guard sel.length > 0 else { NSSound.beep(); return }
        let s = (tv.string as NSString).substring(with: sel)
        findField.stringValue = grepBox.state == .on ? NSRegularExpression.escapedPattern(for: s) : s
        let pb = NSPasteboard(name: .find)
        pb.clearContents()
        pb.setString(findField.stringValue, forType: .string)
    }

    @objc func useSelectionForReplace(_ sender: Any?) {
        guard let tv = targetTextView else { return }
        let sel = tv.selectedRange()
        guard sel.length > 0 else { NSSound.beep(); return }
        replaceField.stringValue = (tv.string as NSString).substring(with: sel)
    }

    @objc func menuFindNext(_ sender: Any?) {
        if findField.stringValue.isEmpty, let s = NSPasteboard(name: .find).string(forType: .string) { findField.stringValue = s }
        find(forward: true)
    }

    @objc func menuFindPrevious(_ sender: Any?) {
        if findField.stringValue.isEmpty, let s = NSPasteboard(name: .find).string(forType: .string) { findField.stringValue = s }
        find(forward: false)
    }

    @objc func menuFindSelectionNext(_ sender: Any?) {
        useSelectionForFind(sender)
        find(forward: true)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(menuFindNext(_:)), #selector(menuFindPrevious(_:)), #selector(findAll(_:)),
             #selector(replace(_:)), #selector(replaceAll(_:)), #selector(replaceAndFind(_:)),
             #selector(useSelectionForFind(_:)), #selector(useSelectionForReplace(_:)), #selector(menuFindSelectionNext(_:)):
            return targetTextView != nil
        default:
            return true
        }
    }

    // MARK: - Options

    @objc private func optionChanged(_ sender: Any?) {
        let d = UserDefaults.standard
        d.set(caseBox.state == .on, forKey: "find.case")
        d.set(wordBox.state == .on, forKey: "find.word")
        d.set(grepBox.state == .on, forKey: "find.grep")
        d.set(wrapBox.state == .on, forKey: "find.wrap")
    }

    @objc private func patternChosen(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem - 1
        guard i >= 0, i < FindWindowController.savedPatterns.count else { return }
        findField.stringValue = FindWindowController.savedPatterns[i].1
        grepBox.state = .on
        optionChanged(nil)
    }
}
