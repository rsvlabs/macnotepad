import AppKit

/// Read-only grid for CSV and TSV text. The first row supplies the headings.
final class CSVTableView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    private var rows: [[String]] = []
    private var font = NSFont.systemFont(ofSize: 13)

    override init(frame: NSRect) {
        super.init(frame: frame)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.gridStyleMask = [.solidVerticalGridLineMask]
        table.style = .plain
        documentView = table
        hasVerticalScroller = true
        hasHorizontalScroller = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func load(_ parsed: [[String]], fontSize: Double) {
        font = .systemFont(ofSize: fontSize)
        table.rowHeight = ceil(fontSize * 1.6)
        table.tableColumns.forEach { table.removeTableColumn($0) }
        let header = parsed.first ?? []
        rows = Array(parsed.dropFirst())
        // Capped so a malformed file cannot create thousands of columns.
        let count = min(parsed.prefix(200).map(\.count).max() ?? 0, 200)

        for i in -1..<count {
            let column = NSTableColumn(identifier: .init(String(i)))
            if i < 0 {
                column.title = "#"
                column.width = 50
            } else {
                column.title = i < header.count ? header[i] : ""
                let longest = parsed.prefix(100).map { i < $0.count ? $0[i].count : 0 }.max() ?? 0
                column.width = min(max(CGFloat(longest) * fontSize * 0.6 + 16, 60), 320)
            }
            table.addTableColumn(column)
        }
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, let i = Int(column.identifier.rawValue) else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let field = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
            let f = NSTextField(labelWithString: "")
            f.identifier = id
            f.lineBreakMode = .byTruncatingTail
            f.isSelectable = true
            return f
        }()
        field.font = font
        field.textColor = i < 0 ? .secondaryLabelColor : .labelColor
        field.stringValue = i < 0 ? String(row + 1) : (i < rows[row].count ? rows[row][i] : "")
        return field
    }
}
