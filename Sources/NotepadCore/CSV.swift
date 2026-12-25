import Foundation

public enum CSV {
    /// Parses delimited text, honouring quoted fields. Stops after `limit` rows.
    public static func parse(_ text: String, delimiter: Character, limit: Int = .max) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var i = text.startIndex

        func endRow() {
            row.append(field)
            field = ""
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while i < text.endIndex, rows.count < limit {
            let c = text[i]
            if quoted {
                if c == "\"" {
                    let next = text.index(after: i)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        i = next
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                quoted = true
            } else if c == delimiter {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" {
                endRow()
            } else {
                field.append(c)
            }
            i = text.index(after: i)
        }
        if rows.count < limit && (!field.isEmpty || !row.isEmpty) { endRow() }
        return rows
    }

    /// The delimiter if the text looks tabular, else nil. A .csv or .tsv name is
    /// trusted; other text needs three or more rows of equal width.
    public static func detect(_ text: String, fileName: String = "") -> Character? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "tsv" { return "\t" }
        let sample = String(text.prefix(20_000))
        let truncated = sample.count < text.count

        var best: (delimiter: Character, columns: Int)?
        for delimiter: Character in [",", "\t", ";", "|"] {
            var rows = parse(sample, delimiter: delimiter, limit: 50)
            if truncated && rows.count > 1 && rows.count < 50 { rows.removeLast() }
            guard let columns = rows.first?.count, columns > 1 else { continue }
            let matching = rows.filter { $0.count == columns }.count
            let consistent = ext == "csv" ? matching * 10 >= rows.count * 8
                                          : rows.count >= 3 && matching == rows.count
            if consistent && columns > (best?.columns ?? 0) { best = (delimiter, columns) }
        }
        return best?.delimiter ?? (ext == "csv" ? "," : nil)
    }
}
