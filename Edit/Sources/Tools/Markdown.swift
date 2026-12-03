import Foundation

/// A compact Markdown → HTML converter (CommonMark-ish: headings, emphasis, code, lists,
/// blockquotes, links, images, tables, rules, fenced code).
enum Markdown {
    static func toHTML(_ source: String) -> String {
        let lines = LineEnding.normalize(source).components(separatedBy: "\n")
        return renderBlocks(lines)
    }

    private static func escape(_ s: String) -> String { TextTransforms.htmlEscape(s) }

    private static func renderBlocks(_ lines: [String]) -> String {
        var html = ""
        var i = 0
        var paragraph: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                html += "<p>" + inline(paragraph.joined(separator: "\n")) + "</p>\n"
                paragraph.removeAll()
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(trimmed.prefix(3))
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                let cls = lang.isEmpty ? "" : " class=\"language-\(escape(lang))\""
                html += "<pre><code\(cls)>" + escape(code.joined(separator: "\n")) + "</code></pre>\n"
                continue
            }

            if trimmed.isEmpty { flushParagraph(); i += 1; continue }

            // ATX headings
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                if level <= 6, trimmed.count == level || trimmed.dropFirst(level).first == " " {
                    flushParagraph()
                    var text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                    while text.hasSuffix("#") { text.removeLast() }
                    text = text.trimmingCharacters(in: .whitespaces)
                    html += "<h\(level) id=\"\(slug(text))\">" + inline(text) + "</h\(level)>\n"
                    i += 1
                    continue
                }
            }

            // Setext headings
            if !paragraph.isEmpty || true, i + 1 < lines.count, paragraph.isEmpty {
                let next = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if !next.isEmpty && (next.allSatisfy { $0 == "=" } || (next.allSatisfy { $0 == "-" } && next.count >= 2)) && !isListItem(line) {
                    let level = next.first == "=" ? 1 : 2
                    html += "<h\(level) id=\"\(slug(trimmed))\">" + inline(trimmed) + "</h\(level)>\n"
                    i += 2
                    continue
                }
            }

            // Horizontal rule
            let compact = trimmed.replacingOccurrences(of: " ", with: "")
            if compact.count >= 3 && (compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }) {
                flushParagraph()
                html += "<hr>\n"
                i += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var l = lines[i].trimmingCharacters(in: .whitespaces).dropFirst()
                    if l.hasPrefix(" ") { l = l.dropFirst() }
                    quote.append(String(l))
                    i += 1
                }
                html += "<blockquote>\n" + renderBlocks(quote) + "</blockquote>\n"
                continue
            }

            // Tables
            if line.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let header = tableCells(line)
                let aligns = tableCells(lines[i + 1]).map { c -> String in
                    let l = c.hasPrefix(":"), r = c.hasSuffix(":")
                    return l && r ? "center" : (r ? "right" : (l ? "left" : ""))
                }
                html += "<table>\n<thead><tr>"
                for (k, h) in header.enumerated() {
                    let a = k < aligns.count && !aligns[k].isEmpty ? " style=\"text-align:\(aligns[k])\"" : ""
                    html += "<th\(a)>" + inline(h) + "</th>"
                }
                html += "</tr></thead>\n<tbody>\n"
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    html += "<tr>"
                    for (k, c) in tableCells(lines[i]).enumerated() {
                        let a = k < aligns.count && !aligns[k].isEmpty ? " style=\"text-align:\(aligns[k])\"" : ""
                        html += "<td\(a)>" + inline(c) + "</td>"
                    }
                    html += "</tr>\n"
                    i += 1
                }
                html += "</tbody>\n</table>\n"
                continue
            }

            // Lists
            if isListItem(line) {
                flushParagraph()
                let (listHTML, consumed) = renderList(lines, from: i)
                html += listHTML
                i += consumed
                continue
            }

            // Indented code
            if line.hasPrefix("    ") || line.hasPrefix("\t"), paragraph.isEmpty {
                var code: [String] = []
                while i < lines.count, lines[i].hasPrefix("    ") || lines[i].hasPrefix("\t") || lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let l = lines[i]
                    code.append(l.hasPrefix("\t") ? String(l.dropFirst()) : String(l.dropFirst(min(4, l.count))))
                    i += 1
                }
                while code.last?.isEmpty == true { code.removeLast() }
                html += "<pre><code>" + escape(code.joined(separator: "\n")) + "</code></pre>\n"
                continue
            }

            // Raw HTML block
            if trimmed.hasPrefix("<") && paragraph.isEmpty, let c = trimmed.dropFirst().first, c.isLetter || c == "!" || c == "/" {
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    html += lines[i] + "\n"
                    i += 1
                }
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return html
    }

    private static func isListItem(_ line: String) -> Bool {
        listMarker(line) != nil
    }

    /// Returns (indent, ordered, contentStart) for a list line.
    private static func listMarker(_ line: String) -> (Int, Bool, String.Index)? {
        var idx = line.startIndex
        var indent = 0
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            indent += line[idx] == "\t" ? 4 : 1
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return nil }
        let c = line[idx]
        if c == "-" || c == "*" || c == "+" {
            let n = line.index(after: idx)
            if n < line.endIndex, line[n] == " " { return (indent, false, line.index(after: n)) }
            return nil
        }
        var j = idx
        while j < line.endIndex, line[j].isNumber { j = line.index(after: j) }
        if j > idx, j < line.endIndex, line[j] == "." || line[j] == ")" {
            let n = line.index(after: j)
            if n < line.endIndex, line[n] == " " { return (indent, true, line.index(after: n)) }
        }
        return nil
    }

    private static func renderList(_ lines: [String], from start: Int) -> (String, Int) {
        guard let (baseIndent, ordered, _) = listMarker(lines[start]) else { return ("", 1) }
        var html = ordered ? "<ol>\n" : "<ul>\n"
        var i = start
        while i < lines.count {
            guard let (indent, _, contentStart) = listMarker(lines[i]), indent == baseIndent else { break }
            var item = String(lines[i][contentStart...])
            var task = ""
            if item.hasPrefix("[ ] ") { task = "<input type=\"checkbox\" disabled> "; item.removeFirst(4) }
            else if item.lowercased().hasPrefix("[x] ") { task = "<input type=\"checkbox\" checked disabled> "; item.removeFirst(4) }
            i += 1
            var sub: [String] = []
            while i < lines.count {
                let l = lines[i]
                if l.trimmingCharacters(in: .whitespaces).isEmpty {
                    if i + 1 < lines.count, let (ni, _, _) = listMarker(lines[i + 1]), ni > baseIndent { i += 1; continue }
                    break
                }
                if let (ni, _, _) = listMarker(l) {
                    if ni <= baseIndent { break }
                    sub.append(l)
                } else if l.hasPrefix(" ") || l.hasPrefix("\t") {
                    if sub.isEmpty { item += " " + l.trimmingCharacters(in: .whitespaces) } else { sub.append(l) }
                } else {
                    if sub.isEmpty { item += " " + l.trimmingCharacters(in: .whitespaces) } else { break }
                }
                i += 1
            }
            html += "<li>" + task + inline(item)
            if !sub.isEmpty {
                let minIndent = sub.compactMap { listMarker($0)?.0 }.min() ?? 0
                let dedented = sub.map { String($0.dropFirst(min(minIndent, $0.prefix(while: { $0 == " " || $0 == "\t" }).count))) }
                html += "\n" + renderBlocks(dedented)
            }
            html += "</li>\n"
            // blank line between items
            if i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).isEmpty,
               i + 1 < lines.count, let (ni, _, _) = listMarker(lines[i + 1]), ni == baseIndent {
                i += 1
            }
        }
        html += ordered ? "</ol>\n" : "</ul>\n"
        return (html, max(1, i - start))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-") else { return false }
        return t.allSatisfy { "|:- ".contains($0) }
    }

    private static func tableCells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func slug(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : ($0 == " " || $0 == "-" ? "-" : "") }.joined()
    }

    // MARK: - Inline

    private static func regexReplace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    static func inline(_ text: String) -> String {
        // Protect code spans first.
        var codes: [String] = []
        var s = text
        if let re = try? NSRegularExpression(pattern: "(`+)(.+?)\\1") {
            let ns = s as NSString
            let out = NSMutableString(string: s)
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                let code = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                codes.insert("<code>" + escape(code) + "</code>", at: 0)
                out.replaceCharacters(in: m.range, with: "\u{1A}CODE\u{1A}")
            }
            s = out as String
            // re-number placeholders in order
            var k = 0
            while let r = s.range(of: "\u{1A}CODE\u{1A}") {
                s.replaceSubrange(r, with: "\u{1A}\(k)\u{1A}")
                k += 1
            }
        }
        // Escape HTML but keep inline tags the author wrote.
        s = s.replacingOccurrences(of: "&(?![#A-Za-z0-9]+;)", with: "&amp;", options: .regularExpression)
        s = regexReplace(s, "<(?![A-Za-z/!])", "&lt;")
        // Images and links
        s = regexReplace(s, #"!\[([^\]]*)\]\(([^)\s]+)(?:\s+"([^"]*)")?\)"#, "<img src=\"$2\" alt=\"$1\" title=\"$3\">")
        s = regexReplace(s, #"\[([^\]]+)\]\(([^)\s]+)(?:\s+"([^"]*)")?\)"#, "<a href=\"$2\" title=\"$3\">$1</a>")
        s = regexReplace(s, #"<(https?://[^>\s]+)>"#, "<a href=\"$1\">$1</a>")
        // Emphasis
        s = regexReplace(s, #"\*\*\*(?!\s)(.+?)(?<!\s)\*\*\*"#, "<strong><em>$1</em></strong>")
        s = regexReplace(s, #"\*\*(?!\s)(.+?)(?<!\s)\*\*"#, "<strong>$1</strong>")
        s = regexReplace(s, #"(?<![\w])__(?!\s)(.+?)(?<!\s)__(?![\w])"#, "<strong>$1</strong>")
        s = regexReplace(s, #"(?<![\*\w])\*(?!\s)(.+?)(?<!\s)\*(?!\*)"#, "<em>$1</em>")
        s = regexReplace(s, #"(?<![\w])_(?!\s)(.+?)(?<!\s)_(?![\w])"#, "<em>$1</em>")
        s = regexReplace(s, #"~~(.+?)~~"#, "<del>$1</del>")
        // Hard line breaks
        s = regexReplace(s, " {2,}\n", "<br>\n")
        s = s.replacingOccurrences(of: " title=\"\"", with: "")
        for (k, c) in codes.enumerated() {
            s = s.replacingOccurrences(of: "\u{1A}\(k)\u{1A}", with: c)
        }
        return s
    }

    static let stylesheet = """
    :root { color-scheme: light dark; }
    body { font: 15px/1.6 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; max-width: 820px; margin: 2em auto; padding: 0 2em; color: #1d1d1f; }
    @media (prefers-color-scheme: dark) { body { color: #e6e6e6; background: #1e1f22; } a { color: #6cb6ff; } code, pre { background: #2a2c31 !important; } th, td { border-color: #444 !important; } blockquote { color: #aaa !important; border-color: #555 !important; } }
    h1, h2 { border-bottom: 1px solid rgba(128,128,128,.25); padding-bottom: .3em; }
    code { font: 13px "SF Mono", Menlo, monospace; background: #f3f3f5; padding: .1em .35em; border-radius: 4px; }
    pre { background: #f3f3f5; padding: 1em; border-radius: 6px; overflow: auto; }
    pre code { background: none; padding: 0; }
    blockquote { margin: 0; padding: 0 1em; color: #666; border-left: 4px solid #ddd; }
    table { border-collapse: collapse; } th, td { border: 1px solid #ddd; padding: 6px 12px; }
    img { max-width: 100%; } hr { border: none; border-top: 1px solid rgba(128,128,128,.35); }
    """

    static func wrapPage(_ body: String, title: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>\(escape(title))</title>
        <style>
        \(stylesheet)
        </style>
        </head>
        <body>
        \(body)</body>
        </html>

        """
    }
}
