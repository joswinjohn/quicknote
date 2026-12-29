import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate,
                         NSToolbarDelegate, NSMenuItemValidation {
    private let store = NoteStore()
    private let root = RootView()
    private var window: NSWindow!
    private var sidebar: SidebarView?

    private var noteURL: URL?   // nil until a new note is first saved
    private var dirty = false
    private var saveTimer: Timer?

    private var text: String { root.textView.string }
    private let defaults = UserDefaults.standard

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = makeMainMenu()
        makeWindow()
        window.makeKeyAndOrderFront(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        if CommandLine.arguments.contains("--launch-time") { reportLaunchTime() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !window.isVisible && !window.isMiniaturized {
            newNote(nil)
            window.makeKeyAndOrderFront(nil)
            return false
        }
        return true
    }

    func applicationDidResignActive(_ notification: Notification) { save() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        saveFrame()
        if leaveNote() {
            store.trashUnusedImages()
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = "This note couldn’t be saved. Quit anyway?"
        alert.informativeText = "Your latest changes will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Window

    private func makeWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 396, height: 390),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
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
        applyFont()

        let saved = NSRectFromString(defaults.string(forKey: "windowFrame") ?? "")
        if saved.width >= 340, NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) {
            window.setFrame(saved, display: false)
        } else {
            window.center()
        }
        window.initialFirstResponder = root.textView
        window.makeFirstResponder(root.textView)
        window.level = defaults.bool(forKey: "keepOnTop") ? .floating : .normal
    }

    /// Stores the frame as it is without the sidebar, because the app always opens with it closed.
    private func saveFrame() {
        guard !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frame
        if root.sidebarOpen, frame.width - RootView.sidebarWidth >= 340 {
            frame.origin.x += RootView.sidebarWidth
            frame.size.width -= RootView.sidebarWidth
        }
        defaults.set(NSStringFromRect(frame), forKey: "windowFrame")
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        root.textView.finishEquation()
        return save()
    }

    func windowWillClose(_ notification: Notification) {
        if root.sidebarOpen { setSidebar(open: false, animated: false) }
        saveFrame()
        newNote(nil)
    }

    @objc func toggleNotes(_ sender: Any?) { setSidebar(open: !root.sidebarOpen, animated: true) }

    private func setSidebar(open: Bool, animated: Bool) {
        if sidebar == nil {
            let view = SidebarView(store: store)
            view.contentWidth = RootView.sidebarWidth - 8
            view.onOpen = { [weak self] in self?.open($0) }
            view.onDelete = { [weak self] in self?.delete($0) }
            view.onFocusEditor = { [weak self] in self?.focusEditor() }
            sidebar = view
            root.sidebar = view
        }
        if open {
            save()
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

    private func open(_ url: URL) {
        guard url.lastPathComponent != noteURL?.lastPathComponent, leaveNote() else { return }
        do { show(try store.read(url), url: url) } catch { NSAlert(error: error).runModal() }
    }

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
        if let noteURL { delete(noteURL) } else { show("", url: nil) }
    }

    private func delete(_ url: URL) {
        let isCurrent = url.lastPathComponent == noteURL?.lastPathComponent
        if isCurrent && !save() { return }
        do { try store.trash(url) } catch {
            NSAlert(error: error).runModal()
            return
        }
        if isCurrent { show("", url: nil) } else { refreshSidebar() }
    }

    /// Writes pending changes. Returns false, leaving the note open and unsaved, if that fails.
    @discardableResult
    private func save() -> Bool {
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
        refreshSidebar()
        return true
    }

    private var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    /// Saves before another note replaces this one, and drops the file of a note that was emptied.
    private func leaveNote() -> Bool {
        root.textView.finishEquation()
        guard save() else { return false }
        if let noteURL, isBlank { try? store.trash(noteURL) }
        return true
    }

    private func refreshSidebar() {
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

    @objc func toggleKeepOnTop(_ sender: Any?) {
        let onTop = window.level != .floating
        window.level = onTop ? .floating : .normal
        defaults.set(onTop, forKey: "keepOnTop")
    }

    private static let designs: [(name: String, design: NSFontDescriptor.SystemDesign)] = [
        ("System", .default), ("Serif", .serif), ("Rounded", .rounded), ("Monospaced", .monospaced),
    ]
    private var fontSize: CGFloat {
        let size = defaults.double(forKey: "fontSize")
        return size == 0 ? 14 : size
    }

    private func applyFont() {
        let base = NSFont.systemFont(ofSize: fontSize)
        let index = min(max(defaults.integer(forKey: "fontDesign"), 0), Self.designs.count - 1)
        let descriptor = base.fontDescriptor.withDesign(Self.designs[index].design)
        root.setFont(descriptor.flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base)
    }

    @objc func pickDesign(_ sender: NSMenuItem) {
        defaults.set(sender.tag, forKey: "fontDesign")
        applyFont()
    }

    @objc func biggerText(_ sender: Any?) { setFontSize(fontSize + 1) }
    @objc func smallerText(_ sender: Any?) { setFontSize(fontSize - 1) }
    @objc func actualSize(_ sender: Any?) { setFontSize(14) }
    private func setFontSize(_ size: CGFloat) {
        defaults.set(min(max(size, 10), 36), forKey: "fontSize")
        applyFont()
    }

    @objc private func showFormatMenu(_ sender: NSButton) {
        let menu = NSMenu()
        addMarkdownItems(to: menu)
        menu.addItem(.separator())
        addDesignItems(to: menu)
        menu.addItem(.separator())
        addSizeItems(to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: sender)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleNotes): item.title = root.sidebarOpen ? "Hide Notes" : "Show Notes"
        case #selector(toggleKeepOnTop): item.state = window.level == .floating ? .on : .off
        case #selector(pickDesign): item.state = item.tag == defaults.integer(forKey: "fontDesign") ? .on : .off
        case #selector(copyNote): return !text.isEmpty
        case #selector(deleteNote): return noteURL != nil || !text.isEmpty
        default: break
        }
        return true
    }

    // MARK: Menus

    @discardableResult
    private func add(_ title: String, _ action: Selector, _ key: String = "",
                     _ modifiers: NSEvent.ModifierFlags = .command, to menu: NSMenu, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        menu.addItem(item)
        return item
    }

    // No target: these go to the editor and are disabled while something else has focus.
    private func addMarkdownItems(to menu: NSMenu) {
        add("Bold", #selector(NoteTextView.markdownBold), "b", to: menu)
        add("Italic", #selector(NoteTextView.markdownItalic), "i", to: menu)
        add("Strikethrough", #selector(NoteTextView.markdownStrikethrough), "x", [.command, .shift], to: menu)
        menu.addItem(.separator())
        for (level, name) in ["Body", "Large Heading", "Medium Heading", "Small Heading"].enumerated() {
            add(name, #selector(NoteTextView.markdownHeading), "\(level)", [.command, .option], to: menu).tag = level
        }
        menu.addItem(.separator())
        add("Bulleted List", #selector(NoteTextView.markdownBullets), "8", [.command, .option], to: menu)
        add("Numbered List", #selector(NoteTextView.markdownNumbers), "7", [.command, .option], to: menu)
        add("Equation", #selector(NoteTextView.insertEquation), "e", [.command, .shift], to: menu)
        add("Horizontal Line", #selector(NoteTextView.markdownRule), to: menu)
    }

    private func addDesignItems(to menu: NSMenu) {
        for (index, entry) in Self.designs.enumerated() {
            add(entry.name, #selector(pickDesign), to: menu, target: self).tag = index
        }
    }

    private func addSizeItems(to menu: NSMenu) {
        add("Bigger", #selector(biggerText), "+", to: menu, target: self)
        add("Smaller", #selector(smallerText), "-", to: menu, target: self)
        add("Actual Size", #selector(actualSize), "0", to: menu, target: self)
    }

    private func addFind(to menu: NSMenu) {
        add("Find…", #selector(NSTextView.performFindPanelAction), "f", to: menu, target: root.textView).tag =
            Int(NSFindPanelAction.showFindPanel.rawValue)
    }

    private func makeCommandMenu() -> NSMenu {
        let menu = NSMenu()
        add("New Note", #selector(newNote), "n", to: menu, target: self)
        add("Show Notes", #selector(toggleNotes), "\\", to: menu, target: self)
        addFind(to: menu)
        add("Copy Note", #selector(copyNote), "c", [.command, .shift], to: menu, target: self)
        menu.addItem(.separator())
        add("Keep on Top", #selector(toggleKeepOnTop), "t", [.command, .shift], to: menu, target: self)
        menu.addItem(.separator())
        add("Move to Trash", #selector(deleteNote), "\u{8}", [.command, .shift], to: menu, target: self)
        return menu
    }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let menu = NSMenu(title: title)
            build(menu)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        submenu("QuickNote") {
            add("About QuickNote", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), to: $0)
            $0.addItem(.separator())
            add("Hide QuickNote", #selector(NSApplication.hide), "h", to: $0)
            add("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option], to: $0)
            $0.addItem(.separator())
            add("Quit QuickNote", #selector(NSApplication.terminate), "q", to: $0)
        }
        submenu("File") {
            add("New Note", #selector(newNote), "n", to: $0, target: self)
            add("Copy Note", #selector(copyNote), "c", [.command, .shift], to: $0, target: self)
            add("Close", #selector(NSWindow.performClose), "w", to: $0)
            $0.addItem(.separator())
            add("Move to Trash", #selector(deleteNote), "\u{8}", [.command, .shift], to: $0, target: self)
        }
        submenu("Edit") {
            add("Undo", Selector(("undo:")), "z", to: $0)
            add("Redo", Selector(("redo:")), "z", [.command, .shift], to: $0)
            $0.addItem(.separator())
            add("Cut", #selector(NSText.cut), "x", to: $0)
            add("Copy", #selector(NSText.copy(_:)), "c", to: $0)
            add("Paste", #selector(NSText.paste), "v", to: $0)
            add("Select All", #selector(NSText.selectAll), "a", to: $0)
            $0.addItem(.separator())
            addFind(to: $0)
        }
        submenu("Format") { addMarkdownItems(to: $0) }
        submenu("View") {
            add("Show Notes", #selector(toggleNotes), "\\", to: $0, target: self)
            add("Keep on Top", #selector(toggleKeepOnTop), "t", [.command, .shift], to: $0, target: self)
            $0.addItem(.separator())
            addSizeItems(to: $0)
        }
        submenu("Window") {
            add("Minimize", #selector(NSWindow.performMiniaturize), "m", to: $0)
            add("Zoom", #selector(NSWindow.performZoom), to: $0)
        }
        return main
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

    // MARK: Diagnostics

    /// `QuickNote --launch-time` prints the time from process start until the window is ready to type in.
    private func reportLaunchTime() {
        DispatchQueue.main.async {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
            let start = info.kp_proc.p_starttime
            let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
            print(String(format: "ready in %.0f ms", (Date().timeIntervalSince1970 - started) * 1000))
            fflush(stdout)
        }
    }
}
