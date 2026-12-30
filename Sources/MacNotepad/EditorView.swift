import AppKit
import NotepadCore

private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
    info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                        options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
}

/// Holds whichever view the current tab shows, and accepts dropped files.
final class FileDropView: NSView {
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ view: NSView) {
        if view.superview === self { return }
        subviews.forEach { $0.removeFromSuperview() }
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(droppedFiles(sender))
        return true
    }
}

/// Opens dropped files instead of inserting their paths.
final class PlainTextView: NSTextView {
    var onDrop: (([URL]) -> Void)?
    /// The selected text, when it is worth marking elsewhere: part of one line, not blank.
    private var marked: String?

    func updateMarked() {
        let range = selectedRange()
        var text: String?
        if (1...200).contains(range.length) {
            let selection = (string as NSString).substring(with: range)
            if !selection.contains("\n"), !selection.allSatisfy(\.isWhitespace) { text = selection }
        }
        guard text != marked else { return }
        marked = text
        needsDisplay = true
    }

    /// Marks other copies of the selected text. Only the part being drawn is
    /// searched, so this costs the same in a large file.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let marked, let layoutManager, let textContainer else { return }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let drawn = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let text = string as NSString
        // Whole lines, so matches are the same however the view is redrawn.
        var search = text.lineRange(for: drawn)
        let end = NSMaxRange(search)
        let selected = selectedRange()
        NSColor.systemYellow.withAlphaComponent(0.4).setFill()
        while search.length > 0 {
            let match = text.range(of: marked, options: .literal, range: search)
            if match.location == NSNotFound { break }
            search = NSRange(location: NSMaxRange(match), length: end - NSMaxRange(match))
            if NSIntersectionRange(match, selected).length > 0 || NSIntersectionRange(match, drawn).length == 0 { continue }
            let range = layoutManager.glyphRange(forCharacterRange: match, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(forGlyphRange: range,
                                                  withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                  in: textContainer) { box, _ in
                box.offsetBy(dx: origin.x, dy: origin.y).fill(using: .sourceOver)
            }
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = droppedFiles(sender)
        if files.isEmpty { return super.performDragOperation(sender) }
        onDrop?(files)
        return true
    }
}

/// One tab's editor: a plain text view with line numbers and its own undo history.
final class EditorView: NSScrollView, NSTextViewDelegate, NSLayoutManagerDelegate {
    let textView: PlainTextView
    var onChange: (() -> Void)?
    var onSelectionChange: (() -> Void)?
    var onDrop: (([URL]) -> Void)? {
        get { textView.onDrop }
        set { textView.onDrop = newValue }
    }

    /// The language to colour, or nil for plain text.
    var language: Language? {
        didSet { if language != oldValue { highlight() } }
    }
    private var spans: [Highlighter.Span] = []

    private let history = UndoManager()
    private var ruler: LineNumberRuler!
    /// UTF-16 offset of the start of every line; rebuilt after edits.
    private var cachedStarts: [Int]?

    var length: Int { textView.textStorage?.length ?? 0 }

    var lineStarts: [Int] {
        if let cachedStarts { return cachedStarts }
        var starts = [0]
        var offset = 0
        for unit in textView.string.utf16 {
            offset += 1
            if unit == 10 { starts.append(offset) }
        }
        cachedStarts = starts
        return starts
    }

    init(text: String, fontSize: Double, wordWrap: Bool) {
        // Build a TextKit 1 stack explicitly; the line number ruler relies on it.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        let textContainer = NSTextContainer(size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(textContainer)
        textView = PlainTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 500), textContainer: textContainer)
        super.init(frame: NSRect(x: 0, y: 0, width: 500, height: 500))

        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Keep exactly what is typed.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .textColor
        textView.textContainerInset = NSSize(width: 2, height: 4)

        documentView = textView
        hasVerticalScroller = true
        setFontSize(fontSize)
        textView.string = text
        textView.delegate = self
        layout.delegate = self

        ruler = LineNumberRuler(editor: self)
        verticalRulerView = ruler
        hasVerticalRuler = true
        rulersVisible = true
        setWordWrap(wordWrap)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setFontSize(_ size: Double) {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        textView.font = font
        textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        ruler?.needsDisplay = true
    }

    func setWordWrap(_ wrap: Bool) {
        let huge = CGFloat.greatestFiniteMagnitude
        hasHorizontalScroller = !wrap
        textView.isHorizontallyResizable = !wrap
        textView.autoresizingMask = wrap ? [.width] : []
        textView.textContainer?.widthTracksTextView = wrap
        textView.textContainer?.size = NSSize(width: wrap ? contentSize.width : huge, height: huge)
        if wrap { textView.setFrameSize(NSSize(width: contentSize.width, height: textView.frame.height)) }
        textView.needsDisplay = true
        ruler?.needsDisplay = true
    }

    func replaceAll(_ text: String) {
        textView.string = text
        history.removeAllActions()
        cachedStarts = nil
        highlight()
        onChange?()
        ruler.needsDisplay = true
    }

    // MARK: - Syntax colours

    private func highlight() {
        guard language != nil || !spans.isEmpty else { return }
        // Runs on every edit, so very large files stay plain.
        if let language, length <= 1_000_000 {
            spans = Highlighter.spans(textView.string, language: language)
        } else {
            spans = []
        }
        textView.needsDisplay = true
    }

    /// Supplies colours only for text being drawn; the text itself is never styled.
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldUseTemporaryAttributes attributes: [NSAttributedString.Key: Any] = [:],
                       forDrawingToScreen toScreen: Bool, atCharacterIndex index: Int,
                       effectiveRange: NSRangePointer?) -> [NSAttributedString.Key: Any]? {
        guard toScreen, !spans.isEmpty else { return attributes }
        // The first span that ends after `index`.
        var low = 0, high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(spans[mid].range) <= index { low = mid + 1 } else { high = mid }
        }
        let span = low < spans.count ? spans[low] : nil
        let inside = span.map { $0.range.location <= index } ?? false
        if let effectiveRange {
            let start = inside ? span!.range.location : (low > 0 ? NSMaxRange(spans[low - 1].range) : 0)
            let end = inside ? NSMaxRange(span!.range) : (span?.range.location ?? length)
            let range = NSIntersectionRange(effectiveRange.pointee, NSRange(location: start, length: end - start))
            if range.length > 0 { effectiveRange.pointee = range }
        }
        guard inside, let span else { return attributes }
        let color: NSColor
        switch span.kind {
        case .comment: color = .secondaryLabelColor
        case .string: color = .systemRed
        case .keyword: color = .systemPurple
        case .number: color = .systemBlue
        }
        return attributes.merging([.foregroundColor: color]) { _, new in new }
    }

    private func lineIndex(at offset: Int) -> Int {
        let starts = lineStarts
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func lineNumber(at offset: Int) -> Int { lineIndex(at: offset) + 1 }

    func cursorPosition() -> (line: Int, column: Int, selected: Int) {
        let range = textView.selectedRange()
        let index = lineIndex(at: range.location)
        return (index + 1, range.location - lineStarts[index] + 1, range.length)
    }

    func goTo(line: Int) {
        let index = min(max(line, 1), lineStarts.count) - 1
        textView.setSelectedRange(NSRange(location: lineStarts[index], length: 0))
        scrollToCursor()
        window?.makeFirstResponder(textView)
    }

    func scrollToCursor() {
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func textDidChange(_ notification: Notification) {
        cachedStarts = nil
        highlight()
        ruler.needsDisplay = true
        onChange?()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView.updateMarked()
        onSelectionChange?()
    }
}
