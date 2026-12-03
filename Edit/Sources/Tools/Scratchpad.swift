import AppKit

/// A persistent, always-available scratch text window.
@MainActor
final class ScratchpadWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    static let shared = ScratchpadWindowController()

    private let storage = NSTextStorage()
    private var pane: EditorPane!
    private lazy var lineIndex = LineIndex(storage: storage)
    private var saveWork: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Edit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Scratchpad.txt")
    }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Scratchpad"
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        let text = (try? String(contentsOf: ScratchpadWindowController.fileURL, encoding: .utf8)) ?? ""
        storage.setAttributedString(NSAttributedString(string: text, attributes: TextDocument.baseAttributes()))
        pane = EditorPane(storage: storage, lineIndex: lineIndex)
        pane.textView.delegate = self
        window.contentView = pane.scrollView
        apply()
        window.setFrameAutosaveName("Scratchpad")
        observer = NotificationCenter.default.addObserver(forName: .preferencesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        let p = Preferences.shared
        storage.setAttributes(TextDocument.baseAttributes(), range: NSRange(location: 0, length: storage.length))
        pane.apply(theme: Theme.current, showLineNumbers: p.showLineNumbers, showInvisibles: p.showInvisibles,
                   highlightLine: p.highlightCurrentLine, pageGuide: false)
        pane.setSoftWrap(true)
    }

    @objc func showScratchpad(_ sender: Any?) {
        showWindow(nil)
        window?.makeFirstResponder(pane.textView)
    }

    func textDidChange(_ notification: Notification) {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    func save() {
        try? storage.string.write(to: ScratchpadWindowController.fileURL, atomically: true, encoding: .utf8)
    }

    func windowWillClose(_ notification: Notification) { save() }

    @objc func executeLineInShell(_ sender: Any?) {
        ScriptRunner.executeLine(in: pane.textView, directory: nil)
    }
}

/// Clippings: reusable snippets stored as files in ~/Library/Application Support/Edit/Clippings.
/// Placeholders: #SELECT# (selected text), #INSERTION# (caret position), #DATE#, #FILE#.
@MainActor
final class ClippingsManager: NSObject, NSMenuDelegate {
    static let shared = ClippingsManager()

    var folder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Edit/Clippings", isDirectory: true)
        return dir
    }

    func installDefaultsIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: folder.path) else { return }
        let defaults: [String: String] = [
            "HTML/Link.html": "<a href=\"#INSERTION#\">#SELECT#</a>",
            "HTML/Image.html": "<img src=\"#INSERTION#\" alt=\"#SELECT#\">",
            "HTML/Paragraph.html": "<p>#SELECT##INSERTION#</p>",
            "HTML/Div with Class.html": "<div class=\"#INSERTION#\">\n#SELECT#\n</div>",
            "HTML/HTML5 Document.html": "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>#INSERTION#</title>\n</head>\n<body>\n#SELECT#\n</body>\n</html>\n",
            "Markdown/Code Block.md": "```#INSERTION#\n#SELECT#\n```",
            "Markdown/Table.md": "| Column | Column |\n| ------ | ------ |\n| #INSERTION# |  |\n",
            "Swift/Guard Let.swift": "guard let #INSERTION# else { return }",
            "Swift/MARK.swift": "// MARK: - #INSERTION#",
            "Python/Main Guard.py": "if __name__ == \"__main__\":\n    #INSERTION#main()",
            "Shell/Strict Mode.sh": "#!/bin/zsh\nset -euo pipefail\n\n#INSERTION#",
            "General/Date.txt": "#DATE#",
            "General/TODO.txt": "TODO: #INSERTION#",
            "General/Quote Selection.txt": "“#SELECT##INSERTION#”",
        ]
        for (path, body) in defaults {
            let url = folder.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? body.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        installDefaultsIfNeeded()
        let fm = FileManager.default
        let groups = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for g in groups {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: g.path, isDirectory: &isDir)
            if isDir.boolValue {
                let sub = NSMenu(title: g.lastPathComponent)
                let files = ((try? fm.contentsOfDirectory(at: g, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                for f in files { sub.addItem(item(for: f)) }
                let parent = NSMenuItem(title: g.lastPathComponent, action: nil, keyEquivalent: "")
                parent.submenu = sub
                menu.addItem(parent)
            } else {
                menu.addItem(item(for: g))
            }
        }
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Clippings Folder", action: #selector(openFolder(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let new = NSMenuItem(title: "New Clipping from Selection…", action: #selector(newClipping(_:)), keyEquivalent: "")
        new.target = self
        menu.addItem(new)
    }

    private func item(for url: URL) -> NSMenuItem {
        let i = NSMenuItem(title: url.deletingPathExtension().lastPathComponent, action: #selector(insertClipping(_:)), keyEquivalent: "")
        i.target = self
        i.representedObject = url
        return i
    }

    private var targetTextView: CodeTextView? {
        NSApp.keyWindow?.firstResponder as? CodeTextView ?? FindWindowController.shared.targetTextView
    }

    @objc func insertClipping(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let tv = targetTextView, tv.isEditable,
              var body = try? String(contentsOf: url, encoding: .utf8) else { NSSound.beep(); return }
        body = LineEnding.normalize(body)
        let sel = tv.selectedRange()
        let selected = (tv.string as NSString).substring(with: sel)
        let df = DateFormatter()
        df.dateStyle = .long
        body = body.replacingOccurrences(of: "#SELECT#", with: selected)
            .replacingOccurrences(of: "#DATE#", with: df.string(from: Date()))
            .replacingOccurrences(of: "#FILE#", with: (tv.window?.windowController as? MainWindowController)?.current?.displayName ?? "")
        // Indent continuation lines to match the current line.
        let lr = (tv.string as NSString).lineRange(for: NSRange(location: sel.location, length: 0))
        let indent = TextUtils.leadingWhitespace((tv.string as NSString).substring(with: lr))
        if !indent.isEmpty { body = body.replacingOccurrences(of: "\n", with: "\n" + indent) }
        var caret: Int?
        if let r = body.range(of: "#INSERTION#") {
            caret = body.utf16.distance(from: body.utf16.startIndex, to: r.lowerBound.samePosition(in: body.utf16)!)
            body.removeSubrange(r)
        }
        tv.replaceText(in: sel, with: body, select: caret == nil)
        if let c = caret { tv.setSelectedRange(NSRange(location: sel.location + c, length: 0)) }
    }

    @objc func openFolder(_ sender: Any?) {
        installDefaultsIfNeeded()
        NSWorkspace.shared.open(folder)
    }

    @objc func newClipping(_ sender: Any?) {
        guard let tv = targetTextView else { NSSound.beep(); return }
        let sel = tv.selectedRange()
        let text = sel.length > 0 ? (tv.string as NSString).substring(with: sel) : ""
        Prompt.text(title: "New Clipping", message: "Name (use Group/Name to file it in a group):", defaultValue: "General/", ok: "Save", window: tv.window) { [weak self] name in
            guard let self = self, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let url = self.folder.appendingPathComponent(name + ".txt")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
