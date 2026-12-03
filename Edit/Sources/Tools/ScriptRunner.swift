import AppKit

/// Shows output from scripts run with the #! (Run) command.
@MainActor
final class OutputWindowController: NSWindowController {
    static let shared = OutputWindowController()
    private let textView = NSTextView()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 420),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Script Output"
        window.isRestorable = false
        super.init(window: window)
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 6, height: 6)
        window.contentView = scroll
        window.setFrameAutosaveName("ScriptOutput")
        textViewRef = tv
    }

    private var textViewRef: NSTextView!

    required init?(coder: NSCoder) { fatalError() }

    func append(_ s: String, color: NSColor = .labelColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: color]
        textViewRef.textStorage?.append(NSAttributedString(string: s, attributes: attrs))
        textViewRef.scrollToEndOfDocument(nil)
    }

    func clear() { textViewRef.string = "" }

    @objc func showOutput(_ sender: Any?) { showWindow(nil) }
}

@MainActor
enum ScriptRunner {
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        env["PATH"] = (extra + current).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ":")
        env["TERM"] = "dumb"
        return env
    }

    /// Runs the document as a script, choosing the interpreter from the #! line or the language.
    static func run(document doc: TextDocument) {
        let text = doc.storage.string
        var command: [String]
        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        if firstLine.hasPrefix("#!") {
            command = firstLine.dropFirst(2).trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        } else if let i = doc.language.interpreter {
            command = i
        } else {
            Prompt.info("Can't run this document", "Add a #! line (for example #!/bin/zsh) or set the language to one that can be run, such as Python, Ruby, Perl, Shell, JavaScript or Swift.", window: MainWindowController.owner(of: doc)?.window)
            return
        }
        // Run the saved file if it's up to date; otherwise a temporary copy.
        let scriptURL: URL
        if let url = doc.fileURL, !doc.isDocumentEdited {
            scriptURL = url
        } else {
            let ext = doc.fileURL?.pathExtension ?? (doc.language.extensions.first ?? "txt")
            scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("edit-run-\(UUID().uuidString).\(ext)")
            do { try text.write(to: scriptURL, atomically: true, encoding: .utf8) } catch {
                NSApp.presentError(error)
                return
            }
        }
        let name = doc.displayName ?? "Untitled"
        let out = OutputWindowController.shared
        out.showWindow(nil)
        out.append("▶︎ \(name) — \(command.joined(separator: " ")) — \(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium))\n", color: .secondaryLabelColor)

        let p = Process()
        let exe = command.removeFirst()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = command + [scriptURL.path]
        p.environment = environment
        p.currentDirectoryURL = doc.fileURL?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return }
            DispatchQueue.main.async { out.append(s) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return }
            DispatchQueue.main.async { out.append(s, color: .systemRed) }
        }
        let start = Date()
        p.terminationHandler = { proc in
            let status = proc.terminationStatus
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let secs = String(format: "%.2f", Date().timeIntervalSince(start))
                out.append("■ exited with status \(status) in \(secs)s\n\n", color: status == 0 ? .secondaryLabelColor : .systemRed)
                if scriptURL.lastPathComponent.hasPrefix("edit-run-") { try? FileManager.default.removeItem(at: scriptURL) }
            }
        }
        do {
            try p.run()
        } catch {
            out.append("Couldn't start \(exe): \(error.localizedDescription)\n", color: .systemRed)
        }
    }

    /// Worksheet-style: runs the current line (or selection) in zsh and inserts the output below it.
    static func executeLine(in tv: CodeTextView, directory: URL?) {
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let range = sel.length > 0 ? sel : ns.lineRange(for: NSRange(location: sel.location, length: 0))
        var command = ns.substring(with: range)
        if command.hasSuffix("\n") { command.removeLast() }
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { NSSound.beep(); return }
        let insertAt = NSMaxRange(range)
        let endsWithNewline = ns.substring(with: range).hasSuffix("\n")

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", command]
        p.environment = environment
        p.currentDirectoryURL = directory ?? FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        DispatchQueue.global(qos: .userInitiated).async {
            var output = ""
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                output = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            } catch {
                output = "error: \(error.localizedDescription)\n"
            }
            DispatchQueue.main.async {
                var text = LineEnding.normalize(output)
                if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
                let at = min(insertAt, (tv.string as NSString).length)
                let insertion = (endsWithNewline || at == 0 ? "" : "\n") + text
                tv.replaceText(in: NSRange(location: at, length: 0), with: insertion, select: false)
                tv.setSelectedRange(NSRange(location: at + (insertion as NSString).length, length: 0))
                tv.scrollRangeToVisible(tv.selectedRange())
            }
        }
    }
}
