import AppKit

/// "Open File by Name": fuzzy-find a file in the window's folder.
@MainActor
final class QuickOpenController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    static let shared = QuickOpenController()

    private let search = NSSearchField()
    private let table = NSTableView()
    private let info = NSTextField(labelWithString: "")
    private var allFiles: [URL] = []
    private var shown: [URL] = []
    private var root: URL?
    private weak var targetWindow: MainWindowController?

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 380),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Open File by Name"
        panel.isRestorable = false
        panel.hidesOnDeactivate = true
        super.init(window: panel)
        panel.delegate = self

        search.placeholderString = "Type part of a file name"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: .init("f"))
        table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 34
        table.target = self
        table.doubleAction = #selector(openSelected(_:))
        table.style = .inset
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        info.textColor = .secondaryLabelColor
        info.font = .systemFont(ofSize: 11)
        info.translatesAutoresizingMaskIntoConstraints = false

        let v = NSView()
        v.addSubview(search)
        v.addSubview(scroll)
        v.addSubview(info)
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: v.topAnchor, constant: 34),
            search.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            info.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            info.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
            info.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -6),
        ])
        panel.contentView = v
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func showQuickOpen(_ sender: Any?) {
        let wc = MainWindowController.front
        targetWindow = wc
        let newRoot = wc?.folderURL ?? wc?.current?.fileURL?.deletingLastPathComponent()
        guard let r = newRoot else {
            Prompt.info("No folder to search", "Open a folder (File ▸ Open Folder…) or save the document first; Open File by Name searches that folder.", window: wc?.window)
            return
        }
        if r != root || allFiles.isEmpty { root = r; scan() }
        search.stringValue = ""
        filter()
        window?.center()
        showWindow(nil)
        window?.makeFirstResponder(search)
    }

    private func scan() {
        guard let r = root else { return }
        allFiles = []
        info.stringValue = "Scanning \(r.lastPathComponent)…"
        DispatchQueue.global(qos: .userInitiated).async {
            var files: [URL] = []
            MultiFileSearch.enumerateFiles(in: r, filters: [], isCancelled: { files.count > 50_000 }) { files.append($0) }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.root == r else { return }
                self.allFiles = files
                self.filter()
            }
        }
    }

    private static func score(_ name: String, _ query: String) -> Int? {
        if query.isEmpty { return 0 }
        let n = Array(name.lowercased()), q = Array(query.lowercased())
        var qi = 0, score = 0, last = -2
        for (i, c) in n.enumerated() where qi < q.count && c == q[qi] {
            score += (i == last + 1) ? 5 : 1
            if i == 0 { score += 8 }
            last = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        if name.lowercased().hasPrefix(query.lowercased()) { score += 20 }
        return score * 100 - n.count
    }

    private func filter() {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        let scored = allFiles.compactMap { u -> (URL, Int)? in
            QuickOpenController.score(u.lastPathComponent, q).map { (u, $0) }
        }
        shown = scored.sorted { $0.1 > $1.1 }.prefix(300).map { $0.0 }
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        info.stringValue = "\(shown.count) of \(allFiles.count) files in \(root?.lastPathComponent ?? "")"
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            let r = min(table.selectedRow + 1, shown.count - 1)
            if r >= 0 { table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false); table.scrollRowToVisible(r) }
            return true
        case #selector(NSResponder.moveUp(_:)):
            let r = max(table.selectedRow - 1, 0)
            if !shown.isEmpty { table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false); table.scrollRowToVisible(r) }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            openSelected(nil)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    @objc private func openSelected(_ sender: Any?) {
        let row = table.selectedRow
        guard row >= 0, row < shown.count else { NSSound.beep(); return }
        let url = shown[row]
        close()
        (NSDocumentController.shared as? DocumentController)?.open(url, in: targetWindow)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let u = shown[row]
        let name = NSTextField(labelWithString: u.lastPathComponent)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        var rel = u.deletingLastPathComponent().path
        if let r = root?.path, rel.hasPrefix(r) { rel = "." + rel.dropFirst(r.count) }
        let path = NSTextField(labelWithString: rel)
        path.font = .systemFont(ofSize: 10.5)
        path.textColor = .secondaryLabelColor
        path.lineBreakMode = .byTruncatingMiddle
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: u.path))
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let texts = NSStackView(views: [name, path])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 0
        let row = NSStackView(views: [icon, texts])
        row.spacing = 8
        return row
    }
}
