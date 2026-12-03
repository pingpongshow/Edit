import AppKit

@MainActor
final class PreferencesWindowController: NSWindowController, NSFontChanging, NSWindowDelegate {
    static let shared = PreferencesWindowController()

    private let fontLabel = NSTextField(labelWithString: "")
    private let themePopup = NSPopUpButton()
    private let tabField = NSTextField()
    private let tabStepper = NSStepper()
    private let guideField = NSTextField()
    private let encodingPopup = NSPopUpButton()
    private let lineEndingPopup = NSPopUpButton()
    private var checks: [(NSButton, ReferenceWritableKeyPath<Preferences, Bool>)] = []

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Edit Settings"
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        build()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func check(_ title: String, _ kp: ReferenceWritableKeyPath<Preferences, Bool>) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: self, action: #selector(checkChanged(_:)))
        checks.append((b, kp))
        return b
    }

    private func section(_ title: String) -> NSTextField {
        let t = NSTextField(labelWithString: title)
        t.font = .boldSystemFont(ofSize: 13)
        return t
    }

    private func build() {
        let p = Preferences.shared
        let chooseFont = NSButton(title: "Select…", target: self, action: #selector(chooseFont(_:)))
        let resetFont = NSButton(title: "Default", target: self, action: #selector(resetFont(_:)))
        let fontRow = NSStackView(views: [fontLabel, chooseFont, resetFont])

        themePopup.addItem(withTitle: "Automatic (Classic / Midnight)")
        themePopup.menu?.addItem(.separator())
        for t in Theme.all { themePopup.addItem(withTitle: t.name) }
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))

        tabField.integerValue = p.tabWidth
        tabField.alignment = .right
        tabField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        tabField.target = self
        tabField.action = #selector(tabChanged(_:))
        tabStepper.minValue = 1
        tabStepper.maxValue = 16
        tabStepper.integerValue = p.tabWidth
        tabStepper.target = self
        tabStepper.action = #selector(tabStepped(_:))
        let tabRow = NSStackView(views: [tabField, tabStepper, check("Insert spaces for tabs", \.insertSpaces)])

        guideField.integerValue = p.pageGuideColumn
        guideField.alignment = .right
        guideField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        guideField.target = self
        guideField.action = #selector(guideChanged(_:))
        let guideRow = NSStackView(views: [check("Show page guide at column", \.showPageGuide), guideField])

        for e in Encodings.common where !e.bom || e.encoding == .utf8 { encodingPopup.addItem(withTitle: e.name); encodingPopup.lastItem?.representedObject = e.encoding.rawValue }
        encodingPopup.target = self
        encodingPopup.action = #selector(encodingChanged(_:))
        for le in LineEnding.allCases { lineEndingPopup.addItem(withTitle: le.title) }
        lineEndingPopup.target = self
        lineEndingPopup.action = #selector(lineEndingChanged(_:))

        let grid = NSGridView(views: [
            [section("Appearance"), NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "Font:"), fontRow],
            [NSTextField(labelWithString: "Color scheme:"), themePopup],
            [NSGridCell.emptyContentView, check("Show line numbers", \.showLineNumbers)],
            [NSGridCell.emptyContentView, check("Highlight current line", \.highlightCurrentLine)],
            [NSGridCell.emptyContentView, check("Show invisible characters", \.showInvisibles)],
            [NSGridCell.emptyContentView, guideRow],
            [NSGridCell.emptyContentView, check("Show navigation bar", \.showNavBar)],
            [NSGridCell.emptyContentView, check("Show status bar", \.showStatusBar)],
            [section("Editing"), NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "Tab width:"), tabRow],
            [NSGridCell.emptyContentView, check("Soft wrap text", \.softWrap)],
            [NSGridCell.emptyContentView, check("Auto-indent", \.autoIndent)],
            [NSGridCell.emptyContentView, check("Auto-pair brackets and quotes", \.autoPair)],
            [NSGridCell.emptyContentView, check("Balance brackets while typing", \.balanceWhileTyping)],
            [section("Files"), NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "New document encoding:"), encodingPopup],
            [NSTextField(labelWithString: "New document line breaks:"), lineEndingPopup],
            [NSGridCell.emptyContentView, check("Strip trailing whitespace when saving", \.stripTrailingOnSave)],
            [NSGridCell.emptyContentView, check("Ensure file ends with a line break", \.ensureTrailingNewline)],
            [NSGridCell.emptyContentView, check("Open documents in the front window", \.openInFrontWindow)],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for r in [0, 9, 15] {
            grid.row(at: r).topPadding = r == 0 ? 0 : 10
            grid.row(at: r).mergeCells(in: NSRange(location: 0, length: 2))
            grid.row(at: r).cell(at: 0).xPlacement = .leading
        }
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        window?.contentView = content
        refresh()
    }

    private func refresh() {
        let p = Preferences.shared
        let f = p.font
        fontLabel.stringValue = "\(f.displayName ?? f.fontName) \(Int(f.pointSize)) pt"
        if let i = Theme.all.firstIndex(where: { $0.name == p.themeName }) { themePopup.selectItem(at: i + 2) } else { themePopup.selectItem(at: 0) }
        for (b, kp) in checks { b.state = p[keyPath: kp] ? .on : .off }
        tabField.integerValue = p.tabWidth
        tabStepper.integerValue = p.tabWidth
        guideField.integerValue = p.pageGuideColumn
        if let item = encodingPopup.itemArray.first(where: { ($0.representedObject as? UInt) == p.defaultEncoding.rawValue }) {
            encodingPopup.select(item)
        }
        lineEndingPopup.selectItem(withTitle: p.defaultLineEnding.title)
    }

    @objc func showPreferences(_ sender: Any?) {
        refresh()
        showWindow(nil)
    }

    @objc private func checkChanged(_ sender: NSButton) {
        guard let (_, kp) = checks.first(where: { $0.0 === sender }) else { return }
        Preferences.shared[keyPath: kp] = sender.state == .on
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        Preferences.shared.themeName = i >= 2 ? Theme.all[i - 2].name : "Automatic"
    }

    @objc private func tabChanged(_ sender: NSTextField) {
        Preferences.shared.tabWidth = sender.integerValue
        tabStepper.integerValue = Preferences.shared.tabWidth
    }

    @objc private func tabStepped(_ sender: NSStepper) {
        Preferences.shared.tabWidth = sender.integerValue
        tabField.integerValue = Preferences.shared.tabWidth
    }

    @objc private func guideChanged(_ sender: NSTextField) {
        Preferences.shared.pageGuideColumn = sender.integerValue
    }

    @objc private func encodingChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? UInt {
            Preferences.shared.defaultEncoding = String.Encoding(rawValue: raw)
        }
    }

    @objc private func lineEndingChanged(_ sender: NSPopUpButton) {
        Preferences.shared.defaultLineEnding = LineEnding.allCases[max(0, sender.indexOfSelectedItem)]
    }

    @objc private func chooseFont(_ sender: Any?) {
        let fm = NSFontManager.shared
        fm.target = self
        fm.setSelectedFont(Preferences.shared.font, isMultiple: false)
        fm.orderFrontFontPanel(self)
    }

    @objc private func resetFont(_ sender: Any?) {
        Preferences.shared.fontName = ""
        Preferences.shared.fontSize = 13
        refresh()
    }

    func changeFont(_ sender: NSFontManager?) {
        guard let fm = sender else { return }
        let newFont = fm.convert(Preferences.shared.font)
        Preferences.shared.setFont(newFont)
        refresh()
    }

    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        [.face, .size, .collection]
    }
}
