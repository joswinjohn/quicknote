import AppKit
import UniformTypeIdentifiers

/// Plain-text editor that shows Markdown styling live.
final class NoteTextView: NSTextView, NSTextStorageDelegate, NSTextLayoutManagerDelegate {
    let placeholder = NSTextField(labelWithString: "Start writing…")
    var images: ImageLibrary?
    var pasteboard = NSPasteboard.general
    private var fittedWidth: CGFloat = 0
    private(set) var baseFont = NSFont.systemFont(ofSize: 14)
    private var edited: NSRange?   // changed since the last styling pass
    private var revealed: NSRange? // paragraphs currently showing their Markdown marks
    private var focused = false

    func enableMarkdown() {
        textStorage?.delegate = self
        textLayoutManager?.delegate = self
        // Undoing can change the text without a call to didChangeText, which would leave it unstyled and unsaved.
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(didUndoOrRedo), name: name, object: nil)
        }
    }

    @objc private func didUndoOrRedo(_ notification: Notification) {
        if edited != nil, notification.object as? UndoManager === undoManager { didChangeText() }
    }

    // MARK: Styling

    func setBaseFont(_ font: NSFont) {
        baseFont = font
        restyleAll()
    }

    func restyleAll() {
        edited = NSRange(location: 0, length: (string as NSString).length)
        restyle()
    }

    /// Restyles edited paragraphs, plus those the cursor has entered or left.
    private func restyle() {
        guard let storage = textStorage, !hasMarkedText() else { return }
        let text = storage.string as NSString
        func paragraphs(_ range: NSRange) -> NSRange {
            let start = min(range.location, text.length)
            return text.paragraphRange(for: NSRange(location: start, length: min(range.length, text.length - start)))
        }
        let active = focused ? paragraphs(selectedRange()) : nil
        var ranges = [edited].compactMap { $0 }.map(paragraphs)
        if active != revealed { ranges += [revealed, active].compactMap { $0 }.map(paragraphs) }
        edited = nil
        revealed = active

        if !ranges.isEmpty && text.length > 0 {
            var done = IndexSet()
            storage.beginEditing()
            for range in ranges {
                text.enumerateSubstrings(in: range, options: [.byParagraphs, .substringNotRequired]) { _, _, paragraph, _ in
                    guard paragraph.length > 0, done.insert(paragraph.location).inserted else { return }
                    let editing = active.map { paragraph.location >= $0.location
                        && (paragraph.location < NSMaxRange($0) || paragraph.location == $0.location) } ?? false
                    Markdown.style(storage, paragraph: paragraph, base: self.baseFont, editing: editing,
                                   findImage: self.findImage, findMath: self.findMath)
                }
            }
            storage.endEditing()
        }
        // A new line after a heading starts at the normal size.
        typingAttributes = [.font: baseFont, .foregroundColor: NSColor.labelColor]
        placeEquationField()
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        edited = edited.map { NSUnionRange($0, editedRange) } ?? editedRange
        if let old = revealed, editedRange.location < old.location {
            revealed = NSRange(location: max(0, old.location + delta), length: old.length)
        }
    }

    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation,
                           in element: NSTextElement) -> NSTextLayoutFragment {
        MarkdownFragment(textElement: element, range: element.elementRange)
    }

    override func didChangeText() {
        syncEquationField()
        restyle()
        super.didChangeText()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let ranges = edited == nil ? ranges.map { NSValue(range: snapped($0.rangeValue)) } : ranges
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // Not mid-drag, when text would shift under the pointer, nor mid-edit, when didChangeText follows.
        if !stillSelecting && edited == nil { restyle() }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focused = true
        restyle()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focused = false
        restyle()
        return true
    }

    // Input methods show uncommitted text without sending a change notification.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText() { makeRoomBesideImage() }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        placeholder.isHidden = !self.string.isEmpty
    }

    // MARK: Images

    private var imageWidth: CGFloat {
        guard let container = textContainer else { return 0 }
        return container.size.width - 2 * container.lineFragmentPadding - 4
    }

    private func findImage(_ name: String) -> MarkdownImage? { images?.image(named: name, fitting: imageWidth) }

    /// Rescales images and wide equations after the editor's width has changed.
    func fitImages() {
        guard imageWidth != fittedWidth, let storage = textStorage else { return }
        fittedWidth = imageWidth
        var needsRestyle = false
        storage.enumerateAttribute(.markdownImage, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            needsRestyle = true
            edited = edited.map { NSUnionRange($0, range) } ?? range
        }
        storage.enumerateAttribute(.markdownMath, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            // Only equations that are, or now need to be, shrunk to fit.
            guard let box = value as? MathBox, box.scale < 1 || box.width > imageWidth else { return }
            needsRestyle = true
            edited = edited.map { NSUnionRange($0, range) } ?? range
        }
        equationField?.fittingWidth = imageWidth
        if needsRestyle { restyle() } else { placeEquationField() }
    }

    /// The image reference that includes the character at `index`.
    private func imageRange(at index: Int) -> NSRange? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        var range = NSRange()
        let value = storage.attribute(.markdownImage, at: index, longestEffectiveRange: &range,
                                      in: NSRange(location: 0, length: storage.length))
        return value == nil ? nil : range
    }
    private func equationRange(at index: Int) -> NSRange? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        var range = NSRange()
        let value = storage.attribute(.markdownMath, at: index, longestEffectiveRange: &range,
                                      in: NSRange(location: 0, length: storage.length))
        return value == nil ? nil : range
    }
    private func checkboxRange(at index: Int) -> NSRange? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        var range = NSRange()
        let value = storage.attribute(.markdownCheckbox, at: index, longestEffectiveRange: &range,
                                      in: NSRange(location: 0, length: storage.length))
        return value == nil ? nil : range
    }
    /// The image, equation or checkbox that includes the character at `index`.
    private func unitRange(at index: Int) -> NSRange? { imageRange(at: index) ?? equationRange(at: index) ?? checkboxRange(at: index) }
    private func image(startingAt index: Int) -> NSRange? { imageRange(at: index).flatMap { $0.location == index ? $0 : nil } }
    private func image(endingAt index: Int) -> NSRange? { imageRange(at: index - 1).flatMap { NSMaxRange($0) == index ? $0 : nil } }
    private func touchesImage(_ range: NSRange) -> Bool {
        image(startingAt: range.location) != nil || image(endingAt: NSMaxRange(range)) != nil
    }

    /// Images, equations and checkboxes behave as one character: a selection can touch or cover one, but not end inside its source.
    private func snapped(_ range: NSRange) -> NSRange {
        func inside(_ index: Int) -> NSRange? { unitRange(at: index).flatMap { $0.location < index ? $0 : nil } }
        if range.length == 0 {
            guard let image = inside(range.location) else { return range }
            let clicked = NSApp.currentEvent?.type == .leftMouseDown || NSApp.currentEvent?.type == .leftMouseUp
            let backwards = !clicked && selectedRange().location >= NSMaxRange(image)
            return NSRange(location: backwards ? image.location : NSMaxRange(image), length: 0)
        }
        let start = inside(range.location)?.location ?? range.location
        let end = inside(NSMaxRange(range)).map(NSMaxRange) ?? NSMaxRange(range)
        return NSRange(location: start, length: end - start)
    }

    /// Moves the cursor to a line of its own if it is right beside an image, where typing would break the reference.
    private func makeRoomBesideImage() {
        let selection = selectedRange()
        guard selection.length == 0 else { return }
        if image(endingAt: selection.location) != nil {
            super.insertText("\n", replacementRange: selection)
        } else if image(startingAt: selection.location) != nil {
            super.insertText("\n", replacementRange: selection)
            setSelectedRange(selection)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = string as? String ?? (string as? NSAttributedString)?.string ?? ""
        let atCursor = replacementRange.location == NSNotFound || replacementRange == selectedRange()
        guard atCursor, !text.isEmpty, !text.hasPrefix("\n"), !hasMarkedText() else {
            return super.insertText(string, replacementRange: replacementRange)
        }
        makeRoomBesideImage()
        let selection = selectedRange()
        if selection.length == 0, text.first?.isASCII == true, text.first?.isNumber == true, equationRange(at: selection.location - 1) != nil {
            super.insertText(" ", replacementRange: selection) // "$x$5" would no longer be an equation
        }
        super.insertText(string, replacementRange: selectedRange())
    }

    override func deleteBackward(_ sender: Any?) {
        if !deleteImage(selectedRange().location - 1, moveTo: selectedRange().location - 1) { super.deleteBackward(sender) }
    }
    override func deleteWordBackward(_ sender: Any?) {
        if !deleteImage(selectedRange().location - 1, moveTo: selectedRange().location - 1) { super.deleteWordBackward(sender) }
    }
    override func deleteForward(_ sender: Any?) {
        if !deleteImage(selectedRange().location, moveTo: selectedRange().location + 1) { super.deleteForward(sender) }
    }
    override func deleteWordForward(_ sender: Any?) {
        if !deleteImage(selectedRange().location, moveTo: selectedRange().location + 1) { super.deleteWordForward(sender) }
    }

    /// Deletes a whole image, equation or checkbox, or steps over a character whose removal would break one. False if neither applies.
    private func deleteImage(_ index: Int, moveTo target: Int) -> Bool {
        guard selectedRange().length == 0, !hasMarkedText() else { return false }
        if let unit = unitRange(at: index) {
            breakUndoCoalescing()
            insertText("", replacementRange: unit)
            return true
        }
        let text = string as NSString
        guard index >= 0, index < text.length else { return false }
        // Without the space between them, a digit would stop the text before it from being an equation.
        if equationRange(at: index - 1) != nil, index + 1 < text.length, (48...57).contains(text.character(at: index + 1)) {
            setSelectedRange(NSRange(location: target, length: 0))
            return true
        }
        guard text.character(at: index) == 10 else { return false }
        func isEmptyLine(_ location: Int) -> Bool {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            return text.substring(with: line).allSatisfy(\.isNewline)
        }
        let joins = (image(endingAt: index) != nil && !isEmptyLine(index + 1))
            || (image(startingAt: index + 1) != nil && !isEmptyLine(index))
        if joins { setSelectedRange(NSRange(location: target, length: 0)) }
        return joins
    }

    override func paste(_ sender: Any?) {
        let found = images == nil ? [] : ImageLibrary.images(on: pasteboard)
        do {
            let names = try found.compactMap { try images?.add($0) }
            if !names.isEmpty { return insertImages(names) }
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        makeRoomBesideImage()
        super.paste(sender)
    }

    /// Places images on their own lines at the cursor, which ends up on the line below them.
    private func insertImages(_ names: [String]) {
        let text = string as NSString
        let selection = selectedRange()
        let line = text.lineRange(for: selection)
        let before = text.substring(with: NSRange(location: line.location, length: selection.location - line.location))
        let after = text.substring(with: NSRange(location: NSMaxRange(selection), length: NSMaxRange(line) - NSMaxRange(selection)))
        let block = (before.isEmpty ? "" : "\n") + names.map(Markdown.reference).joined(separator: "\n")
        replace(selection, with: block + (after.hasPrefix("\n") ? "" : "\n"),
                select: NSRange(location: selection.location + block.utf16.count + 1, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    // Paste is normally disabled in a plain-text view when there is only an image to paste.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if equationField != nil, let action = item.action, Self.formatActions.contains(action) { return false }
        if item.action == #selector(paste), ImageLibrary.mayHaveImage(pasteboard) { return true }
        return super.validateUserInterfaceItem(item)
    }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if equationField != nil, let action = item.action, Self.formatActions.contains(action) { return false }
        if item.action == #selector(paste), ImageLibrary.mayHaveImage(pasteboard) { return true }
        return super.validateMenuItem(item)
    }

    /// The image drawn at a point in this view.
    private func image(at point: NSPoint) -> MarkdownImage? {
        let location = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: location) as? MarkdownFragment,
              let (image, frame) = fragment.image else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        return frame.offsetBy(dx: origin.x, dy: origin.y).contains(location) ? image : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let image = image(at: convert(event.locationInWindow, from: nil)) else { return super.menu(for: event) }
        let menu = NSMenu()
        for (title, action) in [("Copy Image", #selector(copyImage)), ("Download Image…", #selector(downloadImage))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = image
        }
        return menu
    }

    @objc private func copyImage(_ sender: NSMenuItem) {
        guard let image = sender.representedObject as? MarkdownImage else { return }
        do { try image.library.copy(image.url, to: pasteboard) } catch { NSAlert(error: error).runModal() }
    }

    @objc private func downloadImage(_ sender: NSMenuItem) {
        guard let image = sender.representedObject as? MarkdownImage, let window else { return }
        let panel = NSSavePanel()
        panel.directoryURL = .downloadsDirectory
        panel.nameFieldStringValue = "Image." + image.url.pathExtension
        panel.prompt = "Download"
        if let type = UTType(filenameExtension: image.url.pathExtension) { panel.allowedContentTypes = [type] }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let target = panel.url else { return }
            do { try Data(contentsOf: image.url).write(to: target, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
    }

    // MARK: Equations

    private var equationField: MathField?
    private var equationStart = 0
    private var isWritingEquation = false
    private static let formatActions: Set<Selector> = [
        #selector(markdownBold), #selector(markdownItalic), #selector(markdownStrikethrough), #selector(markdownHeading),
        #selector(markdownBullets), #selector(markdownNumbers), #selector(markdownChecklist), #selector(toggleChecked), #selector(markdownRule), #selector(insertEquation)]

    private func findMath(_ latex: String, _ location: Int, _ size: CGFloat) -> MathBox? {
        if let equationField, location == equationStart { return equationField.box }
        guard let row = MathLatex.parse(latex) else { return nil }
        return MathBox(layout: MathLayout(row, size: size), fitting: imageWidth)
    }

    /// The equation source starting at a location, whether or not it has been styled yet.
    private func equationSource(at location: Int) -> (range: NSRange, latex: NSRange)? {
        let text = string as NSString
        guard location < text.length else { return nil }
        let line = text.paragraphRange(for: NSRange(location: location, length: 0))
        guard let match = Markdown.equations(in: text.substring(with: line)).first(where: { $0.range.location + line.location == location })
        else { return nil }
        return (NSRange(location: location, length: match.range.length),
                NSRange(location: match.latex.location + line.location, length: match.latex.length))
    }

    /// Inserts an equation at the cursor, made from the selected LaTeX if there is any, and starts editing it.
    @objc func insertEquation(_ sender: Any?) {
        makeRoomBesideImage()
        let text = string as NSString
        let selection = selectedRange()
        if let existing = equationRange(at: selection.location), existing == selection { return editEquation(at: existing.location) }
        let selected = text.substring(with: selection).trimmingCharacters(in: .whitespaces)
        var latex = MathLatex.empty
        if !selected.isEmpty {
            guard !selected.contains("\n"), !selected.contains("$"), let row = MathLatex.parse(selected), !row.isEmpty else { return NSSound.beep() }
            latex = MathLatex.string(row)
        }
        let end = NSMaxRange(selection)
        let next = end < text.length ? Unicode.Scalar(text.character(at: end)) : nil
        let source = "$" + latex + "$" + (next.map(CharacterSet.alphanumerics.contains) == true ? " " : "")
        replace(selection, with: source, select: NSRange(location: selection.location + latex.utf16.count + 2, length: 0))
        editEquation(at: selection.location)
    }

    private func editEquation(at location: Int, atStart: Bool = false, point: NSPoint? = nil) {
        finishEquation()
        guard equationRange(at: location)?.location == location, let source = equationSource(at: location),
              let row = MathLatex.parse((string as NSString).substring(with: source.latex)) else { return NSSound.beep() }
        // The size the surrounding text has, which is larger in headings.
        let line = (string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
        var size = baseFont.pointSize
        if let match = Markdown.heading.firstMatch(in: (string as NSString).substring(with: line),
                                                    range: NSRange(location: 0, length: line.length)) { size = Markdown.headingSize(match.range(at: 1).length, baseFont.pointSize) }

        let field = MathField(row, size: size, fittingWidth: imageWidth, atStart: atStart)
        field.pasteboard = pasteboard
        field.onChange = { [weak self] in self?.writeEquation() }
        field.onBlur = { [weak self] in self?.finishEquation() }
        field.onExit = { [weak self] side in self?.leaveEquation(side) }
        field.onDeleteAll = { [weak self] in self?.leaveEquation(.right) } // an empty equation is removed on leaving
        equationField = field
        equationStart = location
        addSubview(field)
        styleEquationLine()
        if let point { field.placeCursor(at: field.convert(point, from: self)) }
        window?.makeFirstResponder(field)
    }

    private func styleEquationLine() {
        edited = NSRange(location: min(equationStart, (string as NSString).length), length: 0)
        restyle()
    }

    /// Puts the field's equation into the text, where it is saved and can be undone.
    private func writeEquation() {
        guard let field = equationField, let source = equationSource(at: equationStart) else { return }
        let latex = field.editor.latex.isEmpty ? MathLatex.empty : field.editor.latex
        if (string as NSString).substring(with: source.latex) != latex {
            isWritingEquation = true
            breakUndoCoalescing()
            insertText(latex, replacementRange: source.latex)
            breakUndoCoalescing()
            isWritingEquation = false
        }
        styleEquationLine() // also needed when only a half-typed \command has changed
        scrollToVisible(field.frame)
    }

    /// Follows an undo or redo that happened while the field was open.
    private func syncEquationField() {
        guard let field = equationField, !isWritingEquation else { return }
        guard let source = equationSource(at: equationStart) else {
            equationField = nil
            if window?.firstResponder === field { window?.makeFirstResponder(self) }
            field.removeFromSuperview()
            return
        }
        let latex = (string as NSString).substring(with: source.latex)
        if latex != field.editor.latex, let row = MathLatex.parse(latex) { field.load(row) }
    }

    private func placeEquationField() {
        guard let field = equationField, let manager = textLayoutManager, let content = manager.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: equationStart) else { return }
        manager.ensureLayout(for: NSTextRange(location: location))
        guard let fragment = manager.textLayoutFragment(for: location) as? MarkdownFragment,
              let equation = fragment.equations.first(where: { $0.box === field.box }) else { return }
        let origin = fragment.layoutFragmentFrame.origin
        field.place(at: CGPoint(x: textContainerOrigin.x + origin.x + equation.baseline.x, y: textContainerOrigin.y + origin.y + equation.baseline.y))
    }

    private func leaveEquation(_ side: MathEditor.Exit) {
        guard equationField != nil else { return }
        let start = equationStart
        window?.makeFirstResponder(self)
        finishEquation() // in case the field didn't have focus
        let end = equationRange(at: start).map(NSMaxRange) ?? start
        setSelectedRange(NSRange(location: side == .left ? start : end, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    /// Ends editing. The equation is already in the text; an empty one is removed.
    func finishEquation() {
        guard let field = equationField else { return }
        field.finish()
        equationField = nil
        let start = equationStart
        if window?.firstResponder === field { window?.makeFirstResponder(self) }
        field.removeFromSuperview()
        if field.editor.root.isEmpty, let source = equationSource(at: start) {
            breakUndoCoalescing()
            insertText("", replacementRange: source.range)
            breakUndoCoalescing()
        }
        edited = NSRange(location: min(start, (string as NSString).length), length: 0)
        restyle()
    }

    override func moveRight(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, let equation = equationRange(at: selection.location), equation.location == selection.location {
            return editEquation(at: equation.location, atStart: true)
        }
        super.moveRight(sender)
    }

    override func moveLeft(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, let equation = equationRange(at: selection.location - 1), NSMaxRange(equation) == selection.location {
            return editEquation(at: equation.location)
        }
        super.moveLeft(sender)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty, let location = equation(at: point) {
            return editEquation(at: location, point: point)
        }
        if event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty, !hasMarkedText(),
           let state = checkboxState(at: point) {
            return toggleCheckbox(state)
        }
        super.mouseDown(with: event)
    }

    /// The start of the equation drawn at a point in this view.
    private func equation(at point: NSPoint) -> Int? {
        let location = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let fragment = manager.textLayoutFragment(for: location) as? MarkdownFragment else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        guard let hit = fragment.equations.first(where: {
            $0.box.frame.offsetBy(dx: origin.x + $0.baseline.x, dy: origin.y + $0.baseline.y).contains(location)
        }) else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location) + hit.range.location
    }

    // MARK: Checklists

    /// The location of the state character ("x" or a space) of the checkbox drawn at a point in this view.
    private func checkboxState(at point: NSPoint) -> Int? {
        let location = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let fragment = manager.textLayoutFragment(for: location) as? MarkdownFragment,
              let checkbox = fragment.checkbox else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        guard checkbox.frame.insetBy(dx: -3, dy: -3).offsetBy(dx: origin.x, dy: origin.y).contains(location) else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location) + checkbox.state
    }

    /// Checks or unchecks one item without moving the cursor or scrolling to it.
    private func toggleCheckbox(_ location: Int) {
        let range = NSRange(location: location, length: 1)
        let new = (string as NSString).substring(with: range) == " " ? "x" : " "
        let selection = selectedRanges
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: new) else { return }
        textStorage?.replaceCharacters(in: range, with: new)
        selectedRanges = selection
        didChangeText()
        breakUndoCoalescing()
    }

    /// Checks the selected items, or unchecks them if all are checked.
    @objc func toggleChecked(_ sender: Any?) {
        func state(_ line: String) -> NSRange? {
            listMatch(in: line).map { $0.range(at: 4) }.flatMap { $0.location == NSNotFound ? nil : $0 }
        }
        let states = (string as NSString).substring(with: lineRange).components(separatedBy: "\n").compactMap { line in
            state(line).map { (line as NSString).substring(with: $0) }
        }
        guard !states.isEmpty else { return NSSound.beep() }
        let new = states.contains(" ") ? "x" : " "
        editLines { line in state(line).map { (line as NSString).replacingCharacters(in: $0, with: new) } ?? line }
    }

    // MARK: Lists

    private var lineRange: NSRange { (string as NSString).lineRange(for: selectedRange()) }

    private func listMatch(in line: String) -> NSTextCheckingResult? {
        let whole = NSRange(location: 0, length: line.utf16.count)
        guard Markdown.rule.firstMatch(in: line.trimmingCharacters(in: .newlines), range:
            NSRange(location: 0, length: line.trimmingCharacters(in: .newlines).utf16.count)) == nil else { return nil }
        return Markdown.list.firstMatch(in: line, range: whole)
    }

    override func insertNewline(_ sender: Any?) {
        let range = lineRange
        let line = (string as NSString).substring(with: range)
        guard !hasMarkedText(), let match = listMatch(in: line),
              selectedRange().location >= range.location + match.range.length else { return super.insertNewline(sender) }
        let content = (line as NSString).substring(from: match.range.length)
        if content.allSatisfy(\.isWhitespace) {
            // Return on an empty item ends the list.
            insertText("", replacementRange: NSRange(location: range.location, length: match.range.length))
            return
        }
        var prefix = (line as NSString).substring(with: match.range)
        if match.range(at: 4).location != NSNotFound {
            prefix = (prefix as NSString).replacingCharacters(in: match.range(at: 4), with: " ") // new items start unchecked
        }
        if match.range(at: 3).location != NSNotFound {
            let digits = match.range(at: 3)
            let number = Int((line as NSString).substring(with: digits)) ?? 0
            prefix = (prefix as NSString).replacingCharacters(in: digits, with: String(number + 1))
        }
        insertText("\n" + prefix, replacementRange: selectedRange())
    }

    override func insertTab(_ sender: Any?) {
        guard listMatch(in: (string as NSString).substring(with: lineRange)) != nil else { return super.insertTab(sender) }
        editLines { "\t" + $0 }
    }

    override func insertBacktab(_ sender: Any?) {
        editLines { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(min(4, line.prefix { $0 == " " }.count)))
        }
    }

    // MARK: Formatting commands

    private func replace(_ range: NSRange, with new: String, select selection: NSRange) {
        guard (string as NSString).substring(with: range) != new else { return }
        breakUndoCoalescing()
        insertText(new, replacementRange: range)
        setSelectedRange(selection)
        breakUndoCoalescing()
    }

    /// Rewrites every selected line, keeping the cursor at the same place in its text.
    private func editLines(_ transform: (String) -> String) {
        let selection = selectedRange()
        var range = lineRange
        let text = string as NSString
        while range.length > 0, let scalar = Unicode.Scalar(text.character(at: NSMaxRange(range) - 1)),
              CharacterSet.newlines.contains(scalar) { range.length -= 1 }
        let old = text.substring(with: range)
        let new = old.components(separatedBy: "\n").map { Markdown.isImage($0) ? $0 : transform($0) }.joined(separator: "\n")
        let length = new.utf16.count
        let fromEnd = max(0, NSMaxRange(range) - selection.location)
        replace(range, with: new, select: selection.length > 0
            ? NSRange(location: range.location, length: length)
            : NSRange(location: range.location + max(0, length - fromEnd), length: 0))
    }

    /// Adds or removes `mark` around the selection.
    private func toggle(_ mark: String) {
        let text = string as NSString
        let selection = selectedRange()
        let selected = text.substring(with: selection)
        let size = mark.utf16.count
        if !selected.contains("\n"), touchesImage(selection) { return }

        if selected.contains("\n") {
            // Inline Markdown can't span lines, so each one is marked separately, after any list or heading prefix.
            func split(_ line: String) -> (prefix: String, body: String) {
                let whole = NSRange(location: 0, length: line.utf16.count)
                let match = Markdown.list.firstMatch(in: line, range: whole) ?? Markdown.heading.firstMatch(in: line, range: whole)
                let length = match?.range.length ?? 0
                return ((line as NSString).substring(to: length), (line as NSString).substring(from: length))
            }
            let lines = selected.components(separatedBy: "\n").map(split)
            func isMarked(_ body: String) -> Bool {
                body.utf16.count > 2 * size && Self.isWrapped(mark, before: body, after: body, inside: true)
            }
            func skips(_ body: String) -> Bool { body.allSatisfy(\.isWhitespace) || Markdown.isImage(body) }
            let filled = lines.filter { !skips($0.body) }
            let remove = !filled.isEmpty && filled.allSatisfy { isMarked($0.body) }
            let new = lines.map { line -> String in
                if skips(line.body) || (!remove && isMarked(line.body)) { return line.prefix + line.body }
                return line.prefix + (remove ? String(line.body.dropFirst(mark.count).dropLast(mark.count)) : mark + line.body + mark)
            }.joined(separator: "\n")
            replace(selection, with: new, select: NSRange(location: selection.location, length: new.utf16.count))
            return
        }

        let before = text.substring(to: selection.location), after = text.substring(from: NSMaxRange(selection))
        if Self.isWrapped(mark, before: before, after: after, inside: false) {
            replace(NSRange(location: selection.location - size, length: selection.length + 2 * size), with: selected,
                    select: NSRange(location: selection.location - size, length: selection.length))
        } else if selected.utf16.count > 2 * size, Self.isWrapped(mark, before: selected, after: selected, inside: true) {
            let bare = String(selected.dropFirst(mark.count).dropLast(mark.count))
            replace(selection, with: bare, select: NSRange(location: selection.location, length: bare.utf16.count))
        } else {
            // Marks must touch the text, so spaces at the ends of the selection stay outside them.
            let leading = String(selected.prefix { $0 == " " })
            let rest = selected.dropFirst(leading.count)
            let trailing = String(rest.reversed().prefix { $0 == " " })
            let core = String(rest.dropLast(trailing.count))
            replace(selection, with: leading + mark + core + mark + trailing,
                    select: NSRange(location: selection.location + leading.utf16.count + size, length: core.utf16.count))
        }
    }

    /// Whether the text around (or, with `inside`, at the ends of) a selection has the mark. Telling "*" from "**" needs run lengths.
    private static func isWrapped(_ mark: String, before: String, after: String, inside: Bool) -> Bool {
        let character = mark.first!
        let left = inside ? before.prefix { $0 == character }.count : before.reversed().prefix { $0 == character }.count
        let right = inside ? after.reversed().prefix { $0 == character }.count : after.prefix { $0 == character }.count
        let run = min(left, right)
        return mark == "*" ? run == 1 || run >= 3 : run >= mark.count
    }

    private static func body(of line: String) -> String {
        [Markdown.heading, Markdown.list].reduce(line) {
            $1.stringByReplacingMatches(in: $0, range: NSRange(location: 0, length: $0.utf16.count), withTemplate: "")
        }
    }

    @objc func markdownBold(_ sender: Any?) { toggle("**") }
    @objc func markdownItalic(_ sender: Any?) { toggle("*") }
    @objc func markdownStrikethrough(_ sender: Any?) { toggle("~~") }

    /// The item's tag is the heading level; 0 is body text.
    @objc func markdownHeading(_ sender: NSMenuItem) {
        let prefix = sender.tag == 0 ? "" : String(repeating: "#", count: sender.tag) + " "
        editLines { prefix + Self.body(of: $0) }
    }

    @objc func markdownBullets(_ sender: Any?) { toggleList { _ in "- " } }
    @objc func markdownNumbers(_ sender: Any?) { toggleList { "\($0). " } }

    @objc func markdownChecklist(_ sender: Any?) { toggleList { _ in "- [ ] " } }

    private enum ListKind { case bullets, numbers, checklist }
    private func listKind(of line: String) -> ListKind? {
        guard let match = listMatch(in: line) else { return nil }
        if match.range(at: 4).location != NSNotFound { return .checklist }
        return match.range(at: 3).location != NSNotFound ? .numbers : .bullets
    }

    private func toggleList(_ marker: @escaping (Int) -> String) {
        let kind = listKind(of: marker(1))
        let lines = (string as NSString).substring(with: lineRange).components(separatedBy: "\n").filter { !$0.isEmpty }
        let remove = !lines.isEmpty && lines.allSatisfy { listKind(of: $0) == kind }
        var index = 0
        editLines { line in
            if line.isEmpty && lines.count > 0 { return line }
            if !remove, kind == .checklist, self.listKind(of: line) == kind { return line } // keeps checked items checked
            index += 1
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            return indent + (remove ? "" : marker(index)) + Self.body(of: line).drop { $0 == " " || $0 == "\t" }
        }
    }

    @objc func markdownRule(_ sender: Any?) {
        let text = string as NSString
        var range = text.lineRange(for: NSRange(location: NSMaxRange(selectedRange()), length: 0))
        let line = text.substring(with: range)
        let blank = line.allSatisfy(\.isWhitespace)
        while range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let new = blank ? "---\n" : "\n---\n"
        let end = NSRange(location: NSMaxRange(range), length: 0)
        replace(end, with: new, select: NSRange(location: end.location + new.utf16.count, length: 0))
    }
}
