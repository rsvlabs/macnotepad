import AppKit

final class LineNumberRuler: NSRulerView {
    private unowned let editor: EditorView

    init(editor: EditorView) {
        self.editor = editor
        super.init(scrollView: editor, orientation: .verticalRuler)
        clientView = editor.textView
        clipsToBounds = true
        ruleThickness = 40
        editor.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(redraw),
                                               name: NSView.boundsDidChangeNotification, object: editor.contentView)
    }
    required init(coder: NSCoder) { fatalError() }

    @objc private func redraw() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        let textView = editor.textView
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let size = max((textView.font?.pointSize ?? 13) - 2, 8)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        let digits = String(editor.lineStarts.count).count
        let thickness = max(40, ceil(CGFloat(digits) * size * 0.65) + 14)
        if thickness != ruleThickness {
            DispatchQueue.main.async { [weak self] in self?.ruleThickness = thickness }
        }

        let origin = textView.textContainerOrigin
        func label(_ number: Int, at fragment: NSRect) {
            let string = String(number) as NSString
            let drawn = string.size(withAttributes: attributes)
            let y = convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: textView).y
            string.draw(at: NSPoint(x: bounds.width - drawn.width - 6, y: y + (fragment.height - drawn.height) / 2),
                        withAttributes: attributes)
        }

        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let starts = editor.lineStarts
        var line = editor.lineNumber(at: characters.location) - 1
        while line < starts.count, starts[line] < editor.length, starts[line] <= NSMaxRange(characters) {
            let glyph = layout.glyphIndexForCharacter(at: starts[line])
            label(line + 1, at: layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil))
            line += 1
        }
        // The empty line after a final newline, or in an empty document.
        if line == starts.count - 1, starts[line] == editor.length {
            let extra = layout.extraLineFragmentRect
            if extra.height > 0 { label(line + 1, at: extra) }
        }
    }
}
