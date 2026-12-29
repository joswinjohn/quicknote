import AppKit

/// Edits one equation in place, on top of the space reserved for it in the text.
final class MathField: NSView, NSTextInputClient {
    private(set) var editor: MathEditor
    private(set) var box: MathBox
    private let size: CGFloat
    var fittingWidth: CGFloat { didSet { if fittingWidth != oldValue { rebuild() } } }

    var onChange: (() -> Void)?
    /// The cursor left through one end, or editing was finished.
    var onExit: ((MathEditor.Exit) -> Void)?
    var onBlur: (() -> Void)?
    /// Backspace in an empty equation.
    var onDeleteAll: (() -> Void)?

    private var blink: Timer?
    private var showsCursor = true
    private var marked = ""

    static let padding: CGFloat = 3
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(_ root: MathRow, size: CGFloat, fittingWidth: CGFloat, atStart: Bool = false) {
        self.size = size
        self.fittingWidth = fittingWidth
        editor = MathEditor(root, atStart: atStart)
        box = MathBox(layout: MathLayout(root, size: size, editing: true), fitting: fittingWidth, isBeingEdited: true)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.textField)
        setAccessibilityLabel("Equation")
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Places the field so that its equation starts at a baseline point of the superview.
    func place(at baseline: CGPoint) {
        frame = box.frame.offsetBy(dx: baseline.x, dy: baseline.y).insetBy(dx: -Self.padding, dy: -Self.padding)
        needsDisplay = true
    }

    /// Replaces the contents after an undo.
    func load(_ root: MathRow) {
        editor = MathEditor(root)
        rebuild()
    }

    private func rebuild() {
        box = MathBox(layout: MathLayout(editor.root, size: size, editing: true), fitting: fittingWidth, isBeingEdited: true)
        setAccessibilityValue(MathLatex.plain(editor.root))
        needsDisplay = true
    }

    private func changed() {
        rebuild()
        restartBlinking()
        onChange?()
    }

    private func moved(_ exit: MathEditor.Exit?) {
        // Moving can also resolve a \command, which changes the equation.
        changed()
        if let exit { onExit?(exit) }
    }

    /// Resolves a half-typed \command before editing ends.
    func finish() { if editor.finishCommand() { changed() } }

    // MARK: Focus and drawing

    override func becomeFirstResponder() -> Bool {
        restartBlinking()
        return true
    }

    override func resignFirstResponder() -> Bool {
        blink?.invalidate()
        blink = nil
        onBlur?()
        return true
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        if window == nil { blink?.invalidate() }
    }

    private func restartBlinking() {
        showsCursor = true
        needsDisplay = true
        blink?.invalidate()
        blink = .scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in
            guard let self else { return }
            showsCursor = !showsCursor || window?.isKeyWindow != true
            needsDisplay = true
        }
    }

    private var origin: CGPoint {
        CGPoint(x: Self.padding + MathBox.margin * box.scale, y: Self.padding + box.ascent)
    }

    private var cursorRect: CGRect {
        guard let row = box.layout.frame(of: editor.row) else { return .zero }
        let x = row.origin.x + row.stops[min(editor.index, row.stops.count - 1)]
        let rect = CGRect(x: x, y: row.origin.y - row.ascent, width: 0, height: row.ascent + row.descent)
        return rect.applying(CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: box.scale, y: box.scale))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let selection = editor.selection, let row = box.layout.frame(of: editor.row) {
            let left = row.stops[selection.lowerBound], right = row.stops[selection.upperBound]
            let rect = CGRect(x: row.origin.x + left, y: row.origin.y - row.ascent, width: right - left, height: row.ascent + row.descent)
            NSColor.selectedTextBackgroundColor.setFill()
            rect.applying(CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: box.scale, y: box.scale)).fill()
        }
        box.layout.draw(in: context, at: origin, scale: box.scale)
        if showsCursor && editor.selection == nil {
            NSColor(srgbRed: 0.94, green: 0.41, blue: 0.41, alpha: 1).setFill()
            var rect = cursorRect
            rect.origin.x = min(max(rect.minX - 0.75, 0), bounds.width - 1.5)
            rect.size.width = 1.5
            rect.fill()
        }
    }

    // MARK: Mouse

    private func layoutPoint(_ point: NSPoint) -> CGPoint {
        CGPoint(x: (point.x - origin.x) / box.scale, y: (point.y - origin.y) / box.scale)
    }

    /// Puts the cursor at a point in this view.
    func placeCursor(at point: NSPoint) {
        finish()
        if let (row, index) = box.layout.position(at: layoutPoint(point)) { editor.place(row, index) }
        restartBlinking()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount > 1 { editor.selectAll() } else { placeCursor(at: convert(event.locationInWindow, from: nil)) }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let row = box.layout.frame(of: editor.row) else { return }
        let x = layoutPoint(convert(event.locationInWindow, from: nil)).x
        editor.place(editor.row, box.layout.index(in: row, x: x), selecting: true)
        needsDisplay = true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        NSCursor.setHiddenUntilMouseMoves(true)
        interpretKeyEvents([event])
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        for character in text {
            // On layouts where "^" is a dead key, "^" then "a" arrives as "â".
            let scalars = Array(String(character).decomposedStringWithCanonicalMapping.unicodeScalars)
            if scalars.count == 2, scalars[1].value == 0x302 {
                editor.type("^")
                editor.type(Character(scalars[0]))
            } else {
                editor.type(character == "ˆ" ? "^" : character)
            }
        }
        changed()
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(moveLeft(_:)), #selector(moveBackward(_:)), #selector(moveWordLeft(_:)): moved(editor.moveLeft())
        case #selector(moveRight(_:)), #selector(moveForward(_:)), #selector(moveWordRight(_:)): moved(editor.moveRight())
        case #selector(moveLeftAndModifySelection(_:)), #selector(moveWordLeftAndModifySelection(_:)): moved(editor.moveLeft(selecting: true))
        case #selector(moveRightAndModifySelection(_:)), #selector(moveWordRightAndModifySelection(_:)): moved(editor.moveRight(selecting: true))
        case #selector(moveUp(_:)), #selector(moveDown(_:)):
            let from = box.layout.frame(of: editor.row).map { $0.origin.x + $0.stops[min(editor.index, $0.stops.count - 1)] }
            if editor.moveVertically(up: selector == #selector(moveUp(_:))), let from, let target = box.layout.frame(of: editor.row) {
                editor.place(target.row, box.layout.index(in: target, x: from))
            }
            moved(nil)
        case #selector(moveToBeginningOfLine(_:)), #selector(moveToLeftEndOfLine(_:)), #selector(moveToBeginningOfDocument(_:)):
            finish()
            editor.place(editor.root, 0)
            moved(nil)
        case #selector(moveToEndOfLine(_:)), #selector(moveToRightEndOfLine(_:)), #selector(moveToEndOfDocument(_:)):
            finish()
            editor.place(editor.root, editor.root.atoms.count)
            moved(nil)
        case #selector(insertTab(_:)): moved(editor.moveToNextPart(backwards: false))
        case #selector(insertBacktab(_:)): moved(editor.moveToNextPart(backwards: true))
        case #selector(insertNewline(_:)):
            if editor.finishCommand() { changed() } else { onExit?(.right) }
        case #selector(cancelOperation(_:)): onExit?(.right)
        case #selector(deleteBackward(_:)), #selector(deleteWordBackward(_:)):
            if editor.deleteBackward() { changed() } else { onDeleteAll?() }
        case #selector(deleteForward(_:)), #selector(deleteWordForward(_:)):
            editor.deleteForward()
            changed()
        case #selector(deleteToBeginningOfLine(_:)):
            editor.deleteToStart()
            changed()
        default: break
        }
    }

    // Input methods and dead keys. Uncommitted text isn't shown, only committed text is inserted.
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }
    func unmarkText() { marked = "" }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(cursorRect, to: nil)) ?? .zero
    }

    // MARK: Clipboard

    var pasteboard = NSPasteboard.general

    @objc func copy(_ sender: Any?) {
        guard let latex = editor.selectedLatex else { return NSSound.beep() }
        pasteboard.clearContents()
        pasteboard.setString(latex, forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        guard editor.selection != nil else { return NSSound.beep() }
        copy(sender)
        editor.deleteSelection()
        changed()
    }

    @objc func paste(_ sender: Any?) {
        let text = (pasteboard.string(forType: .string) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "$").union(.whitespacesAndNewlines))
        if !text.isEmpty, editor.insert(latex: text) { changed() } else { NSSound.beep() }
    }

    override func selectAll(_ sender: Any?) {
        editor.selectAll()
        changed()
    }
}
