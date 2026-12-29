import AppKit

/// Menu items that appear in both the menu bar and a window's own menus.
extension NSMenu {
    @discardableResult
    func add(_ title: String, _ action: Selector, _ key: String = "",
             _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        addItem(item)
        return item
    }

    // No target: these go to the editor and are disabled while something else has focus.
    func addMarkdownItems() {
        add("Bold", #selector(NoteTextView.markdownBold), "b")
        add("Italic", #selector(NoteTextView.markdownItalic), "i")
        add("Strikethrough", #selector(NoteTextView.markdownStrikethrough), "x", [.command, .shift])
        addItem(.separator())
        for (level, name) in ["Body", "Large Heading", "Medium Heading", "Small Heading"].enumerated() {
            add(name, #selector(NoteTextView.markdownHeading), "\(level)", [.command, .option]).tag = level
        }
        addItem(.separator())
        add("Bulleted List", #selector(NoteTextView.markdownBullets), "8", [.command, .option])
        add("Numbered List", #selector(NoteTextView.markdownNumbers), "7", [.command, .option])
        add("Checklist", #selector(NoteTextView.markdownChecklist), "9", [.command, .option])
        add("Check or Uncheck", #selector(NoteTextView.toggleChecked), "u", [.command, .shift])
        add("Equation", #selector(NoteTextView.insertEquation), "e", [.command, .shift])
        add("Horizontal Line", #selector(NoteTextView.markdownRule))
    }

    func addDesignItems(target: AppDelegate) {
        for (index, entry) in AppDelegate.designs.enumerated() {
            add(entry.name, #selector(AppDelegate.pickDesign), target: target).tag = index
        }
    }

    func addSizeItems(target: AppDelegate) {
        add("Bigger", #selector(AppDelegate.biggerText), "+", target: target)
        add("Smaller", #selector(AppDelegate.smallerText), "-", target: target)
        add("Actual Size", #selector(AppDelegate.actualSize), "0", target: target)
    }

    /// Without a target, this goes to the front window.
    func addFind(target: NoteWindow? = nil) {
        add("Find…", #selector(NoteWindow.find), "f", target: target).tag = Int(NSFindPanelAction.showFindPanel.rawValue)
    }
}
