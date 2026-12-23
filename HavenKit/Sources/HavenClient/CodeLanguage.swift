import Foundation

// How the viewer finds the colors of a text file. The name of the file gives the language. A
// language that is not here shows with no colors.
public struct CodeLanguage: Equatable, Sendable {
    enum Form: Sendable {
        case program
        // HTML and XML.
        case markup
        // Lines with a name and a value, such as YAML and a file ".env".
        case values
        case markdown
        // The output of `diff`.
        case changes
    }

    struct Quote: Equatable, Sendable {
        var mark: String
        var takesMoreLines = false
        var hasEscapes = true
    }

    var form = Form.program
    var keywords: Set<String> = []
    var ignoresCase = false
    var lineComments: [String] = []
    var blockComment: [String] = []
    // The longest mark comes first.
    var quotes = [Quote(mark: "\""), Quote(mark: "'")]
    // The letters that can stand before a quote, such as f in f"...".
    var stringPrefixes: Set<String> = []
    // A name in quotes before ":" is a key, as in JSON.
    var hasKeysInQuotes = false
    // Keywords that are no word. The longest one comes first.
    var marks: [String] = []

    // Nil for a file with no colors, such as a log.
    public init?(fileName: String) {
        let name = fileName.lowercased()
        if name.hasPrefix(".env") {
            self = .settings
            return
        }
        // A template of Laravel is a page with some PHP in it.
        if name.hasSuffix(".blade.php") {
            self = .markup
            return
        }
        if let language = Self.byName[name] {
            self = language
            return
        }
        guard let end = name.split(separator: ".").last, name.contains(".") else {
            return nil
        }
        self.init(name: String(end))
    }

    // The name after the marks of a code block in Markdown, or the extension of a file.
    public init?(name: String) {
        guard let language = Self.byExtension[name.lowercased()] else {
            return nil
        }
        self = language
    }

    init(form: Form = .program, keywords: String = "", ignoresCase: Bool = false, lineComments: [String] = [], blockComment: [String] = [], quotes: [Quote]? = nil, stringPrefixes: Set<String> = [], hasKeysInQuotes: Bool = false, marks: [String] = []) {
        self.form = form
        self.keywords = Set(keywords.split(separator: " ").map(String.init))
        self.ignoresCase = ignoresCase
        self.lineComments = lineComments
        self.blockComment = blockComment
        self.quotes = quotes ?? self.quotes
        self.stringPrefixes = stringPrefixes
        self.hasKeysInQuotes = hasKeysInQuotes
        self.marks = marks
    }

    // MARK: - The languages

    private static let ofC = ["/*", "*/"]
    private static let double = Quote(mark: "\"")
    private static let single = Quote(mark: "'")

    static let php = CodeLanguage(
        keywords: "abstract and array as break callable case catch class clone const continue declare default do echo else elseif enum extends false final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match mixed namespace never new null or parent print private protected public readonly require require_once return self static string int float bool void switch throw trait true try unset use var while xor yield iterable object",
        lineComments: ["//", "#"], blockComment: ofC, quotes: [Quote(mark: "\"", takesMoreLines: true), Quote(mark: "'", takesMoreLines: true)],
        marks: ["<?php", "<?=", "?>"]
    )
    static let script = CodeLanguage(
        keywords: "abstract any as async await boolean break case catch class const constructor continue debugger declare default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface is keyof let namespace never new null number object of private protected public readonly return satisfies set static string super switch symbol this throw true try type typeof undefined unknown var void while with yield",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "`", takesMoreLines: true), double, single]
    )
    static let swift = CodeLanguage(
        keywords: "actor any as associatedtype async await break case catch class continue convenience default defer deinit do dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout internal is isolated lazy let mutating nil nonisolated nonmutating open operator override package precedencegroup private protocol public repeat required rethrows return self sending set some static struct subscript super switch throw throws true try typealias unowned var weak where while willSet didSet",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "\"\"\"", takesMoreLines: true), double]
    )
    static let python = CodeLanguage(
        keywords: "and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield",
        lineComments: ["#"], quotes: [Quote(mark: "\"\"\"", takesMoreLines: true), Quote(mark: "'''", takesMoreLines: true), double, single],
        stringPrefixes: ["f", "r", "b", "u", "fr", "rf", "br", "rb"]
    )
    static let ruby = CodeLanguage(
        keywords: "alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or raise redo require require_relative rescue retry return self super then true undef unless until when while yield attr_reader attr_writer attr_accessor private protected public",
        lineComments: ["#"], quotes: [Quote(mark: "\"", takesMoreLines: true), Quote(mark: "'", takesMoreLines: true)]
    )
    static let go = CodeLanguage(
        keywords: "any bool break byte case chan const continue default defer else error fallthrough false float32 float64 for func go goto if import int int32 int64 interface iota map nil package range return rune select string struct switch true type uint uint32 uint64 var",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "`", takesMoreLines: true, hasEscapes: false), double, single]
    )
    // A single quote also starts the name of a lifetime. So it is no string here.
    static let rust = CodeLanguage(
        keywords: "as async await bool break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static str struct super trait true type u8 u16 u32 u64 usize i8 i16 i32 i64 isize f32 f64 unsafe use where while",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "\"", takesMoreLines: true)], stringPrefixes: ["b", "r", "br"]
    )
    static let java = CodeLanguage(
        keywords: "abstract assert boolean break byte case catch char class const continue default do double else enum extends false final finally float for goto if implements import instanceof int interface long native new null package permits private protected public record return sealed short static strictfp super switch synchronized this throw throws transient true try var void volatile while yield",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "\"\"\"", takesMoreLines: true), double, single]
    )
    static let kotlin = CodeLanguage(
        keywords: "abstract actual annotation as break by catch class companion const constructor continue crossinline data do else enum expect external false final finally for fun if import in infix init inline inner interface internal is lateinit noinline null object open operator out override package private protected public reified return sealed super suspend tailrec this throw true try typealias val var vararg when where while",
        lineComments: ["//"], blockComment: ofC, quotes: [Quote(mark: "\"\"\"", takesMoreLines: true), double, single]
    )
    static let cFamily = CodeLanguage(
        keywords: "alignas alignof auto bool break case catch char class concept const constexpr continue default define delete do double elif else endif enum error explicit extern false final float for friend goto if ifdef ifndef include inline int long mutable namespace new noexcept nullptr operator override pragma private protected public register requires return short signed sizeof static struct switch template this throw true try typedef typename undef union unsigned using virtual void volatile while NULL YES NO nil self id import interface implementation property protocol end",
        lineComments: ["//"], blockComment: ofC
    )
    static let cSharp = CodeLanguage(
        keywords: "abstract as async await base bool break byte case catch char class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach get if implicit in init int interface internal is lock long namespace new null object operator out override params private protected public readonly record ref required return sbyte sealed set short sizeof static string struct switch this throw true try typeof uint ulong using var virtual void volatile when where while yield",
        lineComments: ["//"], blockComment: ofC
    )
    static let shell = CodeLanguage(
        keywords: "alias break case continue declare do done echo elif else esac eval exec exit export fi for function if in local read readonly return select set shift source then trap unset until while",
        lineComments: ["#"], quotes: [Quote(mark: "\"", takesMoreLines: true), Quote(mark: "'", takesMoreLines: true, hasEscapes: false)]
    )
    static let sql = CodeLanguage(
        keywords: "add all alter and as asc auto_increment begin between bigint boolean by cascade case char check collate column commit constraint create cross current_timestamp database date datetime decimal default delete desc distinct drop else end engine exists false foreign from full group having if in index inner insert int integer into is join json key left like limit not null offset on or order outer primary references replace right rollback row select set table text then timestamp tinyint true truncate union unique unsigned update using values varchar view when where with",
        ignoresCase: true, lineComments: ["--"], blockComment: ofC, quotes: [single, double, Quote(mark: "`")]
    )
    static let css = CodeLanguage(
        keywords: "important media import include mixin extend supports keyframes font-face layer apply theme tailwind charset container property use forward if else each for while function return",
        lineComments: ["//"], blockComment: ofC
    )
    static let lua = CodeLanguage(
        keywords: "and break do else elseif end false for function goto if in local nil not or repeat return then true until while",
        lineComments: ["--"], quotes: [double, single]
    )
    static let json = CodeLanguage(keywords: "true false null", lineComments: ["//"], blockComment: ofC, quotes: [double], hasKeysInQuotes: true)
    static let markup = CodeLanguage(form: .markup, blockComment: ["<!--", "-->"])
    static let settings = CodeLanguage(form: .values, keywords: "true false null yes no on off", lineComments: ["#", ";"])
    static let markdown = CodeLanguage(form: .markdown)
    static let changes = CodeLanguage(form: .changes)
    static let dockerfile = CodeLanguage(
        keywords: "FROM AS RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL",
        lineComments: ["#"]
    )
    static let makefile = CodeLanguage(keywords: "define endef else endif export ifdef ifeq ifndef ifneq include override unexport", lineComments: ["#"])

    private static let byName: [String: CodeLanguage] = [
        "dockerfile": .dockerfile, "makefile": .makefile, "gnumakefile": .makefile, "gemfile": .ruby, "rakefile": .ruby, "podfile": .ruby,
        "artisan": .php, "composer.lock": .json, "package-lock.json": .json, ".zshrc": .shell, ".bashrc": .shell, ".zprofile": .shell,
        ".bash_profile": .shell, ".profile": .shell, ".gitconfig": .settings, ".editorconfig": .settings, ".npmrc": .settings,
        ".gitignore": .settings, ".gitattributes": .settings, ".dockerignore": .settings,
    ]

    private static let byExtension: [String: CodeLanguage] = {
        var languages: [String: CodeLanguage] = [:]
        let groups: [(String, CodeLanguage)] = [
            ("php phtml phpt", .php),
            ("js jsx mjs cjs ts tsx mts cts javascript typescript", .script),
            ("swift", .swift),
            ("py pyi python", .python),
            ("rb rake gemspec ruby", .ruby),
            ("go", .go),
            ("rs rust", .rust),
            ("java groovy gradle", .java),
            ("kt kts kotlin", .kotlin),
            ("c h cc cpp cxx hpp hh m mm metal", .cFamily),
            ("cs csharp", .cSharp),
            ("sh bash zsh fish command shell console", .shell),
            ("sql", .sql),
            ("css scss sass less", .css),
            ("lua", .lua),
            ("json jsonc json5 jsonl ndjson geojson webmanifest har", .json),
            ("html htm xhtml xml svg plist vue svelte xsd xsl storyboard xib rss atom entitlements blade", .markup),
            ("yml yaml toml ini conf cfg properties env xcconfig strings service", .settings),
            ("md markdown mdx", .markdown),
            ("diff patch", .changes),
            ("dockerfile docker", .dockerfile),
            ("mk makefile make", .makefile),
        ]
        for (names, language) in groups {
            for name in names.split(separator: " ") {
                languages[String(name)] = language
            }
        }
        return languages
    }()
}
