import Foundation

enum HighlightStyle { case code, markup, markdown, plain }

enum TokenKind: Int {
    case keyword, type, string, comment, number, preprocessor, tag, attribute, variable, heading, emphasis, inserted, deleted
}

struct Token {
    var range: NSRange
    var kind: TokenKind
}

typealias Rule = (NSRegularExpression, TokenKind)

final class Language: @unchecked Sendable, Equatable {
    static func == (a: Language, b: Language) -> Bool { a === b }

    let name: String
    let extensions: [String]
    let style: HighlightStyle
    let keywords: Set<String>
    let types: Set<String>
    let caseInsensitive: Bool
    let lineComments: [String]
    let blockComment: (String, String)?
    let stringDelimiters: Set<UInt16>
    let tripleQuotes: Bool
    let multilineStrings: Bool
    let preprocessorChar: UInt16?
    let variablePrefix: UInt16?
    let capitalizedAreTypes: Bool
    let hashCommentNeedsSpace: Bool
    let indentAfterColon: Bool
    let functionRegex: NSRegularExpression?
    let preRules: [Rule]
    let postRules: [Rule]
    let interpreter: [String]?

    let lineCommentUnits: [[UInt16]]
    let blockStartUnits: [UInt16]?
    let blockEndUnits: [UInt16]?

    init(name: String,
         extensions: [String] = [],
         style: HighlightStyle = .code,
         keywords: String = "",
         types: String = "",
         caseInsensitive: Bool = false,
         lineComments: [String] = [],
         blockComment: (String, String)? = nil,
         strings: String = "\"'",
         tripleQuotes: Bool = false,
         multilineStrings: Bool = false,
         preprocessor: Character? = nil,
         variablePrefix: Character? = nil,
         capitalizedAreTypes: Bool = false,
         hashCommentNeedsSpace: Bool = false,
         indentAfterColon: Bool = false,
         functions: String? = nil,
         pre: [(String, TokenKind)] = [],
         post: [(String, TokenKind)] = [],
         interpreter: [String]? = nil) {
        self.name = name
        self.extensions = extensions
        self.style = style
        let kw = keywords.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        self.keywords = Set(caseInsensitive ? kw.map { $0.lowercased() } : kw)
        self.types = Set(types.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
        self.caseInsensitive = caseInsensitive
        self.lineComments = lineComments
        self.blockComment = blockComment
        self.stringDelimiters = Set(strings.utf16)
        self.tripleQuotes = tripleQuotes
        self.multilineStrings = multilineStrings
        self.preprocessorChar = preprocessor.flatMap { $0.utf16.first }
        self.variablePrefix = variablePrefix.flatMap { $0.utf16.first }
        self.capitalizedAreTypes = capitalizedAreTypes
        self.hashCommentNeedsSpace = hashCommentNeedsSpace
        self.indentAfterColon = indentAfterColon
        self.functionRegex = functions.flatMap { Language.regex($0) }
        self.preRules = pre.compactMap { p in Language.regex(p.0).map { ($0, p.1) } }
        self.postRules = post.compactMap { p in Language.regex(p.0).map { ($0, p.1) } }
        self.interpreter = interpreter
        self.lineCommentUnits = lineComments.map { Array($0.utf16) }
        self.blockStartUnits = blockComment.map { Array($0.0.utf16) }
        self.blockEndUnits = blockComment.map { Array($0.1.utf16) }
    }

    static func regex(_ p: String) -> NSRegularExpression? {
        do {
            return try NSRegularExpression(pattern: p, options: [.anchorsMatchLines])
        } catch {
            NSLog("Edit: bad regex %@: %@", p, String(describing: error))
            return nil
        }
    }

    // MARK: - Catalog

    static let plainText = Language(name: "Plain Text", extensions: ["txt", "text", "log"], style: .plain, strings: "")

    static let swift = Language(
        name: "Swift", extensions: ["swift"],
        keywords: """
        associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private \
        precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default \
        defer do else fallthrough for guard if in repeat return throw switch where while as false is nil self Self super \
        throws true try async await actor nonisolated isolated some any lazy weak unowned mutating nonmutating override \
        final required convenience dynamic optional indirect get set willSet didSet consuming borrowing sending package macro \
        @objc @main @MainActor @escaping @available @discardableResult @IBAction @IBOutlet @Published @State @Binding
        """,
        types: "Int Int8 Int16 Int32 Int64 UInt UInt8 UInt16 UInt32 UInt64 Double Float CGFloat String Character Bool Array Dictionary Set Optional Void Any AnyObject Never Data URL Error",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"",
        tripleQuotes: true, preprocessor: "#", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:(?:@\w+(?:\([^)\n]*\))?|public|private|fileprivate|internal|open|package|static|final|override|class|mutating|nonmutating|convenience|required|indirect|nonisolated|dynamic|lazy|weak)\s+)*(?:func|init|deinit|class|struct|enum|protocol|extension|actor|subscript)\b[^\n{]*"#,
        interpreter: ["/usr/bin/swift"])

    static let c = Language(
        name: "C", extensions: ["c", "h"],
        keywords: "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool bool true false NULL",
        types: "size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t FILE",
        lineComments: ["//"], blockComment: ("/*", "*/"), preprocessor: "#",
        functions: #"^(?:[A-Za-z_][\w \t\*]*?[\s\*])?([A-Za-z_]\w*)[ \t]*\([^;{}\n]*\)[ \t]*(?:\{|$)|^(?:typedef\s+)?(?:struct|enum|union)\s+\w+"#)

    static let objc = Language(
        name: "Objective-C", extensions: ["m", "mm"],
        keywords: """
        auto break case char const continue default do double else enum extern float for goto if inline int long register \
        return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL \
        @interface @implementation @end @property @synthesize @dynamic @protocol @class @selector @encode @try @catch \
        @finally @throw @autoreleasepool @optional @required @public @private @protected self super nil Nil YES NO id \
        instancetype nonatomic atomic strong weak copy assign readonly readwrite nullable nonnull BOOL SEL IMP Class
        """,
        lineComments: ["//"], blockComment: ("/*", "*/"), preprocessor: "#", capitalizedAreTypes: false,
        functions: #"^[-+][ \t]*\([^)]*\)[^{;\n]*|^@(?:interface|implementation|protocol)\s+\w+[^\n]*|^(?:[A-Za-z_][\w \t\*]*?[\s\*])?([A-Za-z_]\w*)[ \t]*\([^;{}\n]*\)[ \t]*(?:\{|$)"#)

    static let cpp = Language(
        name: "C++", extensions: ["cpp", "cc", "cxx", "hpp", "hh", "hxx", "ino"],
        keywords: """
        auto break case char const continue default do double else enum extern float for goto if inline int long register \
        return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL \
        class namespace template typename public private protected virtual override new delete this using try catch throw \
        operator friend explicit constexpr consteval constinit nullptr noexcept static_cast dynamic_cast reinterpret_cast \
        const_cast decltype mutable final concept requires co_await co_return co_yield
        """,
        types: "std string vector map set unordered_map shared_ptr unique_ptr size_t int32_t int64_t uint8_t uint32_t uint64_t",
        lineComments: ["//"], blockComment: ("/*", "*/"), preprocessor: "#",
        functions: #"^(?:template\s*<[^>\n]*>\s*)?(?:[A-Za-z_][\w \t\*&:<>,~]*?[\s\*&])?([A-Za-z_~][\w:~]*)[ \t]*\([^;{}\n]*\)[ \t]*(?:const)?[ \t]*(?:override)?[ \t]*(?:\{|$)|^[ \t]*(?:class|struct|namespace|enum(?:\s+class)?)\s+\w+[^;\n]*$"#)

    static let python = Language(
        name: "Python", extensions: ["py", "pyw", "pyi"],
        keywords: "False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case self cls",
        types: "int str float list dict set tuple bool bytes object type len range print isinstance super Exception ValueError",
        lineComments: ["#"], strings: "\"'", tripleQuotes: true, indentAfterColon: true,
        functions: #"^[ \t]*(?:async[ \t]+)?(?:def|class)[ \t]+\w+[^\n:]*"#,
        interpreter: ["/usr/bin/env", "python3"])

    static let javascript = Language(
        name: "JavaScript", extensions: ["js", "mjs", "cjs", "jsx"],
        keywords: "break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof new return super switch this throw try typeof var void while with yield let static async await of null undefined true false NaN Infinity get set from as",
        types: "Array Object String Number Boolean Promise Map Set Date Math JSON RegExp Error console window document",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"'`",
        functions: #"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?(?:async[ \t]+)?(?:function\*?[ \t]+[\w$]+|class[ \t]+[\w$]+|(?:const|let|var)[ \t]+[\w$]+[ \t]*=[ \t]*(?:async[ \t]*)?(?:function|\([^)\n]*\)[ \t]*=>|[\w$]+[ \t]*=>))|^[ \t]+(?:static[ \t]+|async[ \t]+|get[ \t]+|set[ \t]+)*(?!if\b|for\b|while\b|switch\b|catch\b|return\b|function\b)[A-Za-z_$][\w$]*[ \t]*\([^)\n]*\)[ \t]*\{"#,
        interpreter: ["/usr/bin/env", "node"])

    static let typescript = Language(
        name: "TypeScript", extensions: ["ts", "tsx", "mts", "cts"],
        keywords: "break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof new return super switch this throw try typeof var void while with yield let static async await of null undefined true false get set from as interface type enum implements private public protected readonly declare namespace module abstract keyof infer is satisfies",
        types: "any number string boolean never unknown void object symbol bigint Array Promise Record Partial Readonly Map Set",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"'`", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?(?:declare[ \t]+)?(?:abstract[ \t]+)?(?:async[ \t]+)?(?:function\*?[ \t]+[\w$]+|class[ \t]+[\w$]+|interface[ \t]+[\w$]+|type[ \t]+[\w$]+[ \t]*=|enum[ \t]+[\w$]+|(?:const|let|var)[ \t]+[\w$]+[ \t]*(?::[^=\n]+)?=[ \t]*(?:async[ \t]*)?(?:function|\([^)\n]*\)[^=\n]*=>))|^[ \t]+(?:(?:public|private|protected|static|async|readonly|get|set)[ \t]+)*(?!if\b|for\b|while\b|switch\b|catch\b|return\b)[A-Za-z_$][\w$]*[ \t]*\([^)\n]*\)[^{;\n]*\{"#,
        interpreter: ["/usr/bin/env", "npx", "tsx"])

    static let json = Language(
        name: "JSON", extensions: ["json", "jsonc", "geojson", "webmanifest"],
        keywords: "true false null", lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"",
        post: [(#""(?:[^"\\\n]|\\.)*"(?=\s*:)"#, .attribute)])

    static let html = Language(name: "HTML", extensions: ["html", "htm", "xhtml", "shtml", "php.html"], style: .markup, strings: "",
                               functions: #"<h[1-6][^>]*>.*?</h[1-6]>|<(?:section|article|div|nav|header|footer|main)\b[^>]*\bid\s*=\s*["'][^"']+["'][^>]*>"#)

    static let xml = Language(name: "XML", extensions: ["xml", "plist", "svg", "xsl", "xslt", "rss", "atom", "xib", "storyboard", "csproj", "entitlements"], style: .markup, strings: "")

    static let css = Language(
        name: "CSS", extensions: ["css", "scss", "less"],
        keywords: "!important inherit initial unset auto none",
        blockComment: ("/*", "*/"), strings: "\"'",
        functions: #"^[ \t]*[^\s/@{}][^{};\n]*(?=\{)|^[ \t]*@media[^{\n]*"#,
        pre: [(#"[A-Za-z-]+(?=\s*:[^:{;]*[;}\n])"#, .attribute), (#"#[0-9a-fA-F]{3,8}\b"#, .number), (#"^[ \t]*[.#]?[A-Za-z_][\w-]*(?=[^\n:;{]*\{)"#, .tag)])

    static let markdown = Language(
        name: "Markdown", extensions: ["md", "markdown", "mdown", "mkd", "mdx"], style: .markdown, strings: "",
        functions: #"^#{1,6}[ \t]+.+$"#)

    static let shell = Language(
        name: "Shell", extensions: ["sh", "bash", "zsh", "command", "ksh", "fish"],
        keywords: "if then else elif fi case esac for while until do done in function select time return exit break continue local export readonly declare typeset unset source alias echo printf read cd test eval exec set shift trap true false",
        lineComments: ["#"], strings: "\"'`", multilineStrings: true, variablePrefix: "$", hashCommentNeedsSpace: true,
        functions: #"^[ \t]*(?:function[ \t]+[\w.:-]+|[\w.:-]+[ \t]*\(\))"#,
        interpreter: ["/bin/zsh"])

    static let ruby = Language(
        name: "Ruby", extensions: ["rb", "rake", "gemspec", "ru"],
        keywords: "BEGIN END alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require require_relative attr_accessor attr_reader attr_writer include extend puts lambda proc raise private protected public",
        lineComments: ["#"], blockComment: ("=begin", "=end"), strings: "\"'`", variablePrefix: "@", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:def|class|module)[ \t]+[^\n;]+"#,
        interpreter: ["/usr/bin/env", "ruby"])

    static let go = Language(
        name: "Go", extensions: ["go"],
        keywords: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil iota",
        types: "int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 complex64 complex128 string bool byte rune error any",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"'`",
        functions: #"^func[ \t]+(?:\([^)\n]*\)[ \t]*)?\w+[^\n{]*|^type[ \t]+\w+[ \t]+(?:struct|interface)"#,
        interpreter: ["/usr/bin/env", "go", "run"])

    static let rust = Language(
        name: "Rust", extensions: ["rs"],
        keywords: "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
        types: "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box Rc Arc Some None Ok Err",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"", preprocessor: "#", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:pub(?:\([^)\n]*\))?[ \t]+)?(?:(?:async|unsafe|const|extern)[ \t]+)*(?:fn|struct|enum|trait|impl|mod|union)\b[^{;\n]*|^[ \t]*macro_rules![ \t]*\w+"#)

    static let java = Language(
        name: "Java", extensions: ["java"],
        keywords: "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while true false null var record yield sealed permits",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"'", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:(?:public|private|protected|static|final|abstract|sealed)[ \t]+)*(?:class|interface|enum|record)[ \t]+\w+|^[ \t]*(?:(?:public|private|protected|static|final|abstract|synchronized|native|default)[ \t]+)+[\w<>\[\],.? \t]+[ \t]+\w+[ \t]*\([^;\n]*$"#)

    static let kotlin = Language(
        name: "Kotlin", extensions: ["kt", "kts"],
        keywords: "as break class continue do else false for fun if in interface is null object package return super this throw true try typealias val var when while by catch constructor init get set import private public protected internal open override abstract final data sealed enum companion inline suspend lateinit",
        lineComments: ["//"], blockComment: ("/*", "*/"), strings: "\"'", tripleQuotes: true, variablePrefix: "$", capitalizedAreTypes: true,
        functions: #"^[ \t]*(?:\w+[ \t]+)*(?:fun|class|object|interface)[ \t]+[^\n({=]+"#)

    static let php = Language(
        name: "PHP", extensions: ["php", "phtml"],
        keywords: "abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield true false null",
        lineComments: ["//", "#"], blockComment: ("/*", "*/"), strings: "\"'", multilineStrings: true, variablePrefix: "$",
        functions: #"^[ \t]*(?:(?:public|private|protected|static|abstract|final)[ \t]+)*(?:function|class|interface|trait|enum)[ \t]+\w+"#,
        interpreter: ["/usr/bin/env", "php"])

    static let perl = Language(
        name: "Perl", extensions: ["pl", "pm", "t"],
        keywords: "my our local sub if elsif else unless while until for foreach do last next redo return use require package print say die warn eq ne lt gt le ge cmp and or not qw undef defined",
        lineComments: ["#"], strings: "\"'`", variablePrefix: "$",
        functions: #"^[ \t]*(?:sub|package)[ \t]+[\w:]+"#,
        interpreter: ["/usr/bin/env", "perl"])

    static let lua = Language(
        name: "Lua", extensions: ["lua"],
        keywords: "and break do else elseif end false for function goto if in local nil not or repeat return then true until while self",
        lineComments: ["--"], blockComment: ("--[[", "]]"), strings: "\"'",
        functions: #"^[ \t]*(?:local[ \t]+)?function[ \t]+[\w.:]+"#,
        interpreter: ["/usr/bin/env", "lua"])

    static let sql = Language(
        name: "SQL", extensions: ["sql", "ddl"],
        keywords: "select from where insert into values update set delete create table drop alter add column index view primary key foreign references not null unique default and or in is like between join inner left right outer full cross on as group by order having limit offset union all distinct case when then else end exists count sum avg min max begin commit rollback transaction grant revoke trigger procedure function returns return declare int integer bigint smallint varchar text char date datetime timestamp boolean float double decimal numeric if with asc desc replace temporary cascade constraint check",
        caseInsensitive: true, lineComments: ["--"], blockComment: ("/*", "*/"), strings: "'\"`",
        functions: #"(?i)^[ \t]*create[ \t]+(?:or[ \t]+replace[ \t]+)?(?:temporary[ \t]+)?(?:table|view|function|procedure|index|trigger)[ \t]+(?:if[ \t]+not[ \t]+exists[ \t]+)?[\w."`]+"#)

    static let yaml = Language(
        name: "YAML", extensions: ["yml", "yaml"],
        keywords: "true false null yes no on off ~",
        lineComments: ["#"], strings: "\"'", hashCommentNeedsSpace: true,
        functions: #"^[A-Za-z_][\w.-]*(?=:)"#,
        pre: [(#"^[ \t]*(?:-[ \t]+)?[\w.\-/]+(?=[ \t]*:(?:\s|$))"#, .attribute), (#"^---$|^\.\.\.$"#, .preprocessor), (#"[&*][\w-]+"#, .variable)])

    static let ini = Language(
        name: "INI / Config", extensions: ["ini", "cfg", "conf", "toml", "properties", "env", "editorconfig"],
        keywords: "true false on off yes no",
        lineComments: ["#", ";"], strings: "\"'",
        functions: #"^[ \t]*\[[^\]\n]+\]"#,
        pre: [(#"^[ \t]*[\w.\-]+(?=[ \t]*[=:])"#, .attribute), (#"^[ \t]*\[[^\]\n]+\]"#, .keyword)])

    static let diff = Language(
        name: "Diff", extensions: ["diff", "patch"], style: .plain, strings: "",
        functions: #"^(?:diff |\+\+\+ |@@ ).*$"#,
        post: [(#"^\+.*$"#, .inserted), (#"^-.*$"#, .deleted), (#"^@@.*@@"#, .preprocessor), (#"^(?:diff|index|\+\+\+|---) .*$"#, .keyword)])

    static let makefile = Language(
        name: "Makefile", extensions: ["mk", "mak"],
        keywords: "ifeq ifneq ifdef ifndef else endif include define endef export override",
        lineComments: ["#"], strings: "\"'", variablePrefix: "$",
        functions: #"^[\w./%-]+(?=[ \t]*::?(?!=))"#,
        pre: [(#"^[\w./%-]+(?=[ \t]*::?(?!=))"#, .tag)])

    static let all: [Language] = [
        plainText, c, cpp, css, diff, go, html, ini, java, javascript, json, kotlin, lua, makefile, markdown,
        objc, perl, php, python, ruby, rust, shell, sql, swift, typescript, xml, yaml,
    ]

    static func named(_ name: String) -> Language? { all.first { $0.name == name } }

    static func detect(fileName: String, content: String) -> Language {
        let lower = fileName.lowercased()
        if lower == "makefile" || lower == "gnumakefile" { return makefile }
        if [".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile", ".zshenv"].contains(lower) { return shell }
        if ["gemfile", "rakefile", "podfile", "fastfile"].contains(lower) { return ruby }
        if lower == "dockerfile" { return shell }
        let ext = (lower as NSString).pathExtension
        if !ext.isEmpty, let l = all.first(where: { $0.extensions.contains(ext) }) { return l }
        // Shebang / content sniffing
        let head = String(content.prefix(300))
        if head.hasPrefix("#!") {
            let first = head.split(separator: "\n").first.map(String.init) ?? ""
            if first.contains("python") { return python }
            if first.contains("ruby") { return ruby }
            if first.contains("perl") { return perl }
            if first.contains("node") { return javascript }
            if first.contains("php") { return php }
            if first.contains("lua") { return lua }
            if first.contains("swift") { return swift }
            if first.contains("sh") { return shell }
        }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("<?xml") { return xml }
        if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") { return html }
        if trimmed.hasPrefix("diff --git") || trimmed.hasPrefix("--- ") { return diff }
        return plainText
    }
}
