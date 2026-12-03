import AppKit

/// A project-style window: a sidebar of open documents (and an optional folder),
/// with one document's editor shown at a time.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    static private(set) var all: [MainWindowController] = []
    static var targetForNextOpen: MainWindowController?

    private(set) var documents: [TextDocument] = []
    private(set) var current: TextDocument?
    private var editors: [ObjectIdentifier: EditorViewController] = [:]
    private(set) var folderURL: URL?

    private let splitVC = NSSplitViewController()
    let sidebar = SidebarViewController()
    private let editorHost = NSViewController()
    private var closingAll = false
    private var statusObserver: NSObjectProtocol?

    // MARK: - Lookup

    static func owner(of doc: NSDocument) -> MainWindowController? {
        all.first { $0.documents.contains { $0 === doc } }
    }

    static var front: MainWindowController? {
        NSApp.orderedWindows.compactMap { $0.windowController as? MainWindowController }.first
            ?? all.last
    }

    static func target() -> MainWindowController {
        if let t = targetForNextOpen, all.contains(where: { $0 === t }) { return t }
        if Preferences.shared.openInFrontWindow, let f = front { return f }
        return MainWindowController()
    }

    static func openFolder(_ url: URL) {
        let wc: MainWindowController
        if let f = front, f.folderURL == nil { wc = f } else { wc = MainWindowController() }
        wc.setFolder(url)
        wc.showWindow(nil)
        if wc.documents.isEmpty {
            targetForNextOpen = wc
            (NSDocumentController.shared as? DocumentController)?.newDocument(nil)
            targetForNextOpen = nil
        }
    }

    // MARK: - Init

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 480, height: 300)
        window.isRestorable = false
        window.titlebarSeparatorStyle = .line
        super.init(window: window)
        window.delegate = self

        editorHost.view = NSView()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 160
        sidebarItem.maximumThickness = 420
        sidebarItem.canCollapse = true
        sidebarItem.allowsFullHeightLayout = true
        let contentItem = NSSplitViewItem(viewController: editorHost)
        contentItem.minimumThickness = 300
        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(contentItem)
        splitVC.splitView.autosaveName = "MainSplit"
        sidebar.windowController = self
        window.contentViewController = splitVC

        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        if let prev = MainWindowController.all.last?.window {
            window.setFrame(prev.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: prev.frame.minX, y: prev.frame.maxY)))
        } else if !window.setFrameUsingName("EditMainWindow") {
            window.setContentSize(NSSize(width: 1100, height: 760))
            window.center()
        }
        window.setFrameAutosaveName(MainWindowController.all.isEmpty ? "EditMainWindow" : "")
        MainWindowController.all.append(self)

        statusObserver = NotificationCenter.default.addObserver(forName: .documentStatusChanged, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self = self, let d = note.object as? TextDocument, self.documents.contains(where: { $0 === d }) else { return }
                self.sidebar.reloadDocuments()
                if d === self.current {
                    self.synchronizeWindowTitleWithDocumentName()
                    self.window?.isDocumentEdited = d.isDocumentEdited
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = statusObserver { NotificationCenter.default.removeObserver(o) }
    }

    var currentEditor: EditorViewController? {
        current.flatMap { editors[ObjectIdentifier($0)] }
    }

    func editor(for doc: TextDocument) -> EditorViewController? {
        editors[ObjectIdentifier(doc)]
    }

    // MARK: - Documents

    func add(_ doc: TextDocument) {
        if !documents.contains(where: { $0 === doc }) {
            documents.append(doc)
        }
        select(doc)
        sidebar.reloadDocuments()
        for e in editors.values { e.documentListChanged() }
    }

    func select(_ doc: TextDocument) {
        guard documents.contains(where: { $0 === doc }) else { return }
        if current === doc {
            sidebar.selectDocument(doc)
            return
        }
        if let cur = current { cur.removeWindowController(self) }
        current = doc
        doc.addWindowController(self)

        let editor: EditorViewController
        if let e = editors[ObjectIdentifier(doc)] {
            editor = e
        } else {
            editor = EditorViewController(document: doc)
            editors[ObjectIdentifier(doc)] = editor
        }
        for child in editorHost.children { child.view.removeFromSuperview(); child.removeFromParent() }
        editorHost.addChild(editor)
        let v = editor.view
        v.translatesAutoresizingMaskIntoConstraints = false
        editorHost.view.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: editorHost.view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: editorHost.view.trailingAnchor),
            v.topAnchor.constraint(equalTo: editorHost.view.safeAreaLayoutGuide.topAnchor),
            v.bottomAnchor.constraint(equalTo: editorHost.view.bottomAnchor),
        ])
        editor.documentListChanged()
        editor.applyPreferences()
        window?.makeFirstResponder(editor.activeTextView)
        sidebar.selectDocument(doc)
        synchronizeWindowTitleWithDocumentName()
        window?.isDocumentEdited = doc.isDocumentEdited
        updateSubtitle()
    }

    private func updateSubtitle() {
        if let f = folderURL {
            window?.subtitle = f.lastPathComponent
        } else if let url = current?.fileURL {
            window?.subtitle = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        } else {
            window?.subtitle = ""
        }
    }

    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        updateSubtitle()
    }

    /// Called from TextDocument.close() before the document goes away.
    func documentWillClose(_ doc: TextDocument) {
        guard let idx = documents.firstIndex(where: { $0 === doc }) else { return }
        documents.remove(at: idx)
        if let e = editors.removeValue(forKey: ObjectIdentifier(doc)) {
            e.view.removeFromSuperview()
            e.removeFromParent()
            e.tearDown()
        }
        if current === doc {
            doc.removeWindowController(self)
            current = nil
            if !documents.isEmpty {
                select(documents[min(idx, documents.count - 1)])
            }
        }
        sidebar.reloadDocuments()
        for e in editors.values { e.documentListChanged() }
        if documents.isEmpty && !closingAll {
            if folderURL != nil {
                // Keep a folder window alive with a fresh untitled document.
                MainWindowController.targetForNextOpen = self
                DispatchQueue.main.async {
                    (NSDocumentController.shared as? DocumentController)?.newDocument(nil)
                    MainWindowController.targetForNextOpen = nil
                }
            } else {
                window?.close()
            }
        }
    }

    func moveToNewWindow(_ doc: TextDocument) {
        guard documents.count > 1 else { return }
        documentWillClose(doc)
        let wc = MainWindowController()
        wc.add(doc)
        wc.showWindow(nil)
    }

    // MARK: - Folder

    func setFolder(_ url: URL?) {
        folderURL = url
        sidebar.setFolder(url)
        updateSubtitle()
        if let u = url { NSDocumentController.shared.noteNewRecentDocumentURL(u) }
    }

    // MARK: - Closing

    @objc func closeCurrentDocument(_ sender: Any?) {
        guard let doc = current else { window?.performClose(sender); return }
        doc.canClose(withDelegate: self, shouldClose: #selector(document(_:shouldClose:contextInfo:)), contextInfo: nil)
    }

    @objc func document(_ doc: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if shouldClose {
            doc.close()
            if closingAll { closeNext() }
        } else {
            closingAll = false
        }
    }

    private func closeNext() {
        if let d = documents.first {
            select(d)
            d.canClose(withDelegate: self, shouldClose: #selector(document(_:shouldClose:contextInfo:)), contextInfo: nil)
        } else {
            closingAll = false
            window?.close()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if documents.isEmpty { return true }
        closingAll = true
        closeNext()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        let remaining = documents
        documents.removeAll()
        for d in remaining { d.removeWindowController(self); d.close() }
        for e in editors.values { e.tearDown() }
        editors.removeAll()
        MainWindowController.all.removeAll { $0 === self }
    }

    // MARK: - Navigation

    @objc func selectNextDocument(_ sender: Any?) {
        guard let cur = current, let i = documents.firstIndex(where: { $0 === cur }), documents.count > 1 else { NSSound.beep(); return }
        select(documents[(i + 1) % documents.count])
    }

    @objc func selectPreviousDocument(_ sender: Any?) {
        guard let cur = current, let i = documents.firstIndex(where: { $0 === cur }), documents.count > 1 else { NSSound.beep(); return }
        select(documents[(i - 1 + documents.count) % documents.count])
    }

    @objc func moveDocumentToNewWindow(_ sender: Any?) {
        if let d = current { moveToNewWindow(d) }
    }

    @objc func revealInFinder(_ sender: Any?) {
        if let url = current?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSSound.beep() }
    }

    @objc func copyFilePath(_ sender: Any?) {
        guard let url = current?.fileURL else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc func reopenWithEncoding(_ sender: NSMenuItem) {
        guard let doc = current, sender.tag >= 0, sender.tag < Encodings.common.count else { return }
        doc.reopen(using: Encodings.common[sender.tag].encoding)
    }

    @objc func toggleSidebarFromMenu(_ sender: Any?) {
        splitVC.toggleSidebar(sender)
    }

    @objc func closeFolder(_ sender: Any?) { setFolder(nil) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(selectNextDocument(_:)), #selector(selectPreviousDocument(_:)):
            return documents.count > 1
        case #selector(moveDocumentToNewWindow(_:)):
            return documents.count > 1
        case #selector(revealInFinder(_:)), #selector(copyFilePath(_:)):
            return current?.fileURL != nil
        case #selector(reopenWithEncoding(_:)):
            return current?.fileURL != nil
        case #selector(closeFolder(_:)):
            return folderURL != nil
        default:
            return true
        }
    }

    // MARK: - Toolbar

    private let findItemID = NSToolbarItem.Identifier("find")
    private let previewItemID = NSToolbarItem.Identifier("preview")
    private let runItemID = NSToolbarItem.Identifier("run")
    private let splitItemID = NSToolbarItem.Identifier("split")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, runItemID, previewItemID, splitItemID, findItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = true
        switch id {
        case findItemID:
            item.label = "Find"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
            item.target = FindWindowController.shared
            item.action = #selector(FindWindowController.showFindWindow(_:))
            item.toolTip = "Find & Replace (⌘F)"
        case previewItemID:
            item.label = "Preview"
            item.image = NSImage(systemSymbolName: "eye", accessibilityDescription: "Preview")
            item.action = #selector(EditorViewController.showMarkupPreview(_:))
            item.toolTip = "Preview in window"
        case runItemID:
            item.label = "Run"
            item.image = NSImage(systemSymbolName: "play", accessibilityDescription: "Run")
            item.action = #selector(EditorViewController.runScript(_:))
            item.toolTip = "Run the document as a script (⌘R)"
        case splitItemID:
            item.label = "Split"
            item.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: "Split")
            item.action = #selector(EditorViewController.toggleSplitEditor(_:))
            item.toolTip = "Split the editor"
        default:
            return nil
        }
        return item
    }
}
