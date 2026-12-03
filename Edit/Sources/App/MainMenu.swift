import AppKit

@MainActor
enum MainMenuBuilder {
    private static func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command],
                             target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target
        i.tag = tag
        return i
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let m = NSMenu(title: title)
        for i in items { m.addItem(i) }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = m
        return parent
    }

    private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        submenu(title, items)
    }

    private static var sep: NSMenuItem { .separator() }

    private static func key(_ code: Int) -> String { String(Character(UnicodeScalar(code)!)) }

    static func build(delegate app: AppDelegate) -> NSMenu {
        let main = NSMenu()
        let find = FindWindowController.shared
        let up = key(NSUpArrowFunctionKey), down = key(NSDownArrowFunctionKey)
        let left = key(NSLeftArrowFunctionKey), right = key(NSRightArrowFunctionKey)

        // App menu
        main.addItem(menu("Edit", [
            item("About Edit", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            sep,
            item("Settings…", #selector(PreferencesWindowController.showPreferences(_:)), ",", target: PreferencesWindowController.shared),
            sep,
            servicesItem(),
            sep,
            item("Hide Edit", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            sep,
            item("Quit Edit", #selector(NSApplication.terminate(_:)), "q"),
        ]))

        // File
        let recent = NSMenu(title: "Open Recent")
        recent.delegate = app
        recent.identifier = NSUserInterfaceItemIdentifier("recent")
        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recentItem.submenu = recent

        let reopen = NSMenu(title: "Reopen Using Encoding")
        for (i, e) in Encodings.common.enumerated() where !e.bom || e.encoding == .utf8 && !e.bom {
            reopen.addItem(item(e.name, #selector(MainWindowController.reopenWithEncoding(_:)), tag: i))
        }
        let reopenItem = NSMenuItem(title: "Reopen Using Encoding", action: nil, keyEquivalent: "")
        reopenItem.submenu = reopen

        main.addItem(menu("File", [
            item("New", #selector(NSDocumentController.newDocument(_:)), "n"),
            item("New Shell Worksheet", #selector(AppDelegate.newShellWorksheet(_:)), "n", [.command, .option], target: app),
            item("New Window", #selector(AppDelegate.newWindow(_:)), "n", [.command, .control], target: app),
            sep,
            item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"),
            item("Open Folder…", #selector(AppDelegate.openFolder(_:)), "o", [.command, .shift], target: app),
            item("Open File by Name…", #selector(QuickOpenController.showQuickOpen(_:)), "d", target: QuickOpenController.shared),
            recentItem,
            sep,
            item("Close", #selector(MainWindowController.closeCurrentDocument(_:)), "w"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
            item("Close All Documents", #selector(AppDelegate.closeAllDocuments(_:)), "w", [.command, .option], target: app),
            item("Close Folder", #selector(MainWindowController.closeFolder(_:))),
            sep,
            item("Save", #selector(NSDocument.save(_:)), "s"),
            item("Save As…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]),
            item("Save a Copy…", #selector(NSDocument.saveTo(_:)), "s", [.command, .shift, .option]),
            item("Save All", #selector(AppDelegate.saveAll(_:)), "s", [.command, .option], target: app),
            item("Revert to Saved", #selector(NSDocument.revertToSaved(_:))),
            reopenItem,
            sep,
            item("Move to New Window", #selector(MainWindowController.moveDocumentToNewWindow(_:))),
            item("Reveal in Finder", #selector(MainWindowController.revealInFinder(_:)), "r", [.command, .option]),
            item("Copy Path", #selector(MainWindowController.copyFilePath(_:)), "c", [.command, .control]),
            sep,
            item("Page Setup…", #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]),
            item("Print…", #selector(NSDocument.printDocument(_:)), "p"),
        ]))

        // Edit
        main.addItem(menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            sep,
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Delete", #selector(NSText.delete(_:))),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            item("Select Line", #selector(NSResponder.selectLine(_:)), "l"),
            sep,
            item("Duplicate", #selector(CodeTextView.duplicateLine(_:)), "d", [.command, .shift]),
            item("Delete Line", #selector(CodeTextView.deleteLine(_:)), "k", [.control, .shift]),
            item("Move Line Up", #selector(CodeTextView.moveLineUp(_:)), up, [.command, .control]),
            item("Move Line Down", #selector(CodeTextView.moveLineDown(_:)), down, [.command, .control]),
            item("Join Lines", #selector(CodeTextView.joinLines(_:)), "j", [.command, .control]),
            sep,
            submenu("Insert", [
                item("Date & Time", #selector(CodeTextView.insertDateTime(_:))),
                item("ISO Date", #selector(CodeTextView.insertISODate(_:))),
            ]),
            sep,
            item("Emoji & Symbols", #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control]),
        ]))

        // Text
        main.addItem(menu("Text", [
            submenu("Change Case", [
                item("UPPERCASE", #selector(CodeTextView.changeCaseUpper(_:)), "u", [.command, .control]),
                item("lowercase", #selector(CodeTextView.changeCaseLower(_:)), "l", [.command, .control]),
                item("Capitalize Words", #selector(CodeTextView.changeCaseTitle(_:))),
                item("Capitalize Sentences", #selector(CodeTextView.changeCaseSentence(_:))),
                item("Toggle Case", #selector(CodeTextView.changeCaseToggle(_:))),
            ]),
            sep,
            item("Shift Left", #selector(CodeTextView.shiftLeft(_:)), "["),
            item("Shift Right", #selector(CodeTextView.shiftRight(_:)), "]"),
            item("Un/Comment", #selector(CodeTextView.toggleComment(_:)), "/"),
            sep,
            item("Hard Wrap…", #selector(CodeTextView.hardWrap(_:)), "\\", [.command, .option]),
            item("Remove Line Breaks", #selector(CodeTextView.removeLineBreaks(_:))),
            sep,
            submenu("Sort Lines", [
                item("Ascending", #selector(CodeTextView.sortLinesAscending(_:))),
                item("Descending", #selector(CodeTextView.sortLinesDescending(_:))),
                item("Case-Insensitive", #selector(CodeTextView.sortLinesCaseInsensitive(_:))),
                item("Numerically", #selector(CodeTextView.sortLinesNumeric(_:))),
                item("By Length", #selector(CodeTextView.sortLinesByLength(_:))),
            ]),
            submenu("Process Duplicate Lines", [
                item("Remove Duplicates", #selector(CodeTextView.removeDuplicateLines(_:))),
                item("Keep Only Duplicates", #selector(CodeTextView.keepDuplicateLinesOnly(_:))),
            ]),
            item("Process Lines Containing…", #selector(CodeTextView.processLinesContaining(_:))),
            item("Reverse Lines", #selector(CodeTextView.reverseLines(_:))),
            item("Shuffle Lines", #selector(CodeTextView.shuffleLines(_:))),
            item("Delete Blank Lines", #selector(CodeTextView.deleteBlankLines(_:))),
            sep,
            item("Add Line Numbers", #selector(CodeTextView.addLineNumbers(_:))),
            item("Remove Line Numbers", #selector(CodeTextView.removeLineNumbers(_:))),
            item("Prefix/Suffix Lines…", #selector(CodeTextView.prefixSuffixLines(_:))),
            sep,
            item("Zap Gremlins", #selector(CodeTextView.zapGremlins(_:))),
            item("Convert to ASCII", #selector(CodeTextView.convertToASCII(_:))),
            item("Straighten Quotes", #selector(CodeTextView.straightenQuotes(_:))),
            item("Educate Quotes", #selector(CodeTextView.educateQuotes(_:))),
            item("Strip Trailing Whitespace", #selector(CodeTextView.stripTrailingWhitespace(_:))),
            item("Entab", #selector(CodeTextView.entab(_:))),
            item("Detab", #selector(CodeTextView.detab(_:))),
            sep,
            submenu("Encode & Decode", [
                item("URL Escape", #selector(CodeTextView.urlEscape(_:))),
                item("URL Unescape", #selector(CodeTextView.urlUnescape(_:))),
                item("Escape HTML Entities", #selector(CodeTextView.htmlEscape(_:))),
                item("Unescape HTML Entities", #selector(CodeTextView.htmlUnescape(_:))),
                item("Base64 Encode", #selector(CodeTextView.base64Encode(_:))),
                item("Base64 Decode", #selector(CodeTextView.base64Decode(_:))),
                item("ROT13", #selector(CodeTextView.rot13(_:))),
            ]),
            item("Reformat JSON", #selector(CodeTextView.reformatJSON(_:)), "j", [.command, .option, .shift]),
            item("Minify JSON", #selector(CodeTextView.minifyJSON(_:))),
            sep,
            item("Text Statistics", #selector(CodeTextView.textStatistics(_:)), "i", [.command, .shift]),
        ]))

        // View
        let langMenu = NSMenu(title: "Language")
        for l in Language.all { langMenu.addItem(item(l.name, #selector(EditorViewController.setLanguageFromMenu(_:)))) }
        let langItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        langItem.submenu = langMenu

        main.addItem(menu("View", [
            item("Show Sidebar", #selector(MainWindowController.toggleSidebarFromMenu(_:)), "s", [.command, .control]),
            item("Show Navigation Bar", #selector(EditorViewController.toggleNavigationBar(_:))),
            item("Show Status Bar", #selector(EditorViewController.toggleStatusBar(_:))),
            sep,
            item("Soft Wrap Text", #selector(EditorViewController.toggleSoftWrap(_:)), "w", [.command, .control]),
            item("Show Invisibles", #selector(EditorViewController.toggleInvisibles(_:)), "i", [.command, .option]),
            item("Show Line Numbers", #selector(EditorViewController.toggleLineNumbers(_:))),
            item("Highlight Current Line", #selector(EditorViewController.toggleHighlightLine(_:))),
            item("Show Page Guide", #selector(EditorViewController.togglePageGuide(_:))),
            item("Split Editor", #selector(EditorViewController.toggleSplitEditor(_:)), "e", [.command, .control]),
            sep,
            langItem,
            sep,
            item("Bigger Text", #selector(AppDelegate.biggerText(_:)), "+", target: app),
            item("Smaller Text", #selector(AppDelegate.smallerText(_:)), "-", target: app),
            item("Default Text Size", #selector(AppDelegate.defaultTextSize(_:)), "0", target: app),
            sep,
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ]))

        // Search
        main.addItem(menu("Search", [
            item("Find…", #selector(FindWindowController.showFindWindow(_:)), "f", target: find),
            item("Multi-File Search…", #selector(FindWindowController.showMultiFileSearch(_:)), "f", [.command, .shift], target: find),
            liveSearchItem(),
            sep,
            item("Find Next", #selector(FindWindowController.menuFindNext(_:)), "g", target: find),
            item("Find Previous", #selector(FindWindowController.menuFindPrevious(_:)), "g", [.command, .shift], target: find),
            item("Find Selection", #selector(FindWindowController.menuFindSelectionNext(_:)), "h", [.command, .control], target: find),
            item("Find All", #selector(FindWindowController.findAll(_:)), "g", [.command, .option], target: find),
            sep,
            item("Replace", #selector(FindWindowController.replace(_:)), "=", target: find),
            item("Replace & Find Next", #selector(FindWindowController.replaceAndFind(_:)), "=", [.command, .option], target: find),
            item("Replace All", #selector(FindWindowController.replaceAll(_:)), "=", [.command, .control], target: find),
            sep,
            item("Use Selection for Find", #selector(FindWindowController.useSelectionForFind(_:)), "e", target: find),
            item("Use Selection for Replace", #selector(FindWindowController.useSelectionForReplace(_:)), "e", [.command, .option], target: find),
        ]))

        // Go
        let functions = NSMenu(title: "Functions")
        functions.delegate = app
        functions.identifier = NSUserInterfaceItemIdentifier("functions")
        let functionsItem = NSMenuItem(title: "Functions", action: nil, keyEquivalent: "")
        functionsItem.submenu = functions

        main.addItem(menu("Go", [
            item("Line Number…", #selector(CodeTextView.goToLine(_:)), "j"),
            functionsItem,
            item("Next Function", #selector(EditorViewController.nextFunction(_:)), down, [.control, .option]),
            item("Previous Function", #selector(EditorViewController.previousFunction(_:)), up, [.control, .option]),
            sep,
            item("Balance", #selector(CodeTextView.balance(_:)), "b"),
            sep,
            item("Next Document", #selector(MainWindowController.selectNextDocument(_:)), right, [.command, .option]),
            item("Previous Document", #selector(MainWindowController.selectPreviousDocument(_:)), left, [.command, .option]),
        ]))

        // Markup
        main.addItem(menu("Markup", [
            item("Preview in Window", #selector(EditorViewController.showMarkupPreview(_:)), "p", [.command, .control]),
            item("Convert Markdown to HTML Document", #selector(EditorViewController.markdownToHTML(_:))),
            sep,
            item("Bold", #selector(CodeTextView.markupBold(_:)), "b", [.command, .control]),
            item("Italic", #selector(CodeTextView.markupItalic(_:)), "i", [.command, .control]),
            item("Code", #selector(CodeTextView.markupCode(_:)), "k", [.command, .control]),
            item("Link…", #selector(CodeTextView.markupLink(_:)), "l", [.command, .option]),
            submenu("Heading", (1...6).map { item("Heading \($0)", #selector(CodeTextView.markupHeading(_:)), "\($0)", [.command, .control], tag: $0) }),
            item("Paragraph", #selector(CodeTextView.markupParagraph(_:))),
            item("List Item", #selector(CodeTextView.markupListItem(_:))),
            item("Blockquote", #selector(CodeTextView.markupBlockquote(_:))),
            sep,
            item("Wrap in Tag…", #selector(CodeTextView.markupWrapInTag(_:)), "t", [.command, .control]),
            item("Close Current Tag", #selector(CodeTextView.closeCurrentTag(_:)), ".", [.command, .option]),
        ]))

        // #! (script) menu
        main.addItem(menu("#!", [
            item("Run", #selector(EditorViewController.runScript(_:)), "r"),
            item("Run Line in Shell", #selector(EditorViewController.executeLineInShell(_:)), "\r"),
            item("Show Script Output", #selector(OutputWindowController.showOutput(_:)), target: OutputWindowController.shared),
            sep,
            item("New Shell Worksheet", #selector(AppDelegate.newShellWorksheet(_:)), target: app),
        ]))

        // Tools
        main.addItem(menu("Tools", [
            item("Compare Two Front Documents", #selector(AppDelegate.compareFront(_:)), "c", [.command, .option, .shift], target: app),
            item("Compare Against Saved Version", #selector(EditorViewController.compareAgainstSaved(_:))),
            item("Compare Files…", #selector(AppDelegate.compareFiles(_:)), target: app),
            sep,
            item("Scratchpad", #selector(ScratchpadWindowController.showScratchpad(_:)), "y", [.command, .control], target: ScratchpadWindowController.shared),
        ]))

        // Clippings
        let clippings = NSMenu(title: "Clippings")
        clippings.delegate = ClippingsManager.shared
        let clipItem = NSMenuItem(title: "Clippings", action: nil, keyEquivalent: "")
        clipItem.submenu = clippings
        main.addItem(clipItem)

        // Window
        let windowMenuItem = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            sep,
            item("Scratchpad", #selector(ScratchpadWindowController.showScratchpad(_:)), target: ScratchpadWindowController.shared),
            item("Script Output", #selector(OutputWindowController.showOutput(_:)), target: OutputWindowController.shared),
            sep,
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        main.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenuItem.submenu

        // Help
        let helpItem = menu("Help", [
            item("Edit Quick Reference", #selector(AppDelegate.showHelp(_:)), "?", target: app),
        ])
        main.addItem(helpItem)
        NSApp.helpMenu = helpItem.submenu

        return main
    }

    private static func servicesItem() -> NSMenuItem {
        let services = NSMenu(title: "Services")
        NSApp.servicesMenu = services
        let i = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        i.submenu = services
        return i
    }

    private static func liveSearchItem() -> NSMenuItem {
        let i = item("Live Search", #selector(NSTextView.performTextFinderAction(_:)), "f", [.command, .option])
        i.tag = NSTextFinder.Action.showFindInterface.rawValue
        return i
    }
}
