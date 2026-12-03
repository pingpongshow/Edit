import AppKit

@MainActor
final class TextDocument: NSDocument, NSTextStorageDelegate {
    let storage = NSTextStorage()
    private(set) lazy var lineIndex = LineIndex(storage: storage)
    private(set) lazy var highlighter = SyntaxHighlighter(storage: storage, language: language)

    var encoding: String.Encoding = Preferences.shared.defaultEncoding
    var hasBOM = false
    var lineEnding: LineEnding = Preferences.shared.defaultLineEnding
    var forcedEncoding: String.Encoding?
    var language: Language = .plainText {
        didSet {
            guard oldValue !== language else { return }
            highlighter.language = language
            highlighter.schedule(delay: 0)
            postStatus()
            postTextChanged()
        }
    }

    private var readURL: URL?
    private var textChangePending = false
    private var prefsObserver: NSObjectProtocol?

    override init() {
        super.init()
        storage.delegate = self
        applyBaseAttributes()
        prefsObserver = NotificationCenter.default.addObserver(forName: .preferencesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyBaseAttributes()
                self?.highlighter.apply()
            }
        }
    }

    deinit {
        if let o = prefsObserver { NotificationCenter.default.removeObserver(o) }
    }

    override class var autosavesInPlace: Bool { false }
    override class var preservesVersions: Bool { false }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { false }

    // MARK: - Attributes

    static func baseAttributes() -> [NSAttributedString.Key: Any] {
        let p = Preferences.shared
        let font = p.font
        let ps = NSMutableParagraphStyle()
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        ps.tabStops = []
        ps.defaultTabInterval = spaceWidth * CGFloat(p.tabWidth)
        return [.font: font, .paragraphStyle: ps, .foregroundColor: Theme.current.text]
    }

    func applyBaseAttributes() {
        let attrs = TextDocument.baseAttributes()
        storage.beginEditing()
        storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }

    // MARK: - Windows

    override func makeWindowControllers() {
        if MainWindowController.owner(of: self) != nil { return }
        MainWindowController.target().add(self)
    }

    override func showWindows() {
        if MainWindowController.owner(of: self) == nil { makeWindowControllers() }
        if let owner = MainWindowController.owner(of: self) {
            owner.select(self)
            owner.showWindow(nil)
        }
    }

    override func close() {
        MainWindowController.owner(of: self)?.documentWillClose(self)
        PreviewWindowController.closePreview(for: self)
        super.close()
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        if isDocumentEdited, let owner = MainWindowController.owner(of: self) {
            owner.select(self)
            owner.window?.makeKeyAndOrderFront(nil)
        }
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    // MARK: - Reading

    override func read(from url: URL, ofType typeName: String) throws {
        MainActor.assumeIsolated { readURL = url }
        try super.read(from: url, ofType: typeName)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        try MainActor.assumeIsolated { try readOnMain(data) }
    }

    private func readOnMain(_ data: Data) throws {
        guard let (raw, enc, bom) = Encodings.decode(data, forced: forcedEncoding) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadInapplicableStringEncodingError,
                          userInfo: [NSLocalizedDescriptionKey: "The file couldn't be interpreted using the selected text encoding."])
        }
        lineEnding = LineEnding.detect(in: raw) ?? Preferences.shared.defaultLineEnding
        let text = LineEnding.normalize(raw)
        encoding = enc
        hasBOM = bom
        let name = (readURL ?? fileURL)?.lastPathComponent ?? ""
        let detected = Language.detect(fileName: name, content: text)
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        storage.setAttributes(TextDocument.baseAttributes(), range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
        language = detected
        highlighter.language = detected
        highlighter.schedule(delay: 0)
        undoManager?.removeAllActions()
        postStatus()
    }

    // MARK: - Writing

    override func data(ofType typeName: String) throws -> Data {
        try MainActor.assumeIsolated { try dataOnMain() }
    }

    private func dataOnMain() throws -> Data {
        var text = storage.string
        if lineEnding != .lf { text = text.replacingOccurrences(of: "\n", with: lineEnding.string) }
        guard var data = text.data(using: encoding, allowLossyConversion: false) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInapplicableStringEncodingError,
                          userInfo: [NSLocalizedDescriptionKey: "This document contains characters that can't be saved using the \(Encodings.name(encoding, bom: hasBOM)) encoding.",
                                     NSLocalizedRecoverySuggestionErrorKey: "Choose a different encoding (such as UTF-8) from the status bar, then save again."])
        }
        if hasBOM {
            switch encoding {
            case .utf8: data.insert(contentsOf: [0xEF, 0xBB, 0xBF], at: 0)
            case .utf16LittleEndian: data.insert(contentsOf: [0xFF, 0xFE], at: 0)
            case .utf16BigEndian: data.insert(contentsOf: [0xFE, 0xFF], at: 0)
            default: break
            }
        }
        return data
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        savePanel.allowsOtherFileTypes = true
        savePanel.isExtensionHidden = false
        savePanel.allowedContentTypes = []
        return true
    }

    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        nil
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        prepareTextForSave()
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
    }

    private func prepareTextForSave() {
        let p = Preferences.shared
        guard p.stripTrailingOnSave || p.ensureTrailingNewline,
              let tv = MainWindowController.owner(of: self)?.editor(for: self)?.primaryTextView else { return }
        if p.stripTrailingOnSave {
            let s = storage.string
            let stripped = s.split(separator: "\n", omittingEmptySubsequences: false)
                .map { line -> Substring in
                    var l = line
                    while let last = l.last, last == " " || last == "\t" { l = l.dropLast() }
                    return l
                }
                .joined(separator: "\n")
            if stripped != s {
                let sel = tv.selectedRange()
                tv.replaceText(in: NSRange(location: 0, length: storage.length), with: stripped, select: false)
                tv.setSelectedRange(NSRange(location: min(sel.location, storage.length), length: 0))
            }
        }
        if p.ensureTrailingNewline, storage.length > 0, !storage.string.hasSuffix("\n") {
            let sel = tv.selectedRange()
            tv.replaceText(in: NSRange(location: storage.length, length: 0), with: "\n", select: false)
            tv.setSelectedRange(sel)
        }
    }

    override var fileURL: URL? {
        didSet {
            MainActor.assumeIsolated {
                if let url = fileURL, language === Language.plainText {
                    let detected = Language.detect(fileName: url.lastPathComponent, content: String(storage.string.prefix(400)))
                    if detected !== Language.plainText { language = detected }
                }
                postStatus()
            }
        }
    }

    // MARK: - Change tracking

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        postStatus()
    }

    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        postStatus()
    }

    func postStatus() {
        NotificationCenter.default.post(name: .documentStatusChanged, object: self)
    }

    private func postTextChanged() {
        guard !textChangePending else { return }
        textChangePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.textChangePending = false
            NotificationCenter.default.post(name: .documentTextChanged, object: self)
        }
    }

    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            highlighter.schedule()
            postTextChanged()
        }
    }

    // MARK: - External changes

    override func presentedItemDidChange() {
        super.presentedItemDidChange()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isDocumentEdited, let url = self.fileURL,
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let mod = values.contentModificationDate,
                  let known = self.fileModificationDate, mod > known.addingTimeInterval(0.5) else { return }
            try? self.revert(toContentsOf: url, ofType: self.fileType ?? "public.plain-text")
        }
    }

    func reopen(using enc: String.Encoding) {
        guard let url = fileURL else { encoding = enc; postStatus(); return }
        if isDocumentEdited {
            let alert = NSAlert()
            alert.messageText = "Discard unsaved changes and reopen “\(displayName ?? "")” using \(Encodings.name(enc, bom: false))?"
            alert.addButton(withTitle: "Reopen")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        forcedEncoding = enc
        defer { forcedEncoding = nil }
        do {
            try revert(toContentsOf: url, ofType: fileType ?? "public.plain-text")
        } catch {
            presentError(error)
        }
    }

    // MARK: - Printing

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        info.dictionary().addEntries(from: printSettings)
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        let font = NSFont(descriptor: Preferences.shared.font.fontDescriptor, size: 10) ?? NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        tv.textStorage?.setAttributedString(highlighter.attributedCopy(font: font, theme: .classic))
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        tv.sizeToFit()
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = displayName
        return op
    }
}
