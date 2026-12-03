import AppKit

/// Layout manager that can draw invisible characters (tabs, spaces, line endings).
final class InvisiblesLayoutManager: NSLayoutManager {
    var showInvisibles = false
    var invisibleColor: NSColor = .tertiaryLabelColor

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if showInvisibles, let storage = textStorage {
            let str = storage.string as NSString
            let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            let font = (storage.length > 0 ? storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil)
                ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: invisibleColor]
            let tab = NSAttributedString(string: "▸", attributes: attrs)
            let nl = NSAttributedString(string: "¬", attributes: attrs)
            let sp = NSAttributedString(string: "·", attributes: attrs)
            let other = NSAttributedString(string: "◆", attributes: [.font: font, .foregroundColor: NSColor.systemRed.withAlphaComponent(0.8)])
            let end = min(NSMaxRange(charRange), str.length)
            var i = charRange.location
            while i < end {
                let c = str.character(at: i)
                let sym: NSAttributedString?
                switch c {
                case 9: sym = tab
                case 10: sym = nl
                case 32: sym = sp
                case 0xA0, 0x200B, 0xFEFF, 0x2028, 0x2029: sym = other
                default: sym = (c < 32) ? other : nil
                }
                if let sym = sym {
                    let g = glyphIndexForCharacter(at: i)
                    if g < numberOfGlyphs {
                        let lineRect = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                        let loc = location(forGlyphAt: g)
                        let p = NSPoint(x: origin.x + lineRect.minX + loc.x,
                                        y: origin.y + lineRect.minY + loc.y - font.ascender)
                        sym.draw(at: p)
                    }
                }
                i += 1
            }
        }
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
    }
}

/// Line-number gutter.
@MainActor
final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    let lineIndex: LineIndex
    var theme: Theme = .classic { didSet { needsDisplay = true } }
    private var observers: [NSObjectProtocol] = []

    init(textView: NSTextView, scrollView: NSScrollView, lineIndex: LineIndex) {
        self.textView = textView
        self.lineIndex = lineIndex
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSText.didChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.textDidChange() }
        })
        observers.append(nc.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        })
        scrollView.contentView.postsBoundsChangedNotifications = true
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        })
    }

    required init(coder: NSCoder) { fatalError() }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    override var isFlipped: Bool { true }

    private var gutterFont: NSFont {
        let size = max(9, (textView?.font?.pointSize ?? 12) - 2)
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    func textDidChange() {
        updateThickness()
        needsDisplay = true
    }

    func updateThickness() {
        let digits = max(3, String(lineIndex.lineCount).count)
        let w = ("8" as NSString).size(withAttributes: [.font: gutterFont]).width
        let t = ceil(CGFloat(digits) * w + 18)
        if abs(t - ruleThickness) > 0.5 { ruleThickness = t }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        theme.gutterBackground.setFill()
        bounds.fill()
        theme.gutterText.withAlphaComponent(0.25).setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()

        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let visible = tv.visibleRect
        let glyphRange = lm.glyphRange(forBoundingRect: visible, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let starts = lineIndex.starts
        let length = tv.string.utf16.count
        let caretLine = lineIndex.lineIndex(at: tv.selectedRange().location)
        let font = gutterFont
        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.gutterText]
        let current: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold), .foregroundColor: theme.text]
        let origin = tv.textContainerOrigin

        var line = lineIndex.lineIndex(at: charRange.location)
        var lastY: CGFloat = -1
        while line < starts.count {
            let charIndex = starts[line]
            if charIndex > NSMaxRange(charRange) { break }
            var lineRect: NSRect
            if charIndex >= length {
                lineRect = lm.extraLineFragmentRect
                if lineRect.isEmpty && length > 0 { break }
            } else {
                let g = lm.glyphIndexForCharacter(at: charIndex)
                lineRect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil, withoutAdditionalLayout: true)
            }
            let yInText = lineRect.minY + origin.y
            let y = convert(NSPoint(x: 0, y: yInText), from: tv).y
            if y != lastY {
                let label = "\(line + 1)" as NSString
                let attrs = line == caretLine ? current : normal
                let size = label.size(withAttributes: attrs)
                let fontHeight = (tv.font?.ascender ?? 10) - (tv.font?.descender ?? -3)
                let baselineAdjust = max(0, (min(lineRect.height, fontHeight + 4) - size.height) / 2)
                label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y + baselineAdjust), withAttributes: attrs)
                lastY = y
            }
            line += 1
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let p = tv.convert(event.locationInWindow, from: nil)
        let point = NSPoint(x: 0, y: p.y - tv.textContainerOrigin.y)
        let g = lm.glyphIndex(for: point, in: tc)
        let ci = lm.characterIndexForGlyph(at: g)
        let ns = tv.string as NSString
        var range = ns.lineRange(for: NSRange(location: min(ci, ns.length), length: 0))
        if event.modifierFlags.contains(.shift) {
            range = NSUnionRange(range, tv.selectedRange())
        }
        tv.setSelectedRange(range)
        tv.window?.makeFirstResponder(tv)
    }
}

/// One scrolling text view (with gutter) attached to a shared text storage.
@MainActor
final class EditorPane {
    let scrollView: NSScrollView
    let textView: CodeTextView
    let ruler: LineNumberRulerView
    let layoutManager: InvisiblesLayoutManager
    let container: NSTextContainer
    private weak var storage: NSTextStorage?

    init(storage: NSTextStorage, lineIndex: LineIndex) {
        self.storage = storage
        layoutManager = InvisiblesLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        textView = CodeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.configureCommon()
        textView.typingAttributes = TextDocument.baseAttributes()

        scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.documentView = textView
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        ruler = LineNumberRulerView(textView: textView, scrollView: scrollView, lineIndex: lineIndex)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        ruler.updateThickness()
    }

    func detach() {
        storage?.removeLayoutManager(layoutManager)
    }

    func setSoftWrap(_ wrap: Bool) {
        if wrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            container.widthTracksTextView = true
            let w = scrollView.contentSize.width
            container.size = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
            textView.setFrameSize(NSSize(width: w, height: textView.frame.height))
        } else {
            scrollView.hasHorizontalScroller = true
            container.widthTracksTextView = false
            container.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = []
        }
        textView.needsDisplay = true
    }

    func apply(theme: Theme, showLineNumbers: Bool, showInvisibles: Bool, highlightLine: Bool, pageGuide: Bool) {
        let p = Preferences.shared
        textView.applyTheme(theme)
        textView.typingAttributes = TextDocument.baseAttributes()
        textView.font = p.font
        textView.highlightCurrentLine = highlightLine
        textView.showPageGuide = pageGuide
        textView.pageGuideColumn = p.pageGuideColumn
        textView.tabWidth = p.tabWidth
        textView.insertSpacesForTab = p.insertSpaces
        textView.autoIndent = p.autoIndent
        textView.autoPair = p.autoPair
        textView.balanceWhileTyping = p.balanceWhileTyping
        scrollView.backgroundColor = theme.background
        scrollView.rulersVisible = showLineNumbers
        ruler.theme = theme
        ruler.updateThickness()
        layoutManager.showInvisibles = showInvisibles
        layoutManager.invisibleColor = theme.invisible
        textView.needsDisplay = true
    }
}
