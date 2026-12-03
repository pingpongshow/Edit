import AppKit

/// Pure, thread-safe tokenizer used for syntax coloring.
enum SyntaxScanner {
    static func tokens(for text: NSString, language: Language) -> [Token] {
        let len = text.length
        if len == 0 { return [] }
        var out: [Token] = []
        out.reserveCapacity(len / 8)
        let full = NSRange(location: 0, length: len)
        let str = text as String

        for (re, kind) in language.preRules {
            re.enumerateMatches(in: str, options: [], range: full) { m, _, _ in
                if let m = m, m.range.length > 0 { out.append(Token(range: m.range, kind: kind)) }
            }
        }

        switch language.style {
        case .code:
            var buf = [unichar](repeating: 0, count: len)
            text.getCharacters(&buf, range: full)
            scanCode(buf, language, from: 0, to: len, &out)
        case .markup:
            var buf = [unichar](repeating: 0, count: len)
            text.getCharacters(&buf, range: full)
            scanMarkup(buf, isHTML: language.name == "HTML", &out)
        case .markdown:
            scanMarkdown(str, full, &out)
        case .plain:
            break
        }

        for (re, kind) in language.postRules {
            re.enumerateMatches(in: str, options: [], range: full) { m, _, _ in
                if let m = m, m.range.length > 0 { out.append(Token(range: m.range, kind: kind)) }
            }
        }
        return out
    }

    @inline(__always) static func isIdentStart(_ c: unichar) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
    }

    @inline(__always) static func isIdent(_ c: unichar) -> Bool {
        isIdentStart(c) || (c >= 48 && c <= 57)
    }

    @inline(__always) static func isDigit(_ c: unichar) -> Bool { c >= 48 && c <= 57 }

    @inline(__always) static func matches(_ s: [unichar], _ i: Int, _ pat: [unichar], _ end: Int) -> Bool {
        if i + pat.count > end { return false }
        for k in 0..<pat.count where s[i + k] != pat[k] { return false }
        return true
    }

    static func scanCode(_ s: [unichar], _ lang: Language, from start: Int, to end: Int, _ out: inout [Token]) {
        var i = start
        var atLineStart = true
        let lc = lang.lineCommentUnits
        while i < end {
            let c = s[i]
            if c == 10 { atLineStart = true; i += 1; continue }
            if c == 32 || c == 9 || c == 13 { i += 1; continue }

            // Block comment
            if let bs = lang.blockStartUnits, let be = lang.blockEndUnits, matches(s, i, bs, end) {
                var j = i + bs.count
                var found = false
                while j < end {
                    if matches(s, j, be, end) { j += be.count; found = true; break }
                    j += 1
                }
                if !found { j = end }
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .comment))
                i = j
                atLineStart = false
                continue
            }

            // Line comment
            var isLineComment = false
            for pat in lc where matches(s, i, pat, end) {
                if lang.hashCommentNeedsSpace && pat == [35] && i > 0 {
                    let p = s[i - 1]
                    if !(p == 32 || p == 9 || p == 10 || p == 59) { continue }
                }
                isLineComment = true
                break
            }
            if isLineComment {
                var j = i
                while j < end && s[j] != 10 { j += 1 }
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .comment))
                i = j
                continue
            }

            // Preprocessor directive
            if atLineStart, let p = lang.preprocessorChar, c == p {
                var j = i
                while j < end {
                    if s[j] == 10 {
                        if j > 0 && s[j - 1] == 92 { j += 1; continue }
                        break
                    }
                    j += 1
                }
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .preprocessor))
                i = j
                continue
            }
            atLineStart = false

            // Triple-quoted strings
            if lang.tripleQuotes && (c == 34 || c == 39) && i + 2 < end && s[i + 1] == c && s[i + 2] == c {
                var j = i + 3
                var found = false
                while j < end {
                    if s[j] == 92 { j += 2; continue }
                    if s[j] == c && j + 2 < end && s[j + 1] == c && s[j + 2] == c { j += 3; found = true; break }
                    j += 1
                }
                if !found { j = end }
                j = min(j, end)
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .string))
                i = j
                continue
            }

            // Strings
            if lang.stringDelimiters.contains(c) {
                let allowNewline = c == 96 || lang.multilineStrings
                var j = i + 1
                while j < end {
                    let d = s[j]
                    if d == 92 { j += 2; continue }
                    if d == c { j += 1; break }
                    if d == 10 && !allowNewline { break }
                    j += 1
                }
                j = min(j, end)
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .string))
                i = j
                continue
            }

            // Numbers
            if isDigit(c) || (c == 46 && i + 1 < end && isDigit(s[i + 1])) {
                if i == 0 || !isIdent(s[i - 1]) {
                    var j = i + 1
                    while j < end {
                        let d = s[j]
                        if isIdent(d) { j += 1; continue }
                        if d == 46 && j + 1 < end && isDigit(s[j + 1]) { j += 1; continue }
                        break
                    }
                    out.append(Token(range: NSRange(location: i, length: j - i), kind: .number))
                    i = j
                    continue
                }
            }

            // Variables ($foo, ${foo}, @ivar)
            if let vp = lang.variablePrefix, c == vp, i + 1 < end, isIdentStart(s[i + 1]) || s[i + 1] == 123 || (vp == 36 && isDigit(s[i + 1])) {
                var j = i + 1
                if s[j] == 123 {
                    while j < end && s[j] != 125 && s[j] != 10 { j += 1 }
                    if j < end && s[j] == 125 { j += 1 }
                } else {
                    while j < end && isIdent(s[j]) { j += 1 }
                }
                out.append(Token(range: NSRange(location: i, length: j - i), kind: .variable))
                i = j
                continue
            }

            // Identifiers, keywords, attributes
            if isIdentStart(c) || ((c == 64 || c == 33) && i + 1 < end && isIdentStart(s[i + 1])) {
                var j = i + 1
                while j < end && isIdent(s[j]) { j += 1 }
                if j < end && s[j] == 63 && lang.name == "Ruby" { j += 1 }
                let word = String(utf16CodeUnits: Array(s[i..<j]), count: j - i)
                let key = lang.caseInsensitive ? word.lowercased() : word
                var kind: TokenKind?
                if lang.keywords.contains(key) {
                    kind = .keyword
                } else if c == 64 {
                    kind = .preprocessor
                } else if c == 33 {
                    kind = nil
                } else if lang.types.contains(word) {
                    kind = .type
                } else if lang.capitalizedAreTypes && c >= 65 && c <= 90 {
                    kind = .type
                }
                if let k = kind { out.append(Token(range: NSRange(location: i, length: j - i), kind: k)) }
                i = j
                continue
            }
            i += 1
        }
    }

    static func scanMarkup(_ s: [unichar], isHTML: Bool, _ out: inout [Token]) {
        let end = s.count
        var i = 0
        func startsWith(_ str: String, at k: Int, caseInsensitive: Bool = false) -> Bool {
            let u = Array(str.utf16)
            if k + u.count > end { return false }
            for n in 0..<u.count {
                var a = s[k + n]
                var b = u[n]
                if caseInsensitive {
                    if a >= 65 && a <= 90 { a += 32 }
                    if b >= 65 && b <= 90 { b += 32 }
                }
                if a != b { return false }
            }
            return true
        }
        func find(_ str: String, from k: Int, caseInsensitive: Bool = false) -> Int? {
            var j = k
            while j < end {
                if startsWith(str, at: j, caseInsensitive: caseInsensitive) { return j }
                j += 1
            }
            return nil
        }
        while i < end {
            let c = s[i]
            if c == 60 { // <
                if startsWith("<!--", at: i) {
                    let e = find("-->", from: i + 4).map { $0 + 3 } ?? end
                    out.append(Token(range: NSRange(location: i, length: e - i), kind: .comment))
                    i = e
                    continue
                }
                if startsWith("<![CDATA[", at: i) {
                    let e = find("]]>", from: i + 9).map { $0 + 3 } ?? end
                    out.append(Token(range: NSRange(location: i, length: e - i), kind: .string))
                    i = e
                    continue
                }
                if i + 1 < end && (s[i + 1] == 33 || s[i + 1] == 63) { // <! or <?
                    var e = i + 2
                    while e < end && s[e] != 62 { e += 1 }
                    e = min(e + 1, end)
                    out.append(Token(range: NSRange(location: i, length: e - i), kind: .preprocessor))
                    i = e
                    continue
                }
                if i + 1 < end && (isIdentStart(s[i + 1]) || s[i + 1] == 47) {
                    var j = i + 1
                    let closing = s[j] == 47
                    if closing { j += 1 }
                    let nameStart = j
                    while j < end && (isIdent(s[j]) || s[j] == 58 || s[j] == 45 || s[j] == 46) { j += 1 }
                    let tagName = String(utf16CodeUnits: Array(s[nameStart..<j]), count: j - nameStart).lowercased()
                    out.append(Token(range: NSRange(location: i, length: j - i), kind: .tag))
                    // attributes
                    while j < end {
                        let d = s[j]
                        if d == 62 {
                            out.append(Token(range: NSRange(location: j, length: 1), kind: .tag))
                            j += 1
                            break
                        }
                        if d == 47 && j + 1 < end && s[j + 1] == 62 {
                            out.append(Token(range: NSRange(location: j, length: 2), kind: .tag))
                            j += 2
                            break
                        }
                        if d == 34 || d == 39 {
                            var k = j + 1
                            while k < end && s[k] != d { k += 1 }
                            k = min(k + 1, end)
                            out.append(Token(range: NSRange(location: j, length: k - j), kind: .string))
                            j = k
                            continue
                        }
                        if isIdentStart(d) {
                            var k = j + 1
                            while k < end && (isIdent(s[k]) || s[k] == 45 || s[k] == 58 || s[k] == 46) { k += 1 }
                            out.append(Token(range: NSRange(location: j, length: k - j), kind: .attribute))
                            j = k
                            continue
                        }
                        if d == 60 { break }
                        j += 1
                    }
                    // Embedded script / style
                    if isHTML && !closing && (tagName == "script" || tagName == "style") {
                        let closeTag = "</" + tagName
                        let closeAt = find(closeTag, from: j, caseInsensitive: true) ?? end
                        if closeAt > j {
                            scanCode(s, tagName == "script" ? Language.javascript : Language.css, from: j, to: closeAt, &out)
                            if tagName == "style" {
                                // apply CSS regex rules within the block
                                let sub = String(utf16CodeUnits: Array(s[j..<closeAt]), count: closeAt - j)
                                for (re, kind) in Language.css.preRules {
                                    re.enumerateMatches(in: sub, options: [], range: NSRange(location: 0, length: closeAt - j)) { m, _, _ in
                                        if let m = m { out.append(Token(range: NSRange(location: m.range.location + j, length: m.range.length), kind: kind)) }
                                    }
                                }
                            }
                        }
                        i = closeAt
                        continue
                    }
                    i = j
                    continue
                }
            } else if c == 38 { // & entity
                var j = i + 1
                while j < end && j - i < 12 && (isIdent(s[j]) || s[j] == 35) { j += 1 }
                if j < end && s[j] == 59 && j > i + 1 {
                    out.append(Token(range: NSRange(location: i, length: j - i + 1), kind: .number))
                    i = j + 1
                    continue
                }
            }
            i += 1
        }
    }

    private static let mdRules: [Rule] = {
        let defs: [(String, TokenKind)] = [
            (#"^[ \t]*(?:[-*+]|\d+[.)])[ \t]"#, .preprocessor),
            (#"^>.*$"#, .comment),
            (#"^(?:[-*_][ \t]*){3,}$"#, .preprocessor),
            (#"(?<![\*\w])\*(?!\s)[^*\n]+(?<!\s)\*(?!\*)|(?<![_\w])_(?!\s)[^_\n]+(?<!\s)_(?!\w)"#, .attribute),
            (#"\*\*(?!\s)[^*\n]+(?<!\s)\*\*|__(?!\s)[^_\n]+(?<!\s)__"#, .emphasis),
            (#"!?\[[^\]\n]*\]\([^)\n]*\)|!?\[[^\]\n]*\]\[[^\]\n]*\]|<https?://[^>\s]+>"#, .tag),
            (#"^\[[^\]\n]+\]:[ \t]+\S+.*$"#, .tag),
            (#"^#{1,6}[ \t]+.*$|^.+\n(?:=+|-+)[ \t]*$"#, .heading),
            (#"`[^`\n]+`"#, .string),
            (#"^(```|~~~)[^\n]*\n[\s\S]*?^\1[ \t]*$"#, .string),
            (#"<!--[\s\S]*?-->"#, .comment),
        ]
        return defs.compactMap { d in Language.regex(d.0).map { ($0, d.1) } }
    }()

    static func scanMarkdown(_ str: String, _ full: NSRange, _ out: inout [Token]) {
        for (re, kind) in mdRules {
            re.enumerateMatches(in: str, options: [], range: full) { m, _, _ in
                if let m = m, m.range.length > 0 { out.append(Token(range: m.range, kind: kind)) }
            }
        }
    }
}

/// Applies syntax coloring to an NSTextStorage via temporary attributes on each layout manager.
@MainActor
final class SyntaxHighlighter {
    private weak var storage: NSTextStorage?
    var language: Language
    private var generation = 0
    private var pending: DispatchWorkItem?
    private var lastTokens: [Token] = []
    private var lastLength = -1
    private static let queue = DispatchQueue(label: "app.edit.highlight", qos: .userInitiated)

    init(storage: NSTextStorage, language: Language) {
        self.storage = storage
        self.language = language
    }

    func schedule(delay: Double = 0.06) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.run() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func run() {
        guard let storage = storage else { return }
        generation += 1
        let gen = generation
        if storage.length > 4_000_000 {
            lastTokens = []
            apply()
            return
        }
        let snapshot = storage.mutableString.copy() as! NSString
        let lang = language
        Self.queue.async {
            let tokens = SyntaxScanner.tokens(for: snapshot, language: lang)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, gen == self.generation,
                      let storage = self.storage, storage.length == snapshot.length else { return }
                self.lastTokens = tokens
                self.lastLength = snapshot.length
                self.apply()
            }
        }
    }

    /// Re-applies the most recent tokens (e.g. after a theme change or a new layout manager).
    func apply() {
        guard let storage = storage else { return }
        let theme = Theme.current
        let full = NSRange(location: 0, length: storage.length)
        let valid = lastLength == storage.length
        for lm in storage.layoutManagers {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            guard valid else { continue }
            for t in lastTokens where NSMaxRange(t.range) <= full.length {
                lm.addTemporaryAttribute(.foregroundColor, value: theme.color(for: t.kind), forCharacterRange: t.range)
            }
        }
        if !valid { schedule(delay: 0) }
    }

    /// Returns a colored attributed copy, used for printing.
    func attributedCopy(font: NSFont, theme: Theme) -> NSAttributedString {
        guard let storage = storage else { return NSAttributedString() }
        let text = storage.mutableString.copy() as! NSString
        let result = NSMutableAttributedString(string: text as String, attributes: [.font: font, .foregroundColor: theme.text])
        for t in SyntaxScanner.tokens(for: text, language: language) where NSMaxRange(t.range) <= text.length {
            result.addAttribute(.foregroundColor, value: theme.color(for: t.kind), range: t.range)
        }
        return result
    }
}

/// Caches the start offset of every line in a text storage.
@MainActor
final class LineIndex {
    private weak var storage: NSTextStorage?
    private var cache: [Int]?
    private var observer: NSObjectProtocol?

    init(storage: NSTextStorage) {
        self.storage = storage
        observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                                          object: storage, queue: nil) { [weak self] note in
            guard let ts = note.object as? NSTextStorage, ts.editedMask.contains(.editedCharacters) else { return }
            MainActor.assumeIsolated { self?.cache = nil }
        }
    }

    deinit {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
    }

    var starts: [Int] {
        if let c = cache { return c }
        var arr = [0]
        if let s = storage {
            let ms = s.mutableString
            let len = ms.length
            if len > 0 {
                var buf = [unichar](repeating: 0, count: len)
                ms.getCharacters(&buf, range: NSRange(location: 0, length: len))
                arr.reserveCapacity(len / 30)
                for i in 0..<len where buf[i] == 10 { arr.append(i + 1) }
            }
        }
        cache = arr
        return arr
    }

    var lineCount: Int { starts.count }

    /// 0-based line index containing a character offset.
    func lineIndex(at offset: Int) -> Int {
        let s = starts
        var lo = 0, hi = s.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if s[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func lineNumber(at offset: Int) -> Int { lineIndex(at: offset) + 1 }

    /// Range of a 0-based line, including its newline.
    func range(ofLine n: Int) -> NSRange? {
        let s = starts
        guard n >= 0, n < s.count, let total = storage?.length else { return nil }
        let start = s[n]
        let end = n + 1 < s.count ? s[n + 1] : total
        return NSRange(location: start, length: end - start)
    }
}
