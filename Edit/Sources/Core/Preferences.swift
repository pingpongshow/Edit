import AppKit

extension Notification.Name {
    static let preferencesChanged = Notification.Name("EditPreferencesChanged")
    static let documentTextChanged = Notification.Name("EditDocumentTextChanged")
    static let documentStatusChanged = Notification.Name("EditDocumentStatusChanged")
}

enum LineEnding: String, CaseIterable {
    case lf = "LF", cr = "CR", crlf = "CRLF"

    var title: String {
        switch self {
        case .lf: return "Unix (LF)"
        case .cr: return "Classic Mac (CR)"
        case .crlf: return "Windows (CRLF)"
        }
    }

    var string: String {
        switch self {
        case .lf: return "\n"
        case .cr: return "\r"
        case .crlf: return "\r\n"
        }
    }

    static func detect(in s: String) -> LineEnding? {
        let u = Array(s.utf16.prefix(200_000))
        for (i, c) in u.enumerated() {
            if c == 13 { return (i + 1 < u.count && u[i + 1] == 10) ? .crlf : .cr }
            if c == 10 { return .lf }
        }
        return nil
    }

    static func normalize(_ s: String) -> String {
        guard s.utf16.contains(13) else { return s }
        return s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

struct EncodingInfo {
    let encoding: String.Encoding
    let bom: Bool
    let name: String
}

enum Encodings {
    static let common: [EncodingInfo] = [
        EncodingInfo(encoding: .utf8, bom: false, name: "Unicode (UTF-8)"),
        EncodingInfo(encoding: .utf8, bom: true, name: "Unicode (UTF-8, with BOM)"),
        EncodingInfo(encoding: .utf16LittleEndian, bom: true, name: "Unicode (UTF-16 Little-Endian)"),
        EncodingInfo(encoding: .utf16BigEndian, bom: true, name: "Unicode (UTF-16 Big-Endian)"),
        EncodingInfo(encoding: .macOSRoman, bom: false, name: "Western (Mac OS Roman)"),
        EncodingInfo(encoding: .isoLatin1, bom: false, name: "Western (ISO Latin 1)"),
        EncodingInfo(encoding: .windowsCP1252, bom: false, name: "Western (Windows Latin 1)"),
        EncodingInfo(encoding: .isoLatin2, bom: false, name: "Central European (ISO Latin 2)"),
        EncodingInfo(encoding: .windowsCP1251, bom: false, name: "Cyrillic (Windows)"),
        EncodingInfo(encoding: .shiftJIS, bom: false, name: "Japanese (Shift JIS)"),
        EncodingInfo(encoding: .japaneseEUC, bom: false, name: "Japanese (EUC)"),
        EncodingInfo(encoding: .ascii, bom: false, name: "ASCII"),
    ]

    static func name(_ enc: String.Encoding, bom: Bool) -> String {
        if let e = common.first(where: { $0.encoding == enc && $0.bom == bom }) { return e.name }
        if let e = common.first(where: { $0.encoding == enc }) { return e.name }
        return String.localizedName(of: enc)
    }

    /// Decodes data, returning the string, encoding, and whether a BOM was present.
    static func decode(_ data: Data, forced: String.Encoding? = nil) -> (String, String.Encoding, Bool)? {
        if let f = forced {
            var d = data
            var bom = false
            if f == .utf8, d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3); bom = true }
            if f == .utf16LittleEndian, d.starts(with: [0xFF, 0xFE]) { d = d.dropFirst(2); bom = true }
            if f == .utf16BigEndian, d.starts(with: [0xFE, 0xFF]) { d = d.dropFirst(2); bom = true }
            guard let s = String(data: Data(d), encoding: f) else { return nil }
            return (s, f, bom)
        }
        if data.isEmpty { return ("", .utf8, false) }
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return (s, .utf8, true)
        }
        if data.starts(with: [0xFF, 0xFE]), let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return (s, .utf16LittleEndian, true)
        }
        if data.starts(with: [0xFE, 0xFF]), let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return (s, .utf16BigEndian, true)
        }
        if let s = String(data: data, encoding: .utf8) { return (s, .utf8, false) }
        var converted: NSString?
        var lossy = ObjCBool(false)
        let raw = NSString.stringEncoding(for: data,
                                          encodingOptions: [
                                            .suggestedEncodingsKey: [String.Encoding.windowsCP1252.rawValue,
                                                                     String.Encoding.macOSRoman.rawValue,
                                                                     String.Encoding.shiftJIS.rawValue],
                                            .allowLossyKey: false],
                                          convertedString: &converted,
                                          usedLossyConversion: &lossy)
        if raw != 0, let c = converted { return (c as String, String.Encoding(rawValue: raw), false) }
        if let s = String(data: data, encoding: .isoLatin1) { return (s, .isoLatin1, false) }
        return nil
    }

    static func isProbablyBinary(_ data: Data) -> Bool {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return false }
        return data.prefix(8000).contains(0)
    }
}

@MainActor
final class Preferences {
    static let shared = Preferences()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "fontName": "",
            "fontSize": 13.0,
            "tabWidth": 4,
            "insertSpaces": false,
            "softWrap": true,
            "showLineNumbers": true,
            "showInvisibles": false,
            "highlightCurrentLine": true,
            "autoIndent": true,
            "autoPair": false,
            "balanceWhileTyping": true,
            "showPageGuide": false,
            "pageGuideColumn": 80,
            "theme": "Automatic",
            "defaultLineEnding": "LF",
            "defaultEncoding": Int(String.Encoding.utf8.rawValue),
            "openInFrontWindow": true,
            "showStatusBar": true,
            "showNavBar": true,
            "stripTrailingOnSave": false,
            "ensureTrailingNewline": false,
            "multiFileFilter": "",
        ])
    }

    private func post() {
        NotificationCenter.default.post(name: .preferencesChanged, object: nil)
    }

    private func setValue(_ v: Any?, _ key: String) {
        d.set(v, forKey: key)
        post()
    }

    var fontName: String {
        get { d.string(forKey: "fontName") ?? "" }
        set { setValue(newValue, "fontName") }
    }

    var fontSize: CGFloat {
        get { CGFloat(d.double(forKey: "fontSize")) }
        set { setValue(Double(max(6, min(96, newValue))), "fontSize") }
    }

    var font: NSFont {
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: fontSize) { return f }
        return NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    func setFont(_ f: NSFont) {
        d.set(f.fontName, forKey: "fontName")
        d.set(Double(f.pointSize), forKey: "fontSize")
        post()
    }

    var tabWidth: Int {
        get { max(1, min(16, d.integer(forKey: "tabWidth"))) }
        set { setValue(max(1, min(16, newValue)), "tabWidth") }
    }

    var insertSpaces: Bool { get { d.bool(forKey: "insertSpaces") } set { setValue(newValue, "insertSpaces") } }
    var softWrap: Bool { get { d.bool(forKey: "softWrap") } set { setValue(newValue, "softWrap") } }
    var showLineNumbers: Bool { get { d.bool(forKey: "showLineNumbers") } set { setValue(newValue, "showLineNumbers") } }
    var showInvisibles: Bool { get { d.bool(forKey: "showInvisibles") } set { setValue(newValue, "showInvisibles") } }
    var highlightCurrentLine: Bool { get { d.bool(forKey: "highlightCurrentLine") } set { setValue(newValue, "highlightCurrentLine") } }
    var autoIndent: Bool { get { d.bool(forKey: "autoIndent") } set { setValue(newValue, "autoIndent") } }
    var autoPair: Bool { get { d.bool(forKey: "autoPair") } set { setValue(newValue, "autoPair") } }
    var balanceWhileTyping: Bool { get { d.bool(forKey: "balanceWhileTyping") } set { setValue(newValue, "balanceWhileTyping") } }
    var showPageGuide: Bool { get { d.bool(forKey: "showPageGuide") } set { setValue(newValue, "showPageGuide") } }
    var pageGuideColumn: Int {
        get { max(10, d.integer(forKey: "pageGuideColumn")) }
        set { setValue(max(10, min(400, newValue)), "pageGuideColumn") }
    }
    var themeName: String { get { d.string(forKey: "theme") ?? "Automatic" } set { setValue(newValue, "theme") } }
    var openInFrontWindow: Bool { get { d.bool(forKey: "openInFrontWindow") } set { setValue(newValue, "openInFrontWindow") } }
    var showStatusBar: Bool { get { d.bool(forKey: "showStatusBar") } set { setValue(newValue, "showStatusBar") } }
    var showNavBar: Bool { get { d.bool(forKey: "showNavBar") } set { setValue(newValue, "showNavBar") } }
    var stripTrailingOnSave: Bool { get { d.bool(forKey: "stripTrailingOnSave") } set { setValue(newValue, "stripTrailingOnSave") } }
    var ensureTrailingNewline: Bool { get { d.bool(forKey: "ensureTrailingNewline") } set { setValue(newValue, "ensureTrailingNewline") } }

    var multiFileFilter: String {
        get { d.string(forKey: "multiFileFilter") ?? "" }
        set { d.set(newValue, forKey: "multiFileFilter") }
    }

    var defaultLineEnding: LineEnding {
        get { LineEnding(rawValue: d.string(forKey: "defaultLineEnding") ?? "LF") ?? .lf }
        set { setValue(newValue.rawValue, "defaultLineEnding") }
    }

    var defaultEncoding: String.Encoding {
        get {
            let raw = UInt(d.integer(forKey: "defaultEncoding"))
            return raw == 0 ? .utf8 : String.Encoding(rawValue: raw)
        }
        set { setValue(Int(newValue.rawValue), "defaultEncoding") }
    }

    var indentUnit: String { insertSpaces ? String(repeating: " ", count: tabWidth) : "\t" }
}
