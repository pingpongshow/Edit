import AppKit

@MainActor
final class DocumentController: NSDocumentController {
    static let textType = "public.plain-text"

    override var defaultType: String? { DocumentController.textType }

    override func documentClass(forType typeName: String) -> AnyClass? { TextDocument.self }

    override func typeForContents(of url: URL) throws -> String { DocumentController.textType }

    override func runModalOpenPanel(_ openPanel: NSOpenPanel, forTypes types: [String]?) -> Int {
        openPanel.allowedContentTypes = []
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = true
        openPanel.showsHiddenFiles = false
        openPanel.message = "Choose files to edit, or a folder to browse in the sidebar."
        return super.runModalOpenPanel(openPanel, forTypes: nil)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
           !NSWorkspace.shared.isFilePackage(atPath: url.path) {
            MainWindowController.openFolder(url)
            noteNewRecentDocumentURL(url)
            completionHandler(nil, false, NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }
        super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
    }

    /// Opens a URL, optionally into a specific window, then runs `then` with the document.
    func open(_ url: URL, in window: MainWindowController? = nil, then: ((TextDocument) -> Void)? = nil) {
        if let existing = document(for: url) as? TextDocument {
            existing.showWindows()
            then?(existing)
            return
        }
        MainWindowController.targetForNextOpen = window
        openDocument(withContentsOf: url, display: true) { doc, _, error in
            MainActor.assumeIsolated {
                MainWindowController.targetForNextOpen = nil
                if let d = doc as? TextDocument { then?(d) }
                if let e = error as NSError?, !(e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError) {
                    NSApp.presentError(e)
                }
            }
        }
    }

    /// Creates a new untitled document containing the given text.
    @discardableResult
    func newDocument(text: String, language: Language? = nil, in window: MainWindowController? = nil) -> TextDocument? {
        MainWindowController.targetForNextOpen = window
        defer { MainWindowController.targetForNextOpen = nil }
        guard let doc = try? openUntitledDocumentAndDisplay(true) as? TextDocument else { return nil }
        if let tv = MainWindowController.owner(of: doc)?.editor(for: doc)?.primaryTextView, !text.isEmpty {
            tv.replaceText(in: NSRange(location: 0, length: 0), with: text, select: false)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
        }
        if let l = language { doc.language = l }
        return doc
    }
}
