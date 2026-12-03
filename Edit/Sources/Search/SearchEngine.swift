import AppKit

struct SearchOptions {
    var caseSensitive = false
    var wholeWord = false
    var grep = false
    var wrap = true
    var selectionOnly = false
}

enum SearchEngine {
    static func regex(for find: String, options: SearchOptions) throws -> NSRegularExpression {
        var pattern = options.grep ? find : NSRegularExpression.escapedPattern(for: find)
        if options.wholeWord { pattern = "\\b(?:" + pattern + ")\\b" }
        var opts: NSRegularExpression.Options = [.anchorsMatchLines]
        if !options.caseSensitive { opts.insert(.caseInsensitive) }
        return try NSRegularExpression(pattern: pattern, options: opts)
    }

    /// Converts a replacement string into an NSRegularExpression template.
    /// In grep mode, `\1`…`\9` and `&` refer to captures; `\n`, `\t` and `\r` insert line breaks and tabs.
    static func template(from replace: String, grep: Bool) -> String {
        guard grep else { return NSRegularExpression.escapedTemplate(for: replace) }
        var out = ""
        var chars = Array(replace)
        var i = 0
        chars.append("\0")
        while i < chars.count - 1 {
            let c = chars[i]
            if c == "\\" {
                let n = chars[i + 1]
                if n.isNumber { out += "$" + String(n); i += 2; continue }
                switch n {
                case "n", "r": out += "\n"
                case "t": out += "\t"
                case "&": out += "&"
                case "\\": out += "\\\\"
                case "$": out += "\\$"
                case "\0": out += "\\\\"
                default: out += String(n)
                }
                i += 2
                continue
            }
            if c == "&" { out += "$0"; i += 1; continue }
            if c == "$" { out += "\\$"; i += 1; continue }
            out.append(c)
            i += 1
        }
        return out
    }
}

final class SearchMatch: NSObject {
    let range: NSRange
    let line: Int
    let lineText: String
    let matchInLine: NSRange
    init(range: NSRange, line: Int, lineText: String, matchInLine: NSRange) {
        self.range = range
        self.line = line
        self.lineText = lineText
        self.matchInLine = matchInLine
    }
}

final class SearchResultFile: NSObject {
    let url: URL?
    weak var document: TextDocument?
    let title: String
    let matches: [SearchMatch]
    init(url: URL?, document: TextDocument?, title: String, matches: [SearchMatch]) {
        self.url = url
        self.document = document
        self.title = title
        self.matches = matches
    }
}

enum MatchCollector {
    /// Finds every match in `text`, with line numbers and line excerpts.
    static func collect(in text: NSString, regex: NSRegularExpression, range: NSRange? = nil, limit: Int = 20_000) -> [SearchMatch] {
        let searchRange = range ?? NSRange(location: 0, length: text.length)
        var results: [SearchMatch] = []
        var lineNumber = 1
        var scanPos = 0
        regex.enumerateMatches(in: text as String, options: [.withTransparentBounds], range: searchRange) { m, _, stop in
            guard let m = m else { return }
            let r = m.range
            let lr = text.lineRange(for: NSRange(location: r.location, length: 0))
            // count newlines from scanPos to line start
            if lr.location > scanPos {
                let seg = NSRange(location: scanPos, length: lr.location - scanPos)
                var i = seg.location
                let end = NSMaxRange(seg)
                while i < end {
                    let found = text.range(of: "\n", options: .literal, range: NSRange(location: i, length: end - i))
                    if found.location == NSNotFound { break }
                    lineNumber += 1
                    i = found.location + 1
                }
                scanPos = lr.location
            }
            var lineText = text.substring(with: lr)
            if lineText.hasSuffix("\n") { lineText.removeLast() }
            var inLine = NSRange(location: r.location - lr.location, length: min(r.length, max(0, (lineText as NSString).length - (r.location - lr.location))))
            if (lineText as NSString).length > 300 {
                let start = max(0, inLine.location - 80)
                let len = min((lineText as NSString).length - start, 300)
                lineText = (start > 0 ? "…" : "") + (lineText as NSString).substring(with: NSRange(location: start, length: len))
                inLine.location = inLine.location - start + (start > 0 ? 1 : 0)
                inLine.length = min(inLine.length, max(0, (lineText as NSString).length - inLine.location))
            }
            results.append(SearchMatch(range: r, line: lineNumber, lineText: lineText, matchInLine: inLine))
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }
}

/// Searches every text file under a folder.
final class MultiFileSearch: @unchecked Sendable {
    private(set) var cancelled = false
    func cancel() { cancelled = true }

    struct Snapshot { let text: NSString; let document: TextDocument? }

    static func fileMatchesFilter(_ name: String, filters: [String]) -> Bool {
        if filters.isEmpty { return true }
        return filters.contains { fnmatch($0, name, FNM_CASEFOLD) == 0 }
    }

    static func parseFilters(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.contains("*") || $0.contains("?") ? $0 : ($0.hasPrefix(".") ? "*" + $0 : "*." + $0) }
    }

    static func enumerateFiles(in folder: URL, filters: [String], isCancelled: () -> Bool, body: (URL) -> Void) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
        for case let url as URL in en {
            if isCancelled() { return }
            if FileNode.ignored.contains(url.lastPathComponent) { en.skipDescendants(); continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            if (v.fileSize ?? 0) > 20_000_000 { continue }
            if !fileMatchesFilter(url.lastPathComponent, filters: filters) { continue }
            body(url)
        }
    }

    func run(folder: URL, filters: [String], regex: NSRegularExpression, open: [URL: Snapshot],
             progress: @escaping (Int) -> Void, completion: @escaping ([SearchResultFile], Int) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var results: [SearchResultFile] = []
            var scanned = 0
            MultiFileSearch.enumerateFiles(in: folder, filters: filters, isCancelled: { self.cancelled }) { url in
                scanned += 1
                if scanned % 200 == 0 { let n = scanned; DispatchQueue.main.async { progress(n) } }
                let text: NSString
                var doc: TextDocument?
                if let snap = open[url.standardizedFileURL] {
                    text = snap.text
                    doc = snap.document
                } else {
                    guard let data = try? Data(contentsOf: url), !Encodings.isProbablyBinary(data),
                          let (s, _, _) = Encodings.decode(data) else { return }
                    text = LineEnding.normalize(s) as NSString
                }
                let matches = MatchCollector.collect(in: text, regex: regex, limit: 5000)
                if !matches.isEmpty {
                    let rel = url.path.hasPrefix(folder.path) ? String(url.path.dropFirst(folder.path.count + 1)) : url.lastPathComponent
                    results.append(SearchResultFile(url: url, document: doc, title: rel, matches: matches))
                }
            }
            let total = scanned
            DispatchQueue.main.async { completion(results, total) }
        }
    }
}
