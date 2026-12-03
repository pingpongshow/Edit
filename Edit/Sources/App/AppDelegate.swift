import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var appearanceObservation: NSKeyValueObservation?

    func applicationWillFinishLaunching(_ notification: Notification) {
        _ = Preferences.shared
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ClippingsManager.shared.installDefaultsIfNeeded()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            DispatchQueue.main.async {
                if Preferences.shared.themeName == "Automatic" {
                    NotificationCenter.default.post(name: .preferencesChanged, object: nil)
                }
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        ScratchpadWindowController.shared.save()
    }

    // MARK: - Commands

    @objc func openFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.prompt = "Open Folder"
        p.message = "Choose a folder to browse in the sidebar."
        guard p.runModal() == .OK, let url = p.url else { return }
        MainWindowController.openFolder(url)
    }

    @objc func newWindow(_ sender: Any?) {
        let wc = MainWindowController()
        MainWindowController.targetForNextOpen = wc
        NSDocumentController.shared.newDocument(nil)
        MainWindowController.targetForNextOpen = nil
    }

    @objc func newShellWorksheet(_ sender: Any?) {
        let header = """
        # Shell Worksheet
        # Put the insertion point on a command (or select several lines) and press ⌘↩ to run it.
        # Output is inserted below. Commands run in /bin/zsh in this document's folder (or your home folder).

        pwd
        ls -la

        """
        (NSDocumentController.shared as? DocumentController)?.newDocument(text: header, language: .shell)
        if let tv = MainWindowController.front?.currentEditor?.primaryTextView {
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
    }

    @objc func saveAll(_ sender: Any?) {
        for case let d as TextDocument in NSDocumentController.shared.documents where d.isDocumentEdited {
            if d.fileURL != nil {
                d.save(nil)
            } else if let owner = MainWindowController.owner(of: d) {
                owner.select(d)
                d.saveAs(nil)
                return
            }
        }
    }

    @objc func closeAllDocuments(_ sender: Any?) {
        NSDocumentController.shared.closeAllDocuments(withDelegate: nil, didCloseAllSelector: nil, contextInfo: nil)
    }

    @objc func biggerText(_ sender: Any?) { Preferences.shared.fontSize += 1 }
    @objc func smallerText(_ sender: Any?) { Preferences.shared.fontSize -= 1 }
    @objc func defaultTextSize(_ sender: Any?) { Preferences.shared.fontSize = 13 }

    @objc func compareFront(_ sender: Any?) { DiffWindowController.compareFrontDocuments(sender) }
    @objc func compareFiles(_ sender: Any?) { DiffWindowController.compareFiles(sender) }

    @objc func showHelp(_ sender: Any?) {
        let text = """
        # Edit — Quick Reference

        ## Windows & documents
        - One window holds many documents; switch with the sidebar, the document menu in the navigation bar, or ⌥⌘← / ⌥⌘→.
        - File ▸ Open Folder… (⇧⌘O) shows a folder in the sidebar. Open File by Name (⌘D) fuzzy-finds a file in it.
        - ⌘W closes the current document; ⇧⌘W closes the whole window.
        - The status bar shows line/column, language, text encoding, and line breaks — click them to change.

        ## Search
        - ⌘F Find window with Grep (regular expressions), Entire Word, Case Sensitive, Wrap Around and Selected Text Only.
        - In grep replacements, \\1…\\9 insert captured groups and & inserts the whole match.
        - ⇧⌘F Multi-File Search through a folder, with a file filter like `*.swift, *.md`.
        - ⌘G / ⇧⌘G find next/previous, ⌘E uses the selection, ⌥⌘G finds all into a results browser.
        - ⌥⌘F Live Search shows the inline find bar.

        ## Text
        - ⌘[ / ⌘] shift lines, ⌘/ toggles comments, ⌘B balances brackets, ⌘J goes to a line.
        - Text menu: Change Case, Hard Wrap, Sort, Process Duplicate Lines, Process Lines Containing, Zap Gremlins,
          Entab/Detab, Prefix/Suffix, Add/Remove Line Numbers, URL/HTML/Base64 encoding, Reformat JSON, Text Statistics.
        - ⌃⌘↑ / ⌃⌘↓ move lines, ⇧⌘D duplicates, ⌃⇧K deletes a line.

        ## Code
        - The curly-brace menu in the navigation bar lists functions and `// MARK:` comments; ⌃⌥↑/↓ jump between them.
        - #! ▸ Run (⌘R) runs the document using its #! line or language. ⌘↩ runs the current line in a shell worksheet.
        - Tools ▸ Compare Two Front Documents shows a side-by-side diff.
        - Markup ▸ Preview in Window (⌃⌘P) shows a live HTML or Markdown preview.
        - Clippings insert snippets; #SELECT# is replaced by the selection and #INSERTION# marks where the caret goes.

        """
        (NSDocumentController.shared as? DocumentController)?.newDocument(text: text, language: .markdown)
        if let d = MainWindowController.front?.current {
            d.updateChangeCount(.changeCleared)
        }
    }

    // MARK: - Dynamic menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        switch menu.identifier?.rawValue {
        case "recent":
            menu.removeAllItems()
            let urls = NSDocumentController.shared.recentDocumentURLs
            for u in urls {
                let i = NSMenuItem(title: u.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = u
                i.image = NSWorkspace.shared.icon(forFile: u.path)
                i.image?.size = NSSize(width: 16, height: 16)
                i.toolTip = u.path
                menu.addItem(i)
            }
            if !urls.isEmpty { menu.addItem(.separator()) }
            let clear = NSMenuItem(title: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
            menu.addItem(clear)
        case "functions":
            menu.removeAllItems()
            guard let editor = MainWindowController.front?.currentEditor, !editor.symbols.isEmpty else {
                let none = NSMenuItem(title: "No Symbols", action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
                return
            }
            for (idx, s) in editor.symbols.enumerated().prefix(500) {
                let i = NSMenuItem(title: s.name, action: #selector(EditorViewController.jumpToSymbolFromMenu(_:)), keyEquivalent: "")
                i.tag = idx
                i.target = editor
                i.indentationLevel = min(15, s.indent / 4)
                if s.isMark { i.attributedTitle = NSAttributedString(string: s.name, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]) }
                menu.addItem(i)
            }
        default:
            break
        }
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let u = sender.representedObject as? URL else { return }
        (NSDocumentController.shared as? DocumentController)?.open(u)
    }
}
