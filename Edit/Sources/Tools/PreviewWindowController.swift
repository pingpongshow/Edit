import AppKit
import WebKit

/// Live preview of HTML / Markdown documents.
@MainActor
final class PreviewWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
    private static var previews: [ObjectIdentifier: PreviewWindowController] = [:]

    private weak var sourceDocument: TextDocument?
    private let webView: WKWebView
    private var observer: NSObjectProtocol?
    private var pending: DispatchWorkItem?
    private var savedScroll: Double = 0
    private let tempURL: URL

    static func show(for doc: TextDocument) {
        if let p = previews[ObjectIdentifier(doc)] {
            p.showWindow(nil)
            p.refresh()
            return
        }
        let p = PreviewWindowController(document: doc)
        previews[ObjectIdentifier(doc)] = p
        p.showWindow(nil)
    }

    static func closePreview(for doc: TextDocument) {
        previews[ObjectIdentifier(doc)]?.close()
    }

    init(document: TextDocument) {
        self.sourceDocument = document
        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: .zero, configuration: config)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("EditPreview", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempURL = dir.appendingPathComponent(UUID().uuidString + ".html")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        window.contentView = webView
        webView.navigationDelegate = self
        if let main = MainWindowController.owner(of: document)?.window {
            window.setFrameTopLeftPoint(NSPoint(x: main.frame.maxX - 200, y: main.frame.maxY - 40))
        } else {
            window.center()
        }
        updateTitle()
        observer = NotificationCenter.default.addObserver(forName: .documentTextChanged, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() {
        window?.title = "Preview: " + (sourceDocument?.displayName ?? "Untitled")
    }

    private func scheduleRefresh() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    func refresh() {
        guard let doc = sourceDocument else { return }
        updateTitle()
        let text = doc.storage.string
        var html: String
        switch doc.language.style {
        case .markdown:
            html = Markdown.wrapPage(Markdown.toHTML(text), title: doc.displayName ?? "Preview")
        case .markup:
            html = text
        default:
            html = Markdown.wrapPage("<pre>" + TextTransforms.htmlEscape(text) + "</pre>", title: doc.displayName ?? "Preview")
        }
        if let base = doc.fileURL?.deletingLastPathComponent() {
            let baseTag = "<base href=\"\(base.absoluteString)\">"
            if let r = html.range(of: "<head>", options: .caseInsensitive) {
                html.insert(contentsOf: baseTag, at: r.upperBound)
            } else {
                html = baseTag + html
            }
        }
        webView.evaluateJavaScript("window.scrollY") { [weak self] v, _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.savedScroll = (v as? Double) ?? self.savedScroll
                do {
                    try html.write(to: self.tempURL, atomically: true, encoding: .utf8)
                    self.webView.loadFileURL(self.tempURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                } catch {
                    self.webView.loadHTMLString(html, baseURL: doc.fileURL?.deletingLastPathComponent())
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.scrollTo(0, \(savedScroll))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                             decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, url.scheme?.hasPrefix("http") == true {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func windowWillClose(_ notification: Notification) {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        try? FileManager.default.removeItem(at: tempURL)
        if let key = PreviewWindowController.previews.first(where: { $0.value === self })?.key {
            PreviewWindowController.previews.removeValue(forKey: key)
        }
    }
}
