import Foundation

public enum TextEncoding: String, Codable {
    case utf8, utf8BOM, utf16LE, utf16BE, windows1252, latin1

    public var label: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 BOM"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .windows1252: return "Windows-1252"
        case .latin1: return "Latin-1"
        }
    }

    var bom: [UInt8] {
        switch self {
        case .utf8BOM: return [0xEF, 0xBB, 0xBF]
        case .utf16LE: return [0xFF, 0xFE]
        case .utf16BE: return [0xFE, 0xFF]
        default: return []
        }
    }

    var foundation: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .windows1252: return .windowsCP1252
        case .latin1: return .isoLatin1
        }
    }
}

public enum LineEnding: String, Codable {
    case lf, crlf, cr
    public var label: String { rawValue.uppercased() }
    public var characters: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }
}

public enum TextFileError: LocalizedError {
    case binary, unencodable(TextEncoding)
    public var errorDescription: String? {
        switch self {
        case .binary: return "This looks like a binary file, not text."
        case .unencodable(let e): return "Some characters cannot be written as \(e.label)."
        }
    }
}

public enum TextFile {
    /// Returns the text with line endings normalised to "\n".
    public static func decode(_ data: Data) throws -> (text: String, encoding: TextEncoding, lineEnding: LineEnding) {
        var encoding = TextEncoding.utf8
        var text: String?
        for candidate in [TextEncoding.utf8BOM, .utf16LE, .utf16BE] where data.starts(with: candidate.bom) {
            encoding = candidate
            text = String(data: data.dropFirst(candidate.bom.count), encoding: candidate.foundation)
            break
        }
        if text == nil {
            if data.prefix(8000).contains(0) { throw TextFileError.binary }
            for candidate in [TextEncoding.utf8, .windows1252, .latin1] {
                if let s = String(data: data, encoding: candidate.foundation) {
                    encoding = candidate
                    text = s
                    break
                }
            }
        }
        guard var result = text else { throw TextFileError.binary }

        // Count on unicode scalars: Swift treats "\r\n" as a single Character.
        var lf = 0, crlf = 0, cr = 0
        var previousWasCR = false
        for scalar in result.unicodeScalars {
            if scalar == "\n" {
                if previousWasCR { crlf += 1; cr -= 1 } else { lf += 1 }
            } else if scalar == "\r" {
                cr += 1
            }
            previousWasCR = scalar == "\r"
        }
        var ending = LineEnding.lf
        if crlf > lf && crlf >= cr { ending = .crlf } else if cr > lf && cr > crlf { ending = .cr }
        if crlf + cr > 0 { result = normalise(result) }
        return (result, encoding, ending)
    }

    public static func normalise(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    public static func encode(_ text: String, encoding: TextEncoding, lineEnding: LineEnding) throws -> Data {
        let out = lineEnding == .lf ? text : text.replacingOccurrences(of: "\n", with: lineEnding.characters)
        guard let body = out.data(using: encoding.foundation) else {
            throw TextFileError.unencodable(encoding)
        }
        return Data(encoding.bom) + body
    }
}
