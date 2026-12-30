import Foundation

public enum Language: String {
    case bash = "Bash", python = "Python"

    public var fileExtension: String { self == .bash ? "sh" : "py" }

    /// Decided by the file name, else by a "#!" first line.
    public static func detect(_ text: String, fileName: String) -> Language? {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "py", "pyw", "pyi": return .python
        case "sh", "bash": return .bash
        default: break
        }
        if [".bashrc", ".bash_profile", ".bash_aliases", ".bash_logout", ".profile"].contains(fileName) { return .bash }
        guard text.hasPrefix("#!") else { return nil }
        for word in text.prefix(200).prefix(while: { $0 != "\n" }).split(whereSeparator: { " /!\t".contains($0) }) {
            if word.hasPrefix("python") { return .python }
            if word == "bash" || word == "sh" { return .bash }
        }
        return nil
    }

    var keywords: Set<String> { self == .bash ? Self.bashWords : Self.pythonWords }

    private static let bashWords: Set<String> = [
        "if", "then", "elif", "else", "fi", "for", "while", "until", "do", "done", "case", "esac", "in",
        "select", "function", "return", "exit", "break", "continue", "local", "export", "readonly",
        "declare", "unset", "shift", "source",
    ]
    private static let pythonWords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class", "continue",
        "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in",
        "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield",
    ]
}

/// Finds the parts of a script worth colouring. Good enough to read by, not a full parser.
public struct Highlighter {
    public enum Kind { case comment, string, keyword, number }
    public struct Span {
        public let range: NSRange
        public let kind: Kind
    }

    /// Spans in order, without overlaps, as UTF-16 ranges.
    public static func spans(_ text: String, language: Language) -> [Span] {
        var highlighter = Highlighter(text, language)
        highlighter.run()
        return highlighter.spans
    }

    private let language: Language
    private let units: [UInt16]
    private var spans: [Span] = []

    private init(_ text: String, _ language: Language) {
        self.language = language
        let string = text as NSString
        var units = [UInt16](repeating: 0, count: string.length)
        string.getCharacters(&units, range: NSRange(location: 0, length: string.length))
        self.units = units
    }

    /// The unit at `i`, or 0 outside the text.
    private func at(_ i: Int) -> UInt16 { units.indices.contains(i) ? units[i] : 0 }
    private func at(_ i: Int, is c: Unicode.Scalar) -> Bool { at(i) == UInt16(c.value) }
    private func at(_ i: Int, in set: StaticString) -> Bool {
        let unit = at(i)
        return unit != 0 && unit < 128 && set.withUTF8Buffer { $0.contains(UInt8(unit)) }
    }
    private func isDigit(_ i: Int) -> Bool { (48...57).contains(at(i)) }
    private func isWord(_ i: Int) -> Bool {
        let c = at(i)
        return isDigit(i) || (65...90).contains(c) || (97...122).contains(c) || c == 95 || c > 127
    }

    private mutating func add(_ start: Int, _ end: Int, _ kind: Kind) {
        spans.append(Span(range: NSRange(location: start, length: end - start), kind: kind))
    }

    private func endOfLine(_ start: Int) -> Int {
        var i = start
        while i < units.count, units[i] != 10 { i += 1 }
        return i
    }

    private mutating func run() {
        let keywords = language.keywords
        var heredocs: [(word: [UInt16], indented: Bool)] = []
        var i = 0
        while i < units.count {
            let start = i
            if at(i, is: "#"), language == .python || i == 0 || at(i - 1, in: " \t\n;|&()") {
                i = endOfLine(i)
                add(start, i, .comment)
            } else if at(i, in: "\"'") {
                i = language == .python ? pythonString(i) : bashString(i)
                add(start, i, .string)
            } else if at(i, is: "\\") {
                i += 2
            } else if isWord(i) {
                while isWord(i) { i += 1 }
                if language == .python {
                    if isDigit(start) {
                        while isWord(i) || at(i, is: ".") || (at(i, in: "+-") && at(i - 1, in: "eE") && !at(start + 1, in: "xX")) { i += 1 }
                        add(start, i, .number)
                        continue
                    }
                    // A string prefix, such as f"" or rb"".
                    if i - start <= 2, at(i, in: "\"'"), (start..<i).allSatisfy({ at($0, in: "rRbBuUfF") }) {
                        i = pythonString(i)
                        add(start, i, .string)
                        continue
                    }
                } else if at(start - 1, in: "$-./") || at(i, in: "-./=") {
                    continue // Part of a longer name, such as $in or do-this.sh
                }
                if i - start <= 8, keywords.contains(String(decoding: units[start..<i], as: UTF16.self)) {
                    add(start, i, .keyword)
                }
            } else if language == .bash, at(i, is: "<"), at(i + 1, is: "<") {
                i += 2
                if at(i, is: "<") { i += 1; continue }
                let indented = at(i, is: "-")
                if indented { i += 1 }
                while at(i, in: " \t") { i += 1 }
                if at(i, in: "'\"\\") { i += 1 }
                let word = i
                while isWord(i) { i += 1 }
                if i > word, !isDigit(word) { heredocs.append((Array(units[word..<i]), indented)) }
                if at(i, in: "'\"") { i += 1 }
            } else if at(i, is: "\n") {
                i += 1
                for heredoc in heredocs {
                    // No end marker means it was a shift, as in $((1 << n)).
                    guard let end = heredocEnd(i, heredoc.word, heredoc.indented) else { continue }
                    add(i, end, .string)
                    i = end
                }
                heredocs = []
            } else {
                i += 1
            }
        }
    }

    private func pythonString(_ start: Int) -> Int {
        let quote = units[start]
        let triple = at(start + 1) == quote && at(start + 2) == quote
        var i = start + (triple ? 3 : 1)
        while i < units.count {
            if at(i, is: "\\") {
                i += 2
            } else if units[i] == quote, !triple || (at(i + 1) == quote && at(i + 2) == quote) {
                return i + (triple ? 3 : 1)
            } else if units[i] == 10, !triple {
                return i
            } else {
                i += 1
            }
        }
        return units.count
    }

    /// Follows $(…) inside double quotes, which may hold quotes of its own.
    private func bashString(_ start: Int, depth: Int = 0) -> Int {
        let double = at(start, is: "\"")
        let escapes = double || at(start - 1, is: "$")
        var i = start + 1
        while i < units.count {
            if escapes, at(i, is: "\\") {
                i += 2
            } else if units[i] == units[start] {
                return i + 1
            } else if double, depth < 20, at(i, is: "$"), at(i + 1, is: "(") {
                var open = 1
                i += 2
                while i < units.count, open > 0 {
                    if at(i, is: "\\") { i += 2; continue }
                    if at(i, in: "\"'") { i = bashString(i, depth: depth + 1); continue }
                    if at(i, is: "(") { open += 1 } else if at(i, is: ")") { open -= 1 }
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return units.count
    }

    private func heredocEnd(_ start: Int, _ word: [UInt16], _ indented: Bool) -> Int? {
        var line = start
        while line < units.count {
            let end = endOfLine(line)
            var text = units[line..<end]
            if indented { text = text.drop { $0 == 9 } }
            if text.elementsEqual(word) { return end }
            line = end + 1
        }
        return nil
    }
}
