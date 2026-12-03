import AppKit

struct DiffHunk {
    let oldRange: Range<Int>   // 0-based line indexes
    let newRange: Range<Int>

    var summary: String {
        func fmt(_ r: Range<Int>) -> String {
            if r.isEmpty { return "after line \(r.lowerBound)" }
            return r.count == 1 ? "line \(r.lowerBound + 1)" : "lines \(r.lowerBound + 1)–\(r.upperBound)"
        }
        if oldRange.isEmpty { return "Added \(newRange.count) line\(newRange.count == 1 ? "" : "s") at new \(fmt(newRange))" }
        if newRange.isEmpty { return "Deleted \(oldRange.count) line\(oldRange.count == 1 ? "" : "s") at old \(fmt(oldRange))" }
        return "Changed old \(fmt(oldRange)) → new \(fmt(newRange))"
    }
}

enum Differ {
    static func hunks(old: [String], new: [String]) -> [DiffHunk] {
        let diff = new.difference(from: old)
        var oldChanged = [Bool](repeating: false, count: old.count)
        var newChanged = [Bool](repeating: false, count: new.count)
        for change in diff {
            switch change {
            case .remove(let offset, _, _): oldChanged[offset] = true
            case .insert(let offset, _, _): newChanged[offset] = true
            }
        }
        var hunks: [DiffHunk] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count && j < new.count && !oldChanged[i] && !newChanged[j] {
                i += 1; j += 1
                continue
            }
            let si = i, sj = j
            while i < old.count && oldChanged[i] { i += 1 }
            while j < new.count && newChanged[j] { j += 1 }
            if si == i && sj == j {
                // Shouldn't happen, but guarantee progress.
                if i < old.count { i += 1 }
                if j < new.count { j += 1 }
                continue
            }
            hunks.append(DiffHunk(oldRange: si..<i, newRange: sj..<j))
        }
        return hunks
    }

    static func unified(old: [String], new: [String], oldName: String, newName: String, context: Int = 3) -> String {
        let hs = hunks(old: old, new: new)
        var out = "--- \(oldName)\n+++ \(newName)\n"
        var k = 0
        while k < hs.count {
            // merge hunks whose context overlaps
            var group = [hs[k]]
            while k + 1 < hs.count, hs[k + 1].oldRange.lowerBound - group.last!.oldRange.upperBound <= context * 2 {
                k += 1
                group.append(hs[k])
            }
            let first = group.first!, last = group.last!
            let os = max(0, first.oldRange.lowerBound - context)
            let ns = max(0, first.newRange.lowerBound - context)
            let oe = min(old.count, last.oldRange.upperBound + context)
            let ne = min(new.count, last.newRange.upperBound + context)
            out += "@@ -\(os + 1),\(oe - os) +\(ns + 1),\(ne - ns) @@\n"
            var oi = os
            for h in group {
                while oi < h.oldRange.lowerBound { out += " " + old[oi] + "\n"; oi += 1 }
                for l in h.oldRange { out += "-" + old[l] + "\n" }
                for l in h.newRange { out += "+" + new[l] + "\n" }
                oi = h.oldRange.upperBound
            }
            while oi < oe { out += " " + old[oi] + "\n"; oi += 1 }
            k += 1
        }
        return out
    }
}

/// Side-by-side comparison of two texts with a list of differences.
@MainActor
final class DiffWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var open: [DiffWindowController] = []

    private let oldLines: [String]
    private let newLines: [String]
    private let oldTitle: String
    private let newTitle: String
    private let hunks: [DiffHunk]
    private let table = NSTableView()
    private let leftView: NSTextView
    private let rightView: NSTextView
    private let leftScroll = NSScrollView()
    private let rightScroll = NSScrollView()

    static func show(old: String, new: String, oldTitle: String, newTitle: String) {
        let wc = DiffWindowController(old: old, new: new, oldTitle: oldTitle, newTitle: newTitle)
        open.append(wc)
        wc.showWindow(nil)
        if wc.hunks.isEmpty {
            Prompt.info("The documents are identical.", "\(oldTitle) and \(newTitle) have no differences.", window: wc.window)
        }
    }

    @objc static func compareFrontDocuments(_ sender: Any?) {
        let docs = NSApp.orderedWindows.compactMap { ($0.windowController as? MainWindowController) }
        var picked: [TextDocument] = []
        if let front = docs.first {
            if let c = front.current { picked.append(c) }
            if let other = front.documents.first(where: { $0 !== front.current }), docs.count == 1 || front.documents.count > 1 {
                picked.append(other)
            } else if docs.count > 1, let c2 = docs[1].current {
                picked.append(c2)
            }
        }
        guard picked.count == 2 else {
            Prompt.info("Compare needs two documents", "Open at least two documents to compare.", window: NSApp.mainWindow)
            return
        }
        show(old: picked[1].storage.string, new: picked[0].storage.string,
             oldTitle: picked[1].displayName ?? "Untitled", newTitle: picked[0].displayName ?? "Untitled")
    }

    @objc static func compareFiles(_ sender: Any?) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.message = "Choose two files to compare."
        p.prompt = "Compare"
        guard p.runModal() == .OK, p.urls.count == 2 else { return }
        func read(_ u: URL) -> String {
            guard let d = try? Data(contentsOf: u), let (s, _, _) = Encodings.decode(d) else { return "" }
            return LineEnding.normalize(s)
        }
        show(old: read(p.urls[0]), new: read(p.urls[1]), oldTitle: p.urls[0].lastPathComponent, newTitle: p.urls[1].lastPathComponent)
    }

    init(old: String, new: String, oldTitle: String, newTitle: String) {
        oldLines = old.components(separatedBy: "\n")
        newLines = new.components(separatedBy: "\n")
        self.oldTitle = oldTitle
        self.newTitle = newTitle
        hunks = Differ.hunks(old: oldLines, new: newLines)
        leftView = NSTextView()
        rightView = NSTextView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Compare: \(oldTitle) ↔ \(newTitle)"
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        build()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        DiffWindowController.open.removeAll { $0 === self }
    }

    private func configure(_ tv: NSTextView, _ scroll: NSScrollView, lines: [String], changed: [Range<Int>], color: NSColor) {
        let theme = Theme.current
        let font = Preferences.shared.font
        tv.isEditable = false
        tv.isRichText = false
        tv.backgroundColor = theme.background
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let text = NSMutableAttributedString()
        let width = String(lines.count).count
        var changedSet = Set<Int>()
        for r in changed { for l in r { changedSet.insert(l) } }
        let numAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.gutterText]
        for (i, l) in lines.enumerated() {
            let n = String(i + 1)
            text.append(NSAttributedString(string: String(repeating: " ", count: width - n.count) + n + "  ", attributes: numAttrs))
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.text]
            if changedSet.contains(i) { attrs[.backgroundColor] = color }
            text.append(NSAttributedString(string: l + (i < lines.count - 1 ? "\n" : ""), attributes: attrs))
        }
        tv.textStorage?.setAttributedString(text)
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
    }

    private func build() {
        let isDark = Theme.current.isDark
        configure(leftView, leftScroll, lines: oldLines, changed: hunks.map { $0.oldRange },
                  color: (isDark ? NSColor.systemRed.withAlphaComponent(0.28) : NSColor.systemRed.withAlphaComponent(0.16)))
        configure(rightView, rightScroll, lines: newLines, changed: hunks.map { $0.newRange },
                  color: (isDark ? NSColor.systemGreen.withAlphaComponent(0.28) : NSColor.systemGreen.withAlphaComponent(0.16)))

        let col = NSTableColumn(identifier: .init("d"))
        col.title = "\(hunks.count) difference\(hunks.count == 1 ? "" : "s")"
        table.addTableColumn(col)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.style = .plain
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true

        let unified = NSButton(title: "Unified Diff as Document", target: self, action: #selector(openUnified(_:)))
        unified.bezelStyle = .rounded
        let leftLabel = NSTextField(labelWithString: "Old: " + oldTitle)
        let rightLabel = NSTextField(labelWithString: "New: " + newTitle)
        for l in [leftLabel, rightLabel] { l.font = .boldSystemFont(ofSize: 12); l.lineBreakMode = .byTruncatingMiddle }

        let leftStack = NSStackView(views: [leftLabel, leftScroll])
        let rightStack = NSStackView(views: [rightLabel, rightScroll])
        for s in [leftStack, rightStack] {
            s.orientation = .vertical
            s.alignment = .leading
            s.spacing = 4
            s.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 0, right: 6)
        }
        for v in [leftScroll, rightScroll] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        leftScroll.widthAnchor.constraint(equalTo: leftStack.widthAnchor, constant: -12).isActive = true
        rightScroll.widthAnchor.constraint(equalTo: rightStack.widthAnchor, constant: -12).isActive = true

        let sides = NSSplitView()
        sides.isVertical = true
        sides.dividerStyle = .thin
        sides.addArrangedSubview(leftStack)
        sides.addArrangedSubview(rightStack)

        let topBar = NSStackView(views: [tableScroll, unified])
        topBar.orientation = .horizontal
        topBar.alignment = .top
        topBar.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)

        let main = NSSplitView()
        main.isVertical = false
        main.dividerStyle = .thin
        main.addArrangedSubview(topBar)
        main.addArrangedSubview(sides)
        window?.contentView = main
        main.setPosition(150, ofDividerAt: 0)
        DispatchQueue.main.async { sides.setPosition(sides.bounds.width / 2, ofDividerAt: 0) }

        // Keep the two sides scrolling together.
        leftScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(leftScrolled(_:)), name: NSView.boundsDidChangeNotification, object: leftScroll.contentView)
    }

    private var syncing = false

    @objc private func leftScrolled(_ n: Notification) {
        guard !syncing else { return }
        syncing = true
        let y = leftScroll.contentView.bounds.origin.y
        if hunks.isEmpty || true {
            rightScroll.contentView.scroll(to: NSPoint(x: rightScroll.contentView.bounds.origin.x, y: y))
            rightScroll.reflectScrolledClipView(rightScroll.contentView)
        }
        syncing = false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hunks.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let tf = NSTextField(labelWithString: "\(row + 1). " + hunks[row].summary)
        tf.lineBreakMode = .byTruncatingTail
        return tf
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0 else { return }
        let h = hunks[row]
        scroll(leftView, toLine: h.oldRange.lowerBound, count: h.oldRange.count)
        syncing = true
        scroll(rightView, toLine: h.newRange.lowerBound, count: h.newRange.count)
        syncing = false
    }

    private func scroll(_ tv: NSTextView, toLine line: Int, count: Int) {
        let ns = tv.string as NSString
        var loc = 0
        var n = 0
        while n < line && loc < ns.length {
            loc = NSMaxRange(ns.lineRange(for: NSRange(location: loc, length: 0)))
            n += 1
        }
        var r = ns.lineRange(for: NSRange(location: min(loc, ns.length), length: 0))
        var extra = 1
        while extra < count && NSMaxRange(r) < ns.length {
            r = NSUnionRange(r, ns.lineRange(for: NSRange(location: NSMaxRange(r), length: 0)))
            extra += 1
        }
        tv.scrollRangeToVisible(r)
        if r.length > 0 { tv.showFindIndicator(for: r) }
    }

    @objc private func openUnified(_ sender: Any?) {
        let text = Differ.unified(old: oldLines, new: newLines, oldName: oldTitle, newName: newTitle)
        (NSDocumentController.shared as? DocumentController)?.newDocument(text: text, language: .diff)
    }
}
