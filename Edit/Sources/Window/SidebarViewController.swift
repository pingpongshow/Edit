import AppKit

final class SidebarHeader: NSObject {
    let title: String
    init(_ t: String) { title = t }
}

final class FileNode: NSObject {
    let url: URL
    let isDirectory: Bool
    private var _children: [FileNode]?

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }

    static let ignored: Set<String> = [".git", ".svn", ".hg", "node_modules", ".build", "DerivedData", ".DS_Store", "Pods", "__pycache__", ".venv"]

    var children: [FileNode] {
        if let c = _children { return c }
        guard isDirectory else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let nodes = items.compactMap { u -> FileNode? in
            if FileNode.ignored.contains(u.lastPathComponent) { return nil }
            let v = try? u.resourceValues(forKeys: Set(keys))
            let dir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
            return FileNode(url: u, isDirectory: dir)
        }.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
        _children = nodes
        return nodes
    }

    func reload() { _children = nil }
}

@MainActor
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    weak var windowController: MainWindowController?
    private let outline = NSOutlineView()
    private let docsHeader = SidebarHeader("Open Documents")
    private var folderHeader: SidebarHeader?
    private var folderRoot: FileNode?
    private var suppressSelection = false

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true

        let col = NSTableColumn(identifier: .init("name"))
        col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.autoresizesOutlineColumn = true
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.registerForDraggedTypes([.fileURL])

        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        scroll.documentView = outline
        view = scroll
        view.setFrameSize(NSSize(width: 220, height: 400))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        outline.reloadData()
        outline.expandItem(docsHeader)
    }

    func reloadDocuments() {
        suppressSelection = true
        outline.reloadItem(docsHeader, reloadChildren: true)
        outline.expandItem(docsHeader)
        if let cur = windowController?.current { selectDocument(cur) }
        suppressSelection = false
    }

    func setFolder(_ url: URL?) {
        if let u = url {
            folderRoot = FileNode(url: u, isDirectory: true)
            folderHeader = SidebarHeader(u.lastPathComponent)
        } else {
            folderRoot = nil
            folderHeader = nil
        }
        outline.reloadData()
        outline.expandItem(docsHeader)
        if let h = folderHeader { outline.expandItem(h) }
    }

    func selectDocument(_ doc: TextDocument) {
        let row = outline.row(forItem: doc)
        guard row >= 0, outline.selectedRow != row else { return }
        let old = suppressSelection
        suppressSelection = true
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        suppressSelection = old
    }

    // MARK: - Data source

    private var docs: [TextDocument] { windowController?.documents ?? [] }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return folderHeader == nil ? 1 : 2 }
        if item as? SidebarHeader === docsHeader { return docs.count }
        if item as? SidebarHeader === folderHeader { return folderRoot?.children.count ?? 0 }
        if let n = item as? FileNode { return n.children.count }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return index == 0 ? docsHeader : folderHeader! }
        if item as? SidebarHeader === docsHeader { return docs[index] }
        if item as? SidebarHeader === folderHeader { return folderRoot!.children[index] }
        return (item as! FileNode).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if item is SidebarHeader { return true }
        if let n = item as? FileNode { return n.isDirectory }
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { item is SidebarHeader }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { !(item is SidebarHeader) }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let h = item as? SidebarHeader {
            let id = NSUserInterfaceItemIdentifier("HeaderCell")
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id: id, withImage: false)
            cell.textField?.stringValue = h === docsHeader ? "Open Documents" : "Folder: \(h.title)"
            return cell
        }
        let id = NSUserInterfaceItemIdentifier("DataCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id: id, withImage: true)
        if let d = item as? TextDocument {
            let name = d.displayName ?? "Untitled"
            cell.textField?.stringValue = name
            cell.textField?.font = d.isDocumentEdited ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: NSFont.systemFontSize)
            if let url = d.fileURL {
                cell.imageView?.image = NSWorkspace.shared.icon(forFile: url.path)
                cell.toolTip = (url.path as NSString).abbreviatingWithTildeInPath
            } else {
                cell.imageView?.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
                cell.toolTip = "Untitled document"
            }
            if d.isDocumentEdited { cell.textField?.stringValue = "• " + name }
        } else if let n = item as? FileNode {
            cell.textField?.stringValue = n.url.lastPathComponent
            cell.textField?.font = .systemFont(ofSize: NSFont.systemFontSize)
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: n.url.path)
            cell.toolTip = (n.url.path as NSString).abbreviatingWithTildeInPath
        }
        return cell
    }

    private func makeCell(id: NSUserInterfaceItemIdentifier, withImage: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingMiddle
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        if withImage {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.imageScaling = .scaleProportionallyUpOrDown
            cell.addSubview(iv)
            cell.imageView = iv
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            ])
        } else {
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
        }
        NSLayoutConstraint.activate([
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: - Selection

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection else { return }
        let item = outline.item(atRow: outline.selectedRow)
        if let d = item as? TextDocument {
            windowController?.select(d)
        } else if let n = item as? FileNode, !n.isDirectory {
            (NSDocumentController.shared as? DocumentController)?.open(n.url, in: windowController)
        }
    }

    @objc private func doubleClicked(_ sender: Any?) {
        let item = outline.item(atRow: outline.clickedRow)
        if let n = item as? FileNode, n.isDirectory {
            if outline.isItemExpanded(n) { outline.collapseItem(n) } else { outline.expandItem(n) }
        }
    }

    // MARK: - Drag and drop of files into the sidebar

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] else { return false }
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                windowController?.setFolder(u)
            } else {
                (NSDocumentController.shared as? DocumentController)?.open(u, in: windowController)
            }
        }
        return true
    }

    // MARK: - Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outline.clickedRow
        guard row >= 0 else {
            if windowController?.folderURL != nil {
                menu.addItem(withTitle: "Refresh Folder", action: #selector(refreshFolder(_:)), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Close Folder", action: #selector(MainWindowController.closeFolder(_:)), keyEquivalent: "")
            }
            return
        }
        let item = outline.item(atRow: row)
        if item is TextDocument {
            add(menu, "Close Document", #selector(closeClickedDocument(_:)))
            add(menu, "Move to New Window", #selector(moveClickedToNewWindow(_:)))
        }
        if url(for: item) != nil {
            if item is FileNode { add(menu, "Open", #selector(openClicked(_:))) }
            add(menu, "Reveal in Finder", #selector(revealClicked(_:)))
            add(menu, "Copy Path", #selector(copyClickedPath(_:)))
            if let n = item as? FileNode, n.isDirectory {
                add(menu, "Search in This Folder…", #selector(searchInClicked(_:)))
            }
        }
        if item is FileNode || item as? SidebarHeader === folderHeader {
            menu.addItem(.separator())
            add(menu, "Refresh Folder", #selector(refreshFolder(_:)))
        }
    }

    private func add(_ menu: NSMenu, _ title: String, _ sel: Selector) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
    }

    private func url(for item: Any?) -> URL? {
        if let d = item as? TextDocument { return d.fileURL }
        if let n = item as? FileNode { return n.url }
        return nil
    }

    private var clickedItem: Any? { outline.item(atRow: outline.clickedRow) }

    @objc private func closeClickedDocument(_ sender: Any?) {
        guard let d = clickedItem as? TextDocument, let wc = windowController else { return }
        wc.select(d)
        wc.closeCurrentDocument(sender)
    }

    @objc private func moveClickedToNewWindow(_ sender: Any?) {
        if let d = clickedItem as? TextDocument { windowController?.moveToNewWindow(d) }
    }

    @objc private func openClicked(_ sender: Any?) {
        if let n = clickedItem as? FileNode, !n.isDirectory {
            (NSDocumentController.shared as? DocumentController)?.open(n.url, in: windowController)
        }
    }

    @objc private func revealClicked(_ sender: Any?) {
        if let u = url(for: clickedItem) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    @objc private func copyClickedPath(_ sender: Any?) {
        guard let u = url(for: clickedItem) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.path, forType: .string)
    }

    @objc private func searchInClicked(_ sender: Any?) {
        if let n = clickedItem as? FileNode { FindWindowController.shared.showMultiFile(folder: n.url) }
    }

    @objc func refreshFolder(_ sender: Any?) {
        guard let u = windowController?.folderURL else { return }
        setFolder(u)
    }
}
