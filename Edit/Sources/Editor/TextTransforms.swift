import Foundation

/// Pure string transformations behind the Text menu.
enum TextTransforms {
    // MARK: Case

    static func sentenceCase(_ s: String) -> String {
        var out = ""
        var capitalizeNext = true
        for ch in s.lowercased() {
            if capitalizeNext && ch.isLetter {
                out += ch.uppercased()
                capitalizeNext = false
            } else {
                out.append(ch)
            }
            if ".!?".contains(ch) || ch == "\n" { capitalizeNext = true }
        }
        return out
    }

    static func titleCase(_ s: String) -> String {
        var out = ""
        var startOfWord = true
        for ch in s {
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "’" {
                out += startOfWord ? ch.uppercased() : ch.lowercased()
                startOfWord = false
            } else {
                out.append(ch)
                startOfWord = true
            }
        }
        return out
    }

    static func toggleCase(_ s: String) -> String {
        String(s.map { ch -> String in ch.isUppercase ? ch.lowercased() : ch.uppercased() }.joined())
    }

    // MARK: Indentation

    static func shiftLeft(_ lines: [String], tabWidth: Int) -> [String] {
        lines.map { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            var n = 0
            for ch in line { if ch == " " && n < tabWidth { n += 1 } else { break } }
            return String(line.dropFirst(n))
        }
    }

    static func shiftRight(_ lines: [String], unit: String) -> [String] {
        lines.map { $0.isEmpty ? $0 : unit + $0 }
    }

    static func detab(_ lines: [String], tabWidth: Int) -> [String] {
        lines.map { line in
            guard line.contains("\t") else { return line }
            var out = ""
            var col = 0
            for ch in line {
                if ch == "\t" {
                    let n = tabWidth - (col % tabWidth)
                    out += String(repeating: " ", count: n)
                    col += n
                } else {
                    out.append(ch)
                    col += 1
                }
            }
            return out
        }
    }

    static func entab(_ lines: [String], tabWidth: Int) -> [String] {
        lines.map { line in
            let lead = line.prefix(while: { $0 == " " || $0 == "\t" })
            var col = 0
            for ch in lead { col = ch == "\t" ? col + tabWidth - (col % tabWidth) : col + 1 }
            let tabs = String(repeating: "\t", count: col / tabWidth) + String(repeating: " ", count: col % tabWidth)
            return tabs + line.dropFirst(lead.count)
        }
    }

    // MARK: Wrapping

    static func hardWrap(_ text: String, column: Int) -> String {
        let paragraphs = text.components(separatedBy: "\n")
        var out: [String] = []
        var buffer: [String] = []
        func flush() {
            guard !buffer.isEmpty else { return }
            let indent = TextUtils.leadingWhitespace(buffer[0])
            let words = buffer.joined(separator: " ").split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var line = indent
            for w in words {
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    line += w
                } else if line.count + 1 + w.count > column {
                    out.append(line)
                    line = indent + w
                } else {
                    line += " " + w
                }
            }
            if !line.trimmingCharacters(in: .whitespaces).isEmpty { out.append(line) }
            buffer.removeAll()
        }
        for p in paragraphs {
            if p.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                out.append(p)
            } else {
                buffer.append(p)
            }
        }
        flush()
        return out.joined(separator: "\n")
    }

    static func unwrap(_ text: String) -> String {
        var out: [String] = []
        var current: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty { out.append(current.joined(separator: " ")); current.removeAll() }
                out.append(line)
            } else {
                current.append(current.isEmpty ? line : line.trimmingCharacters(in: .whitespaces))
            }
        }
        if !current.isEmpty { out.append(current.joined(separator: " ")) }
        return out.joined(separator: "\n")
    }

    static func joinLines(_ lines: [String]) -> [String] {
        guard let first = lines.first else { return lines }
        let rest = lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return [([first] + rest).joined(separator: " ")]
    }

    // MARK: Lines

    enum SortMode { case ascending, descending, caseInsensitive, numeric, length }

    static func sort(_ lines: [String], _ mode: SortMode) -> [String] {
        switch mode {
        case .ascending: return lines.sorted { $0.compare($1, options: .literal) == .orderedAscending }
        case .descending: return lines.sorted { $0.compare($1, options: .literal) == .orderedDescending }
        case .caseInsensitive: return lines.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        case .numeric: return lines.sorted { $0.compare($1, options: [.numeric, .caseInsensitive]) == .orderedAscending }
        case .length: return lines.sorted { $0.count < $1.count }
        }
    }

    static func removeDuplicates(_ lines: [String]) -> [String] {
        var seen = Set<String>()
        return lines.filter { seen.insert($0).inserted }
    }

    static func keepDuplicatesOnly(_ lines: [String]) -> [String] {
        var counts: [String: Int] = [:]
        for l in lines { counts[l, default: 0] += 1 }
        var seen = Set<String>()
        return lines.filter { counts[$0]! > 1 && seen.insert($0).inserted }
    }

    static func deleteBlank(_ lines: [String]) -> [String] {
        lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func stripTrailing(_ lines: [String]) -> [String] {
        lines.map { line in
            var l = Substring(line)
            while let last = l.last, last == " " || last == "\t" { l = l.dropLast() }
            return String(l)
        }
    }

    static func addLineNumbers(_ lines: [String], start: Int = 1) -> [String] {
        let width = String(lines.count + start - 1).count
        return lines.enumerated().map { i, l in
            let n = String(i + start)
            return String(repeating: " ", count: width - n.count) + n + " " + l
        }
    }

    static func removeLineNumbers(_ lines: [String]) -> [String] {
        let re = try! NSRegularExpression(pattern: #"^\s*\d+[:.)]?[ \t]?"#)
        return lines.map { l in
            let ns = l as NSString
            if let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                return ns.replacingCharacters(in: m.range, with: "")
            }
            return l
        }
    }

    // MARK: Characters

    static func zapGremlins(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 9, 10: out.append(u)
            case 0..<32, 127: continue
            case 0xA0: out.append(" ")
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF: continue
            case 0x2028, 0x2029: out.append("\n")
            default: out.append(u)
            }
        }
        return String(out)
    }

    static func toASCII(_ s: String) -> String {
        let straight = straightenQuotes(s)
            .replacingOccurrences(of: "—", with: "--")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "…", with: "...")
        let t = straight.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? straight
        return String(String.UnicodeScalarView(t.unicodeScalars.map { $0.isASCII ? $0 : "?" }))
    }

    static func straightenQuotes(_ s: String) -> String {
        var out = s
        for q in ["“", "”", "„", "‟", "″"] { out = out.replacingOccurrences(of: q, with: "\"") }
        for q in ["‘", "’", "‚", "‛", "′"] { out = out.replacingOccurrences(of: q, with: "'") }
        return out
    }

    static func educateQuotes(_ s: String) -> String {
        var out = ""
        var prev: Character = " "
        for ch in s {
            let opening = prev.isWhitespace || "([{<—–-".contains(prev)
            if ch == "\"" { out += opening ? "“" : "”" } else if ch == "'" { out += opening ? "‘" : "’" } else { out.append(ch) }
            prev = ch
        }
        return out
    }

    static func rot13(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { u -> Unicode.Scalar in
            switch u.value {
            case 65...90: return Unicode.Scalar((u.value - 65 + 13) % 26 + 65)!
            case 97...122: return Unicode.Scalar((u.value - 97 + 13) % 26 + 97)!
            default: return u
            }
        }))
    }

    // MARK: Encoding

    static func urlEscape(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func urlUnescape(_ s: String) -> String {
        s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s
    }

    static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func htmlUnescape(_ s: String) -> String {
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
                                       "copy": "©", "reg": "®", "trade": "™", "mdash": "—", "ndash": "–", "hellip": "…",
                                       "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·"]
        let re = try! NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);")
        let ns = s as NSString
        let result = NSMutableString(string: s)
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let body = ns.substring(with: m.range(at: 1))
            var rep: String?
            if body.hasPrefix("#x"), let v = UInt32(body.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) {
                rep = String(Character(u))
            } else if body.hasPrefix("#"), let v = UInt32(body.dropFirst()), let u = Unicode.Scalar(v) {
                rep = String(Character(u))
            } else {
                rep = named[body]
            }
            if let r = rep { result.replaceCharacters(in: m.range, with: r) }
        }
        return result as String
    }

    static func base64Encode(_ s: String) -> String {
        Data(s.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
    }

    static func base64Decode(_ s: String) -> String? {
        let cleaned = s.filter { !$0.isWhitespace }
        guard let d = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else { return nil }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
    }

    // MARK: JSON (order-preserving reformatter)

    static func reformatJSON(_ s: String, indent: String, minify: Bool) -> String? {
        guard let data = s.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
            return nil
        }
        var out = ""
        var level = 0
        var inString = false
        var escaped = false
        let chars = Array(s)
        var i = 0
        func newline() {
            if minify { return }
            out += "\n" + String(repeating: indent, count: level)
        }
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"":
                inString = true
                out.append(c)
            case "{", "[":
                // empty container
                var j = i + 1
                while j < chars.count && chars[j].isWhitespace { j += 1 }
                if j < chars.count && (chars[j] == "}" || chars[j] == "]") {
                    out.append(c)
                    out.append(chars[j])
                    i = j + 1
                    continue
                }
                out.append(c)
                level += 1
                newline()
            case "}", "]":
                level = max(0, level - 1)
                newline()
                out.append(c)
            case ",":
                out.append(c)
                newline()
            case ":":
                out += minify ? ":" : ": "
            default:
                if !c.isWhitespace { out.append(c) }
            }
            i += 1
        }
        return out
    }
}
