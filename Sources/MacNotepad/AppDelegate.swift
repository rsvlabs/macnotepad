import AppKit
import NotepadCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: EditorController!
    private let recentMenu = NSMenu(title: "Open Recent")

    func applicationWillFinishLaunching(_ notification: Notification) {
        // MACNOTEPAD_DATA_DIR lets a test run use a throwaway session.
        let directory: URL
        if let override = ProcessInfo.processInfo.environment["MACNOTEPAD_DATA_DIR"] {
            directory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MacNotepad", isDirectory: true)
        }
        do {
            controller = EditorController(store: try SessionStore(directory: directory))
        } catch {
            NSAlert(error: error).runModal()
            exit(1)
        }
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { controller.open($0) }
        controller.window.makeKeyAndOrderFront(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller.checkForExternalChanges()
    }

    func applicationDidResignActive(_ notification: Notification) {
        controller.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Quitting never asks about unsaved tabs, unless they could not be backed up.
        if controller.flush() { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Unsaved tabs could not be backed up."
        alert.informativeText = "If you quit now, unsaved changes will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: - Menu

    private func buildMenu() {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach { menu.addItem($0) }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }

        func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil,
                  tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = modifiers
            i.target = target
            i.tag = tag
            return i
        }

        func find(_ title: String, _ action: NSTextFinder.Action, _ key: String,
                  _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            item(title, #selector(NSTextView.performTextFinderAction(_:)), key, modifiers, tag: action.rawValue)
        }

        let c = controller!
        _ = submenu("MacNotepad", [
            item("About MacNotepad", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide MacNotepad", #selector(NSApplication.hide(_:)), "h"),
            item("Quit MacNotepad", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recent.submenu = recentMenu
        _ = submenu("File", [
            item("New Tab", #selector(EditorController.newTab(_:)), "t", target: c),
            item("Open…", #selector(EditorController.openDocument(_:)), "o", target: c),
            recent,
            .separator(),
            item("Save", #selector(EditorController.saveDocument(_:)), "s", target: c),
            item("Save As…", #selector(EditorController.saveDocumentAs(_:)), "s", [.command, .shift], target: c),
            item("Rename Tab…", #selector(EditorController.renameTab(_:)), target: c),
            .separator(),
            item("Close Tab", #selector(EditorController.closeCurrentTab(_:)), "w", target: c),
        ])

        _ = submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            find("Find…", .showFindInterface, "f"),
            find("Find and Replace…", .showReplaceInterface, "f", [.command, .option]),
            find("Find Next", .nextMatch, "g"),
            find("Find Previous", .previousMatch, "g", [.command, .shift]),
            find("Use Selection for Find", .setSearchString, "e"),
            item("Go to Line…", #selector(EditorController.goToLine(_:)), "l", target: c),
        ])

        _ = submenu("View", [
            item("Word Wrap", #selector(EditorController.toggleWordWrap(_:)), "z", [.option], target: c),
            item("Table View (CSV)", #selector(EditorController.toggleTable(_:)), "t", [.command, .shift], target: c),
            .separator(),
            item("Zoom In", #selector(EditorController.zoomIn(_:)), "+", target: c),
            item("Zoom Out", #selector(EditorController.zoomOut(_:)), "-", target: c),
            item("Actual Size", #selector(EditorController.zoomReset(_:)), "0", target: c),
        ])

        NSApp.windowsMenu = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Next Tab", #selector(EditorController.nextTab(_:)), "\t", [.control], target: c),
            item("Previous Tab", #selector(EditorController.previousTab(_:)), "\t", [.control, .shift], target: c),
        ])

        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for path in controller.recentFiles {
            let item = NSMenuItem(title: (path as NSString).abbreviatingWithTildeInPath,
                                  action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            menu.addItem(item)
        }
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { controller.open(URL(fileURLWithPath: path)) }
    }
}
