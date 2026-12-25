import AppKit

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
final class EditorView: NSScrollView, NSTextViewDelegate {
    let textView: PlainTextView
    var onChange: (() -> Void)?
    var onSelectionChange: (() -> Void)?
    var onDrop: (([URL]) -> Void)? {
        get { textView.onDrop }
        set { textView.onDrop = newValue }
    }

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
        onChange?()
        ruler.needsDisplay = true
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
        ruler.needsDisplay = true
        onChange?()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        onSelectionChange?()
    }
}
