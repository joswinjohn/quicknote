import AppKit

/// One window and the note it shows.
final class NoteWindow: NSObject, NSWindowDelegate, NSTextViewDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let window: NSWindow
    private unowned let app: AppDelegate
    private let store: NoteStore
    private let root = RootView()
    private var sidebar: SidebarView?

    private var noteURL: URL?   // nil until a new note is first saved
    private var dirty = false
    private var saveTimer: Timer?

    private var text: String { root.textView.string }

    // MARK: Window

    init(app: AppDelegate, store: NoteStore) {
        self.app = app
        self.store = store
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 396, height: 390),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Untitled"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 340, height: 240)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        window.contentView = root
        root.textView.delegate = self
        root.textView.images = store.images
        root.formatButton.target = self
        root.formatButton.action = #selector(showFormatMenu)
        window.initialFirstResponder = root.textView
        window.makeFirstResponder(root.textView)
    }

    /// The frame as it is without the sidebar, because windows always open with it closed. Nil in full screen.
    var editorFrame: NSRect? {
        guard !window.styleMask.contains(.fullScreen) else { return nil }
        var frame = window.frame
        if root.sidebarOpen, frame.width - RootView.sidebarWidth >= 340 {
            frame.origin.x += RootView.sidebarWidth
            frame.size.width -= RootView.sidebarWidth
        }
        return frame
    }

    func setFont(_ font: NSFont) { root.setFont(font) }

    func bringForward() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Closing the last window quits. applicationShouldTerminate saves the note, or keeps the window open if it can't.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if app.isOnlyWindow(self) {
            NSApp.terminate(nil)
            return false
        }
        return leaveNote() || confirmLosingChanges("Close")
    }

    func windowWillClose(_ notification: Notification) {
        saveTimer?.invalidate()
        app.windowClosed(self)
    }

    /// Asks what to do about a note that couldn't be saved. True means its changes can be dropped.
    func confirmLosingChanges(_ action: String) -> Bool {
        bringForward()
        let alert = NSAlert()
        alert.messageText = "This note couldn’t be saved. \(action) anyway?"
        alert.informativeText = "Your latest changes will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "\(action) Anyway").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func toggleNotes(_ sender: Any?) { setSidebar(open: !root.sidebarOpen, animated: true) }

    private func setSidebar(open: Bool, animated: Bool) {
        if sidebar == nil {
            let view = SidebarView(store: store)
            view.contentWidth = RootView.sidebarWidth - 8
            view.onOpen = { [weak self] in self?.openFromSidebar($0) }
            view.onOpenInNewWindow = { [weak self] in self?.app.openInNewWindow($0) }
            view.onDelete = { [weak self] in self?.app.delete($0) }
            view.onFocusEditor = { [weak self] in self?.focusEditor() }
            sidebar = view
            root.sidebar = view
        }
        if open {
            app.saveAll()
            sidebar?.reload(current: noteURL)
        } else {
            focusEditor()
        }

        window.minSize.width = open ? 340 + RootView.sidebarWidth : 340
        if window.styleMask.contains(.fullScreen) {
            root.sidebarOpen = open
            return
        }
        // Grow to the left so the text stays where it is, unless there is no room on that side.
        let editorWidth = root.bounds.width - (root.sidebarOpen ? RootView.sidebarWidth : 0)
        var frame = window.frame
        let right = frame.maxX
        frame.size.width = editorWidth + (open ? RootView.sidebarWidth : 0)
        frame.origin.x = right - frame.width
        if open, let screen = window.screen?.visibleFrame { frame.origin.x = max(frame.origin.x, screen.minX) }

        root.pinnedEditorWidth = editorWidth
        let animate = animated && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animate)
        root.sidebarOpen = open
        root.pinnedEditorWidth = nil
    }

    private func focusEditor() { window.makeFirstResponder(root.textView) }

    // MARK: Notes

    @objc func newNote(_ sender: Any?) {
        guard leaveNote() else { return }
        show("", url: nil)
        focusEditor()
    }

    /// Two windows never edit the same note: if it is already open, its window comes forward instead.
    private func openFromSidebar(_ url: URL) {
        guard !shows(url) else { return }
        if app.focusWindow(showing: url) { return refreshSidebar() }
        open(url)
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        guard leaveNote() else { return false }
        do { show(try store.read(url), url: url) } catch {
            NSAlert(error: error).runModal()
            return false
        }
        return true
    }

    func shows(_ url: URL) -> Bool { url.lastPathComponent == noteURL?.lastPathComponent }

    private func show(_ string: String, url: URL?) {
        noteURL = url
        dirty = false
        root.textView.string = string
        root.textView.restyleAll()
        root.textView.undoManager?.removeAllActions()
        root.textView.setSelectedRange(NSRange(location: 0, length: 0))
        root.textView.scrollToBeginningOfDocument(nil)
        updateLabels()
        refreshSidebar()
    }

    @objc func deleteNote(_ sender: Any?) {
        // Saving first means the copy in the Trash has the latest text.
        guard save() else { return }
        if let noteURL {
            do { try store.trash(noteURL) } catch {
                NSAlert(error: error).runModal()
                return
            }
        }
        show("", url: nil)
        app.refreshSidebars()
    }

    /// Writes pending changes. Returns false, leaving the note open and unsaved, if that fails.
    @discardableResult
    func save() -> Bool {
        saveTimer?.invalidate()
        saveTimer = nil
        guard dirty else { return true }
        if noteURL == nil && isBlank { return true }
        let url = noteURL ?? store.newURL()
        do {
            try store.write(text, to: url)
        } catch {
            root.count.stringValue = "Couldn’t save: \(error.localizedDescription)"
            NSSound.beep()
            return false
        }
        noteURL = url
        dirty = false
        app.refreshSidebars()
        return true
    }

    private var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
    /// An untouched new note.
    var isUnused: Bool { noteURL == nil && isBlank }

    /// Saves before another note replaces this one, and drops the file of a note that was emptied.
    func leaveNote() -> Bool {
        root.textView.finishEquation()
        guard save() else { return false }
        if let noteURL, isBlank {
            try? store.trash(noteURL)
            app.refreshSidebars()
        }
        return true
    }

    func refreshSidebar() {
        guard root.sidebarOpen else { return }
        // Deferred because this can run inside the table's own selection callback.
        DispatchQueue.main.async { [self] in sidebar?.reload(current: noteURL) }
    }

    func textDidChange(_ notification: Notification) {
        dirty = true
        updateLabels()
        if saveTimer == nil {
            saveTimer = .scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.save() }
        }
    }

    private func updateLabels() {
        var string = text
        string.makeContiguousUTF8()
        root.textView.placeholder.isHidden = !string.isEmpty
        let characters = Markdown.readable(string).count
        root.count.stringValue = characters == 1 ? "1 character" : "\(characters.formatted()) characters"
        let title = NoteStore.title(of: string)
        root.title.stringValue = title
        window.title = title
    }

    // MARK: Commands

    @objc func copyNote(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The sender's tag says which find action to perform.
    @objc func find(_ sender: Any?) { root.textView.performFindPanelAction(sender) }

    @objc private func showFormatMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addMarkdownItems()
        menu.addItem(.separator())
        menu.addDesignItems(target: app)
        menu.addItem(.separator())
        menu.addSizeItems(target: app)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: sender)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleNotes): item.title = root.sidebarOpen ? "Hide Notes" : "Show Notes"
        case #selector(copyNote): return !text.isEmpty
        case #selector(deleteNote): return noteURL != nil || !text.isEmpty
        default: break
        }
        return true
    }

    private func makeCommandMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add("New Window", #selector(AppDelegate.newWindow), "n", target: app)
        menu.add("New Note", #selector(newNote), "t", target: self)
        menu.add("Show Notes", #selector(toggleNotes), "\\", target: self)
        menu.addFind(target: self)
        menu.add("Copy Note", #selector(copyNote), "c", [.command, .shift], target: self)
        menu.addItem(.separator())
        menu.add("Keep on Top", #selector(AppDelegate.toggleKeepOnTop), "t", [.command, .shift], target: app)
        menu.addItem(.separator())
        menu.add("Move to Trash", #selector(deleteNote), "\u{8}", [.command, .shift], target: self)
        return menu
    }

    // MARK: Toolbar

    private static let toolbarItems: [NSToolbarItem.Identifier] =
        [.flexibleSpace, .init("commands"), .init("notes"), .init("new")]
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func configure(_ item: NSToolbarItem, _ label: String, _ symbol: String, _ action: Selector?) -> NSToolbarItem {
            item.label = label
            item.toolTip = label
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.isBordered = true
            if let action {
                item.target = self
                item.action = action
            }
            return item
        }
        switch id.rawValue {
        case "commands":
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.menu = makeCommandMenu()
            item.showsIndicator = false
            return configure(item, "Commands", "command", nil)
        case "notes":
            return configure(NSToolbarItem(itemIdentifier: id), "Notes",
                             "rectangle.portrait.on.rectangle.portrait.angled", #selector(toggleNotes))
        case "new":
            return configure(NSToolbarItem(itemIdentifier: id), "New Note", "plus", #selector(newNote))
        default:
            return nil
        }
    }
}
