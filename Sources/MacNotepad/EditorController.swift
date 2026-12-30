import AppKit
import NotepadCore

final class Tab {
    var state: TabState
    let editor: EditorView
    /// Text as last read from or written to disk; nil if unknown.
    var savedText: String?
    var needsBackup = true

    init(state: TabState, text: String, fontSize: Double, wordWrap: Bool) {
        self.state = state
        editor = EditorView(text: text, fontSize: fontSize, wordWrap: wordWrap)
    }

    var text: String { editor.textView.string }

    var title: String {
        state.path.map { ($0 as NSString).lastPathComponent } ?? state.name
    }

    /// True if closing this tab would lose something.
    var hasUnsavedWork: Bool {
        state.path == nil ? !text.isEmpty : state.isDirty
    }
}

final class EditorController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    let window: NSWindow
    private let store: SessionStore
    private var session: Session
    private var tabs: [Tab] = []
    private var current = 0

    private let tabBar = TabBarView()
    private let container = FileDropView()
    private let table = CSVTableView()
    private let position = NSTextField(labelWithString: "")
    private let details = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let tableButton = NSButton(title: "Table", target: nil, action: nil)
    private var saveTimer: Timer?
    private var detectTimer: Timer?
    private var delimiter: Character?

    var recentFiles: [String] { session.recent }

    init(store: SessionStore) {
        self.store = store
        let loaded = store.load()
        session = loaded.session
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()

        for state in session.tabs {
            tabs.append(restore(state, backup: loaded.texts[state.id]))
        }
        if tabs.isEmpty { tabs.append(makeTab(TabState(name: nextName()), text: "")) }
        current = min(max(session.selected, 0), tabs.count - 1)

        buildWindow()
        select(current)
        scheduleSave()
    }

    // MARK: - Layout

    private func buildWindow() {
        window.title = "MacNotepad"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 480, height: 300)
        window.center()
        window.setFrameAutosaveName("main")

        tabBar.onSelect = { [weak self] in self?.select($0) }
        tabBar.onClose = { [weak self] in self?.close($0) }
        tabBar.onRename = { [weak self] in self?.rename($0) }
        tabBar.onMove = { [weak self] in self?.move($0, to: $1) }
        tabBar.onNew = { [weak self] in self?.newTab(nil) }
        container.onDrop = { [weak self] urls in urls.forEach { self?.open($0) } }

        for label in [position, details, message] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        message.textColor = .systemRed
        tableButton.target = self
        tableButton.action = #selector(toggleTable(_:))
        tableButton.controlSize = .small
        tableButton.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let status = NSStackView(views: [position, message, spacer, details, tableButton])
        status.spacing = 14
        status.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)

        let root = NSView()
        for view in [tabBar, container, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 30),
            container.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            container.bottomAnchor.constraint(equalTo: status.topAnchor),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 26),
        ])
        root.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentView = root
    }

    // MARK: - Tabs

    private var tab: Tab { tabs[current] }

    private func makeTab(_ state: TabState, text: String) -> Tab {
        let tab = Tab(state: state, text: text, fontSize: session.fontSize, wordWrap: session.wordWrap)
        tab.editor.onChange = { [weak self, weak tab] in
            if let self, let tab { self.textChanged(tab) }
        }
        tab.editor.onSelectionChange = { [weak self] in self?.updateStatus() }
        tab.editor.onDrop = { [weak self] urls in urls.forEach { self?.open($0) } }
        return tab
    }

    /// Rebuilds a tab after a restart. Unsaved text always comes from the backup;
    /// a clean file tab takes the newer copy on disk.
    private func restore(_ state: TabState, backup: String?) -> Tab {
        var state = state
        var text = backup ?? ""
        var saved: String?
        if let path = state.path, let disk = read(URL(fileURLWithPath: path)) {
            if !state.isDirty {
                text = disk.text
                saved = disk.text
                state.encoding = disk.encoding
                state.lineEnding = disk.lineEnding
                state.diskDate = modificationDate(path)
            } else if modificationDate(path) == state.diskDate {
                saved = disk.text
            }
        } else if state.path != nil {
            // The file is gone, so the backup is now the only copy.
            state.isDirty = true
        }
        let tab = makeTab(state, text: text)
        tab.savedText = saved
        tab.editor.textView.setSelectedRange(NSRange(location: min(state.cursor, (text as NSString).length), length: 0))
        return tab
    }

    private func nextName() -> String {
        var n = 1
        while tabs.contains(where: { $0.state.path == nil && $0.state.name == "new \(n)" }) { n += 1 }
        return "new \(n)"
    }

    private func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        current = index
        container.show(tab.state.showsTable ? table : tab.editor)
        detectFormat()
        if tab.state.showsTable { showTable() } else { window.makeFirstResponder(tab.editor.textView) }
        tab.editor.scrollToCursor()
        refresh()
        scheduleSave()
    }

    private func refresh() {
        tabBar.items = tabs.map { TabBarView.Item(title: $0.title, dirty: $0.state.isDirty, tooltip: $0.state.path) }
        tabBar.selected = current
        window.title = tab.title
        window.representedURL = tab.state.path.map { URL(fileURLWithPath: $0) }
        updateStatus()
    }

    private func updateStatus() {
        guard tabs.indices.contains(current) else { return }
        let (line, column, selected) = tab.editor.cursorPosition()
        position.stringValue = "Ln \(line), Col \(column)" + (selected > 0 ? "  (\(selected) selected)" : "")
        var parts = [tab.state.encoding.label, tab.state.lineEnding.label]
        if let delimiter {
            parts.insert(delimiter == "\t" ? "TSV" : "CSV (\(delimiter))", at: 0)
        } else if let language = tab.editor.language {
            parts.insert(language.rawValue, at: 0)
        }
        details.stringValue = parts.joined(separator: "   ")
        tableButton.isHidden = delimiter == nil && !tab.state.showsTable
        tableButton.title = tab.state.showsTable ? "Text" : "Table"
    }

    private func textChanged(_ tab: Tab) {
        let wasDirty = tab.state.isDirty
        tab.needsBackup = true
        if let saved = tab.savedText {
            tab.state.isDirty = (saved as NSString).length != tab.editor.length || saved != tab.text
        } else {
            tab.state.isDirty = tab.state.path != nil || tab.editor.length > 0
        }
        if tab.state.isDirty != wasDirty { refresh() } else { updateStatus() }
        scheduleSave()
        detectTimer?.invalidate()
        detectTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.detectFormat()
            self?.updateStatus()
        }
    }

    @objc func newTab(_ sender: Any?) {
        tabs.append(makeTab(TabState(name: nextName()), text: ""))
        select(tabs.count - 1)
    }

    @objc func closeCurrentTab(_ sender: Any?) { close(current) }
    @objc func nextTab(_ sender: Any?) { select((current + 1) % tabs.count) }
    @objc func previousTab(_ sender: Any?) { select((current + tabs.count - 1) % tabs.count) }

    private func close(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let closing = tabs[index]
        if closing.hasUnsavedWork {
            select(index)
            let alert = NSAlert()
            alert.messageText = "Save changes to “\(closing.title)”?"
            alert.informativeText = "If you don't save, this tab's unsaved text is discarded."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            switch alert.runModal() {
            case .alertFirstButtonReturn: if !save(closing, asNew: false) { return }
            case .alertThirdButtonReturn: break
            default: return
            }
        }
        guard let i = tabs.firstIndex(where: { $0 === closing }) else { return }
        tabs.remove(at: i)
        if tabs.isEmpty { tabs.append(makeTab(TabState(name: nextName()), text: "")) }
        if current > i || current >= tabs.count { current -= 1 }
        select(max(current, 0))
        flush()
    }

    private func move(_ from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else { return }
        let selected = tab
        tabs.insert(tabs.remove(at: from), at: to)
        current = tabs.firstIndex { $0 === selected } ?? 0
        refresh()
        scheduleSave()
    }

    @objc func renameTab(_ sender: Any?) { rename(current) }

    private func rename(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let target = tabs[index]
        guard let name = ask(target.state.path == nil ? "Rename tab" : "Rename file on disk", value: target.title),
              !name.isEmpty, name != target.title else { return }
        if let path = target.state.path {
            guard !name.contains("/") else { return show("A file name cannot contain “/”.") }
            let destination = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: URL(fileURLWithPath: path), to: destination)
                target.state.path = destination.path
                remember(destination.path)
            } catch {
                NSAlert(error: error).runModal()
                return
            }
        } else {
            target.state.name = name
        }
        detectFormat()
        refresh()
        flush()
    }

    // MARK: - Files

    private func read(_ url: URL) -> (text: String, encoding: TextEncoding, lineEnding: LineEnding)? {
        (try? Data(contentsOf: url)).flatMap { try? TextFile.decode($0) }
    }

    private func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private func remember(_ path: String) {
        session.recent.removeAll { $0 == path }
        session.recent.insert(path, at: 0)
        session.recent = Array(session.recent.prefix(12))
    }

    func open(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let i = tabs.firstIndex(where: { $0.state.path == path }) { return select(i) }
        do {
            let file = try TextFile.decode(try Data(contentsOf: url))
            let state = TabState(name: url.lastPathComponent, path: path, encoding: file.encoding,
                                 lineEnding: file.lineEnding, diskDate: modificationDate(path))
            let opened = makeTab(state, text: file.text)
            opened.savedText = file.text
            // Replace a lone, untouched tab.
            if tabs.count == 1 && tabs[0].state.path == nil && tabs[0].text.isEmpty { tabs.removeAll() }
            tabs.append(opened)
            remember(path)
            select(tabs.count - 1)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not open “\(url.lastPathComponent)”"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }

    @objc func saveDocument(_ sender: Any?) { save(tab, asNew: false) }
    @objc func saveDocumentAs(_ sender: Any?) { save(tab, asNew: true) }

    @discardableResult
    private func save(_ target: Tab, asNew: Bool) -> Bool {
        var path = asNew ? nil : target.state.path
        if path == nil {
            let panel = NSSavePanel()
            let title = target.title
            let ext = Language.detect(target.text, fileName: title)?.fileExtension ?? "txt"
            panel.nameFieldStringValue = (title as NSString).pathExtension.isEmpty ? "\(title).\(ext)" : title
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            path = url.standardizedFileURL.path
        } else if let existing = path, let onDisk = modificationDate(existing), onDisk != target.state.diskDate {
            let alert = NSAlert()
            alert.messageText = "“\(target.title)” was changed by another program."
            alert.informativeText = "Saving replaces the version on disk with yours."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Replace")
            if alert.runModal() != .alertSecondButtonReturn { return false }
        }
        guard let path else { return false }

        do {
            var data: Data
            do {
                data = try TextFile.encode(target.text, encoding: target.state.encoding, lineEnding: target.state.lineEnding)
            } catch let error as TextFileError {
                let alert = NSAlert()
                alert.messageText = error.localizedDescription
                alert.addButton(withTitle: "Save as UTF-8")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() != .alertFirstButtonReturn { return false }
                target.state.encoding = .utf8
                data = try TextFile.encode(target.text, encoding: .utf8, lineEnding: target.state.lineEnding)
            }
            // Writing through a symlink keeps the link in place.
            try data.write(to: URL(fileURLWithPath: path).resolvingSymlinksInPath(), options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }

        target.state.path = path
        target.state.isDirty = false
        target.state.diskDate = modificationDate(path)
        target.savedText = target.text
        target.needsBackup = true
        remember(path)
        detectFormat()
        refresh()
        flush()
        return true
    }

    /// Reloads clean tabs whose file changed on disk. Dirty tabs are left alone
    /// and ask before overwriting on save.
    func checkForExternalChanges() {
        var changed = false
        for tab in tabs {
            guard let path = tab.state.path else { continue }
            let date = modificationDate(path)
            if date == nil {
                if !tab.state.isDirty {
                    tab.state.isDirty = true
                    tab.savedText = nil
                    changed = true
                }
            } else if date != tab.state.diskDate, !tab.state.isDirty, let disk = read(URL(fileURLWithPath: path)) {
                tab.state.diskDate = date
                tab.state.encoding = disk.encoding
                tab.state.lineEnding = disk.lineEnding
                tab.savedText = disk.text
                tab.editor.replaceAll(disk.text)
                changed = true
            }
        }
        if changed { select(current) }
    }

    // MARK: - Auto-save

    private func scheduleSave() {
        // Not restarted by later keystrokes, so continuous typing is still saved.
        guard saveTimer == nil else { return }
        saveTimer = Timer(timeInterval: 0.8, repeats: false) { [weak self] _ in self?.flush() }
        RunLoop.main.add(saveTimer!, forMode: .common)
    }

    @discardableResult
    func flush() -> Bool {
        saveTimer?.invalidate()
        saveTimer = nil
        session.selected = current
        session.tabs = tabs.map { tab in
            tab.state.cursor = tab.editor.textView.selectedRange().location
            return tab.state
        }
        var changed: [UUID: String] = [:]
        for tab in tabs where tab.needsBackup { changed[tab.state.id] = tab.text }
        do {
            try store.save(session, changed: changed)
            tabs.forEach { $0.needsBackup = false }
            message.stringValue = ""
            return true
        } catch {
            show("Auto-save failed: \(error.localizedDescription)")
            return false
        }
    }

    private func show(_ text: String) { message.stringValue = text }

    func windowWillClose(_ notification: Notification) { flush() }

    // MARK: - View commands

    private func detectFormat() {
        tab.editor.language = Language.detect(tab.text, fileName: tab.title)
        delimiter = tab.editor.language == nil ? CSV.detect(tab.text, fileName: tab.title) : nil
    }

    private func showTable() {
        table.load(CSV.parse(tab.text, delimiter: delimiter ?? ",", limit: 100_001), fontSize: session.fontSize)
        window.makeFirstResponder(table.table)
    }

    @objc func toggleTable(_ sender: Any?) {
        detectFormat()
        guard tab.state.showsTable || delimiter != nil else { return NSSound.beep() }
        tab.state.showsTable.toggle()
        select(current)
    }

    @objc func toggleWordWrap(_ sender: Any?) {
        session.wordWrap.toggle()
        tabs.forEach { $0.editor.setWordWrap(session.wordWrap) }
        scheduleSave()
    }

    private func setFontSize(_ size: Double) {
        session.fontSize = min(max(size, 8), 48)
        tabs.forEach { $0.editor.setFontSize(session.fontSize) }
        if tab.state.showsTable { showTable() }
        scheduleSave()
    }

    @objc func zoomIn(_ sender: Any?) { setFontSize(session.fontSize + 1) }
    @objc func zoomOut(_ sender: Any?) { setFontSize(session.fontSize - 1) }
    @objc func zoomReset(_ sender: Any?) { setFontSize(13) }

    @objc func goToLine(_ sender: Any?) {
        guard !tab.state.showsTable, let value = ask("Go to line", value: ""), let line = Int(value) else { return }
        tab.editor.goTo(line: line)
    }

    private func ask(_ title: String, value: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleWordWrap(_:)): item.state = session.wordWrap ? .on : .off
        case #selector(toggleTable(_:)):
            item.state = tab.state.showsTable ? .on : .off
            return tab.state.showsTable || delimiter != nil
        default: break
        }
        return true
    }
}
