import AppKit

/// Draws the tab strip: click to select, drag to reorder, double-click to rename,
/// middle-click or × to close.
final class TabBarView: NSView {
    struct Item {
        var title: String
        var dirty: Bool
        var tooltip: String?
    }

    var items: [Item] = [] { didSet { needsDisplay = true; updateToolTips() } }
    var selected = 0 { didSet { needsDisplay = true } }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onRename: ((Int) -> Void)?
    var onMove: ((Int, Int) -> Void)?
    var onNew: (() -> Void)?

    private var dragging: Int?
    private let plusWidth: CGFloat = 32

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var tabWidth: CGFloat {
        min(180, (bounds.width - plusWidth) / CGFloat(max(items.count, 1)))
    }

    private func rect(_ i: Int) -> NSRect {
        NSRect(x: CGFloat(i) * tabWidth, y: 0, width: tabWidth, height: bounds.height)
    }

    private func closeRect(_ i: Int) -> NSRect {
        let r = rect(i)
        return NSRect(x: r.maxX - 22, y: r.midY - 8, width: 16, height: 16)
    }

    private var plusRect: NSRect {
        NSRect(x: CGFloat(items.count) * tabWidth, y: 0, width: plusWidth, height: bounds.height)
    }

    private func index(at point: NSPoint) -> Int? {
        items.indices.first { rect($0).contains(point) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        updateToolTips()
        needsDisplay = true
    }

    private func updateToolTips() {
        removeAllToolTips()
        for i in items.indices {
            addToolTip(rect(i), owner: (items[i].tooltip ?? items[i].title) as NSString, userData: nil)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        for (i, item) in items.enumerated() {
            let r = rect(i)
            if i == selected {
                NSColor.textBackgroundColor.setFill()
                r.fill()
                NSColor.controlAccentColor.setFill()
                NSRect(x: r.minX, y: 0, width: r.width, height: 2).fill()
            }
            NSColor.separatorColor.setFill()
            NSRect(x: r.maxX - 1, y: 5, width: 1, height: r.height - 10).fill()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: i == selected ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ]
            let title = (item.dirty ? "● " : "") + item.title
            (title as NSString).draw(in: NSRect(x: r.minX + 10, y: 8, width: max(r.width - 36, 0), height: 16),
                                     withAttributes: attributes)
            ("×" as NSString).draw(at: NSPoint(x: closeRect(i).minX + 4, y: closeRect(i).minY - 1),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: 14),
                                                    .foregroundColor: NSColor.secondaryLabelColor])
        }
        ("+" as NSString).draw(at: NSPoint(x: plusRect.minX + 11, y: 5),
                               withAttributes: [.font: NSFont.systemFont(ofSize: 16),
                                                .foregroundColor: NSColor.secondaryLabelColor])
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragging = nil
        if plusRect.contains(point) { onNew?(); return }
        guard let i = index(at: point) else {
            if event.clickCount == 2 { onNew?() }
            return
        }
        if closeRect(i).contains(point) { onClose?(i); return }
        onSelect?(i)
        if event.clickCount == 2 { onRename?(i) } else { dragging = i }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let from = dragging, !items.isEmpty else { return }
        let to = min(max(Int(point.x / tabWidth), 0), items.count - 1)
        if to != from {
            onMove?(from, to)
            dragging = to
        }
    }

    override func mouseUp(with event: NSEvent) { dragging = nil }

    override func otherMouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onClose?(i) }
    }
}
