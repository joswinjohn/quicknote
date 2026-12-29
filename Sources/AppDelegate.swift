import AppKit

/// The app as a whole: its windows, menu bar and the settings that all windows share.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let store = NoteStore()
    private var windows: [NoteWindow] = []
    private let defaults = UserDefaults.standard

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = makeMainMenu()
        newWindow(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        if CommandLine.arguments.contains("--launch-time") { reportLaunchTime() }
    }

    /// `quicknote://new` opens a new note in a new window, for launchers such as Raycast.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme?.lowercased() == "quicknote" && $0.host()?.lowercased() == "new" }) else { return }
        // An unused window is as good as a new one. When the URL launches the app, that is the window it opened with.
        if let unused = windows.first(where: \.isUnused) { unused.bringForward() } else { newWindow(nil) }
        NSApp.activate()
    }

    func applicationDidResignActive(_ notification: Notification) { saveAll() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let frame = frontWindow?.editorFrame { defaults.set(NSStringFromRect(frame), forKey: "windowFrame") }
        var saved = true
        for window in windows where !window.leaveNote() {
            guard window.confirmLosingChanges("Quit") else { return .terminateCancel }
            saved = false
        }
        if saved { store.trashUnusedImages() }
        return .terminateNow
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Windows

    private var frontWindow: NoteWindow? {
        NSApp.orderedWindows.lazy.compactMap { $0.delegate as? NoteWindow }.first ?? windows.last
    }

    @objc func newWindow(_ sender: Any?) { makeWindow().bringForward() }

    private func makeWindow() -> NoteWindow {
        let new = NoteWindow(app: self, store: store)
        new.setFont(font)
        new.window.level = keepOnTop ? .floating : .normal
        place(new.window)
        windows.append(new)
        return new
    }

    /// Below and to the right of the front window, or where the last window was when the app quit.
    private func place(_ window: NSWindow) {
        if let front = frontWindow, var frame = front.editorFrame, let screen = front.window.screen?.visibleFrame {
            frame = frame.offsetBy(dx: 24, dy: -24)
            // Starts again from the other side when there is no more room.
            if frame.maxX > screen.maxX { frame.origin.x = screen.minX }
            if frame.minY < screen.minY { frame.origin.y = screen.maxY - frame.height }
            return window.setFrame(frame, display: false)
        }
        let saved = NSRectFromString(defaults.string(forKey: "windowFrame") ?? "")
        if saved.width >= 340, NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) {
            window.setFrame(saved, display: false)
        } else {
            window.center()
        }
    }

    func isOnlyWindow(_ window: NoteWindow) -> Bool { windows.allSatisfy { $0 === window } }

    func windowClosed(_ window: NoteWindow) {
        windows.removeAll { $0 === window }
        // Keeps it alive until AppKit has finished closing it.
        DispatchQueue.main.async { withExtendedLifetime(window) {} }
    }

    // MARK: Notes

    func saveAll() { windows.forEach { $0.save() } }

    func refreshSidebars() { windows.forEach { $0.refreshSidebar() } }

    /// Returns false if no window shows the note.
    func focusWindow(showing url: URL) -> Bool {
        guard let window = windows.first(where: { $0.shows(url) }) else { return false }
        window.bringForward()
        return true
    }

    func openInNewWindow(_ url: URL) {
        if focusWindow(showing: url) { return }
        let new = makeWindow()
        if new.open(url) { new.bringForward() } else { new.window.close() }
    }

    func delete(_ url: URL) {
        if let window = windows.first(where: { $0.shows(url) }) { return window.deleteNote(nil) }
        do { try store.trash(url) } catch { NSAlert(error: error).runModal() }
        refreshSidebars()
    }

    // MARK: Settings

    private var keepOnTop: Bool { defaults.bool(forKey: "keepOnTop") }

    @objc func toggleKeepOnTop(_ sender: Any?) {
        defaults.set(!keepOnTop, forKey: "keepOnTop")
        windows.forEach { $0.window.level = keepOnTop ? .floating : .normal }
    }

    static let designs: [(name: String, design: NSFontDescriptor.SystemDesign)] = [
        ("System", .default), ("Serif", .serif), ("Rounded", .rounded), ("Monospaced", .monospaced),
    ]
    private var fontSize: CGFloat {
        let size = defaults.double(forKey: "fontSize")
        return size == 0 ? 14 : size
    }

    private var font: NSFont {
        let base = NSFont.systemFont(ofSize: fontSize)
        let index = min(max(defaults.integer(forKey: "fontDesign"), 0), Self.designs.count - 1)
        let descriptor = base.fontDescriptor.withDesign(Self.designs[index].design)
        return descriptor.flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base
    }
    private func applyFont() { windows.forEach { $0.setFont(font) } }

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

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleKeepOnTop): item.state = keepOnTop ? .on : .off
        case #selector(pickDesign): item.state = item.tag == defaults.integer(forKey: "fontDesign") ? .on : .off
        default: break
        }
        return true
    }

    // MARK: Menu bar

    // No target: items for a note go to the front window, which passes them to its NoteWindow.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let menu = NSMenu(title: title)
            build(menu)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        submenu("QuickNote") {
            $0.add("About QuickNote", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            $0.addItem(.separator())
            $0.add("Hide QuickNote", #selector(NSApplication.hide), "h")
            $0.add("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option])
            $0.addItem(.separator())
            $0.add("Quit QuickNote", #selector(NSApplication.terminate), "q")
        }
        submenu("File") {
            $0.add("New Window", #selector(newWindow), "n", target: self)
            $0.add("New Note", #selector(NoteWindow.newNote), "t")
            $0.add("Copy Note", #selector(NoteWindow.copyNote), "c", [.command, .shift])
            $0.add("Close", #selector(NSWindow.performClose), "w")
            $0.addItem(.separator())
            $0.add("Move to Trash", #selector(NoteWindow.deleteNote), "\u{8}", [.command, .shift])
        }
        submenu("Edit") {
            $0.add("Undo", Selector(("undo:")), "z")
            $0.add("Redo", Selector(("redo:")), "z", [.command, .shift])
            $0.addItem(.separator())
            $0.add("Cut", #selector(NSText.cut), "x")
            $0.add("Copy", #selector(NSText.copy(_:)), "c")
            $0.add("Paste", #selector(NSText.paste), "v")
            $0.add("Select All", #selector(NSText.selectAll), "a")
            $0.addItem(.separator())
            $0.addFind()
        }
        submenu("Format") { $0.addMarkdownItems() }
        submenu("View") {
            $0.add("Show Notes", #selector(NoteWindow.toggleNotes), "\\")
            $0.add("Keep on Top", #selector(toggleKeepOnTop), "t", [.command, .shift], target: self)
            $0.addItem(.separator())
            $0.addSizeItems(target: self)
        }
        submenu("Window") {
            $0.add("Minimize", #selector(NSWindow.performMiniaturize), "m")
            $0.add("Zoom", #selector(NSWindow.performZoom))
            NSApp.windowsMenu = $0 // lists the open windows
        }
        return main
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
