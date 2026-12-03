import AppKit

struct Theme {
    let name: String
    let isDark: Bool
    let background: NSColor
    let text: NSColor
    let keyword: NSColor
    let type: NSColor
    let string: NSColor
    let comment: NSColor
    let number: NSColor
    let preprocessor: NSColor
    let tag: NSColor
    let attribute: NSColor
    let variable: NSColor
    let inserted: NSColor
    let deleted: NSColor
    let currentLine: NSColor
    let selection: NSColor
    let invisible: NSColor
    let gutterBackground: NSColor
    let gutterText: NSColor
    let pageGuide: NSColor

    func color(for kind: TokenKind) -> NSColor {
        switch kind {
        case .keyword: return keyword
        case .type: return type
        case .string: return string
        case .comment: return comment
        case .number: return number
        case .preprocessor: return preprocessor
        case .tag: return tag
        case .attribute: return attribute
        case .variable: return variable
        case .heading: return keyword
        case .emphasis: return type
        case .inserted: return inserted
        case .deleted: return deleted
        }
    }

    static func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255,
                alpha: alpha)
    }

    static let classic = Theme(
        name: "Classic", isDark: false,
        background: hex(0xFFFFFF), text: hex(0x1A1A1A),
        keyword: hex(0x1F3FD8), type: hex(0x7A3EB1), string: hex(0xC41A16),
        comment: hex(0x6A7A88), number: hex(0x1C00CF), preprocessor: hex(0x7A4A1E),
        tag: hex(0x1F3FD8), attribute: hex(0x8A5A00), variable: hex(0x23787F),
        inserted: hex(0x1E7F2E), deleted: hex(0xB3261E),
        currentLine: hex(0xEEF3FB), selection: hex(0xB5D5FF), invisible: hex(0xC2C2C2),
        gutterBackground: hex(0xF4F4F4), gutterText: hex(0x9A9A9A), pageGuide: hex(0xE2E2E2))

    static let midnight = Theme(
        name: "Midnight", isDark: true,
        background: hex(0x1E1F22), text: hex(0xDCE0E6),
        keyword: hex(0xFC6FA8), type: hex(0xC9A6FF), string: hex(0xFF8A73),
        comment: hex(0x7C8794), number: hex(0xE2CC7E), preprocessor: hex(0xF0A05A),
        tag: hex(0x6CC7F6), attribute: hex(0x9DDCC9), variable: hex(0x8FD3FF),
        inserted: hex(0x7BD88F), deleted: hex(0xFF6B6B),
        currentLine: hex(0x2A2C31), selection: hex(0x3C5C86), invisible: hex(0x4B5059),
        gutterBackground: hex(0x1A1B1E), gutterText: hex(0x666B74), pageGuide: hex(0x33363C))

    static let solarizedLight = Theme(
        name: "Solarized Light", isDark: false,
        background: hex(0xFDF6E3), text: hex(0x586E75),
        keyword: hex(0x859900), type: hex(0xB58900), string: hex(0x2AA198),
        comment: hex(0x93A1A1), number: hex(0xD33682), preprocessor: hex(0xCB4B16),
        tag: hex(0x268BD2), attribute: hex(0xB58900), variable: hex(0x268BD2),
        inserted: hex(0x859900), deleted: hex(0xDC322F),
        currentLine: hex(0xEEE8D5), selection: hex(0xE3DCC4), invisible: hex(0xC9C2AE),
        gutterBackground: hex(0xF4EDD9), gutterText: hex(0xA8A595), pageGuide: hex(0xE6DFC9))

    static let solarizedDark = Theme(
        name: "Solarized Dark", isDark: true,
        background: hex(0x002B36), text: hex(0x93A1A1),
        keyword: hex(0x859900), type: hex(0xB58900), string: hex(0x2AA198),
        comment: hex(0x586E75), number: hex(0xD33682), preprocessor: hex(0xCB4B16),
        tag: hex(0x268BD2), attribute: hex(0xB58900), variable: hex(0x268BD2),
        inserted: hex(0x859900), deleted: hex(0xDC322F),
        currentLine: hex(0x073642), selection: hex(0x184956), invisible: hex(0x2C4F59),
        gutterBackground: hex(0x00252E), gutterText: hex(0x4F6870), pageGuide: hex(0x0B3D49))

    static let ember = Theme(
        name: "Ember", isDark: true,
        background: hex(0x272822), text: hex(0xF8F8F2),
        keyword: hex(0xF92672), type: hex(0x66D9EF), string: hex(0xE6DB74),
        comment: hex(0x88846F), number: hex(0xAE81FF), preprocessor: hex(0xFD971F),
        tag: hex(0xF92672), attribute: hex(0xA6E22E), variable: hex(0xFD971F),
        inserted: hex(0xA6E22E), deleted: hex(0xF92672),
        currentLine: hex(0x33342C), selection: hex(0x49483E), invisible: hex(0x4E4F45),
        gutterBackground: hex(0x22231E), gutterText: hex(0x75715E), pageGuide: hex(0x3B3C33))

    static let all: [Theme] = [classic, midnight, solarizedLight, solarizedDark, ember]

    @MainActor
    static var current: Theme {
        let name = Preferences.shared.themeName
        if let t = all.first(where: { $0.name == name }) { return t }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return dark ? midnight : classic
    }
}
