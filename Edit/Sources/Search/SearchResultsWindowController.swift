import AppKit

/// A results browser listing matches grouped by file.
@MainActor
final class SearchResultsWindowController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSWindowDelegate {
    private static var open: [SearchResultsWindowController] = []

    private let files: [SearchResultFile]
    private let outline = NSOutlineView()
    private let summary = NSTextField(labelWithString: "")

    static func show(files: [SearchResultFile], title: String, summary: String) {
        let wc = SearchResultsWindowController(files: files, title: title, summary: summary)
        open.append(wc)
        wc.showWindow(nil)
    }

    init(files: [SearchResultFile], title: String, summary text: String) {
        self.files = files
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self

        let col = NSTableColumn(identifier: .init("r"))
        col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.style = .inset
        outline.usesAlternatingRowBackgroundColors = true
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked(_:))
        outline.doubleAction = #selector(clicked(_:))
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        summary.stringValue = text
        summary.textColor = .secondaryLabelColor
        summary.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(summary)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            summary.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            summary.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            scroll.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()
        if let prev = SearchResultsWindowController.open.last?.window {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: prev.frame.minX, y: prev.frame.maxY)))
        }
        outline.reloadData()
        if files.count <= 30 { outline.expandItem(nil, expandChildren: true) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        SearchResultsWindowController.open.removeAll { $0 === self }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return files.count }
        return (item as? SearchResultFile)?.matches.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return files[index] }
        return (item as! SearchResultFile).matches[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is SearchResultFile }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("ResultCell")
        let cell: NSTableCellView
        if let c = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            cell = c
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        if let f = item as? SearchResultFile {
            let s = NSMutableAttributedString(string: f.title, attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
            s.append(NSAttributedString(string: "   \(f.matches.count) match\(f.matches.count == 1 ? "" : "es")",
                                        attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
            cell.textField?.attributedStringValue = s
        } else if let m = item as? SearchMatch {
            let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            let s = NSMutableAttributedString(string: String(format: "%6d: ", m.line),
                                              attributes: [.font: mono, .foregroundColor: NSColor.secondaryLabelColor])
            let body = m.lineText.replacingOccurrences(of: "\t", with: "    ")
            let line = NSMutableAttributedString(string: m.lineText, attributes: [.font: mono, .foregroundColor: NSColor.labelColor])
            if NSMaxRange(m.matchInLine) <= line.length {
                line.addAttributes([.backgroundColor: NSColor.findHighlightColor.withAlphaComponent(0.6),
                                    .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold)], range: m.matchInLine)
            }
            _ = body
            s.append(line)
            cell.textField?.attributedStringValue = s
        }
        return cell
    }

    @objc private func clicked(_ sender: Any?) {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        guard row >= 0 else { return }
        let item = outline.item(atRow: row)
        if let m = item as? SearchMatch, let f = outline.parent(forItem: m) as? SearchResultFile {
            SearchResultsWindowController.reveal(file: f, range: m.range)
        } else if let f = item as? SearchResultFile, let first = f.matches.first {
            SearchResultsWindowController.reveal(file: f, range: first.range)
        }
    }

    static func reveal(file: SearchResultFile, range: NSRange) {
        if let doc = file.document, NSDocumentController.shared.documents.contains(where: { $0 === doc }) {
            show(doc, range)
        } else if let url = file.url {
            (NSDocumentController.shared as? DocumentController)?.open(url) { doc in show(doc, range) }
        }
    }

    private static func show(_ doc: TextDocument, _ range: NSRange) {
        guard let owner = MainWindowController.owner(of: doc) else { return }
        owner.select(doc)
        owner.showWindow(nil)
        owner.currentEditor?.reveal(range)
    }
}
