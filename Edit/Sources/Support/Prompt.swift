import AppKit

@MainActor
enum Prompt {
    /// Asks for a single line of text.
    static func text(title: String, message: String = "", defaultValue: String = "", ok: String = "OK",
                     window: NSWindow?, completion: @escaping (String) -> Void) {
        form(title: title, message: message, fields: [("", defaultValue)], ok: ok, window: window) { values in
            completion(values[0])
        }
    }

    /// Asks for several labeled values. `extra` is an optional view placed below the fields.
    static func form(title: String, message: String = "", fields: [(String, String)], extra: NSView? = nil,
                     ok: String = "OK", window: NSWindow?, completion: @escaping ([String]) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")

        var textFields: [NSTextField] = []
        var rows: [[NSView]] = []
        for (label, value) in fields {
            let tf = NSTextField(string: value)
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.widthAnchor.constraint(equalToConstant: label.isEmpty ? 320 : 240).isActive = true
            textFields.append(tf)
            if label.isEmpty {
                rows.append([tf])
            } else {
                rows.append([NSTextField(labelWithString: label), tf])
            }
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        if fields.allSatisfy({ !$0.0.isEmpty }) {
            grid.column(at: 0).xPlacement = .trailing
        }
        let stack = NSStackView(views: [grid] + (extra.map { [$0] } ?? []))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = textFields.first

        let handler: (NSApplication.ModalResponse) -> Void = { r in
            if r == .alertFirstButtonReturn { completion(textFields.map { $0.stringValue }) }
        }
        if let w = window, w.isVisible {
            alert.beginSheetModal(for: w, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }

    static func info(_ title: String, _ message: String, window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let w = window, w.isVisible { alert.beginSheetModal(for: w) } else { alert.runModal() }
    }

    static func confirm(_ title: String, _ message: String, ok: String, window: NSWindow?, completion: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        let handler: (NSApplication.ModalResponse) -> Void = { r in if r == .alertFirstButtonReturn { completion() } }
        if let w = window, w.isVisible { alert.beginSheetModal(for: w, completionHandler: handler) } else { handler(alert.runModal()) }
    }
}
