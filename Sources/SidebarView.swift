import AppKit

/// List of saved notes. Created the first time the sidebar is opened.
final class SidebarView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onOpen: ((URL) -> Void)?
    var onOpenInNewWindow: ((URL) -> Void)?
    var onDelete: ((URL) -> Void)?
    var onFocusEditor: (() -> Void)?

    private let store: NoteStore
    private let search = NSSearchField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var notes: [NoteSummary] = []
    private var current: URL?
    private var isReloading = false

    override var isFlipped: Bool { true }

    init(store: NoteStore) {
        self.store = store
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 18
        layer?.cornerCurve = .continuous
        clipsToBounds = true

        search.placeholderString = "Search"
        search.delegate = self
        addSubview(search)

        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 46
        table.intercellSpacing = .zero
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        let menu = NSMenu()
        menu.addItem(withTitle: "Open in New Window", action: #selector(openClickedInNewWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Move to Trash", action: #selector(deleteClicked), keyEquivalent: "").target = self
        table.menu = menu

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)

        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        addSubview(emptyLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Contents keep their full width and are clipped while the panel slides.
    var contentWidth: CGFloat = 200
    override func layout() {
        super.layout()
        let top: CGFloat = 46
        search.frame = NSRect(x: 10, y: top, width: contentWidth - 20, height: 28)
        scroll.frame = NSRect(x: 6, y: top + 36, width: contentWidth - 12, height: max(0, bounds.height - top - 44))
        emptyLabel.frame = NSRect(x: 10, y: top + 60, width: contentWidth - 20, height: 18)
    }

    func reload(current: URL?) {
        self.current = current
        notes = store.list(matching: search.stringValue)
        isReloading = true
        table.reloadData()
        if let row = notes.firstIndex(where: { $0.url.lastPathComponent == current?.lastPathComponent }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        isReloading = false
        emptyLabel.isHidden = !notes.isEmpty
        emptyLabel.stringValue = search.stringValue.isEmpty ? "No notes yet" : "No results"
    }

    func controlTextDidChange(_ notification: Notification) { reload(current: current) }

    @objc private func clicked() {
        if table.clickedRow >= 0 { onFocusEditor?() }
    }

    @objc private func openClickedInNewWindow() {
        if notes.indices.contains(table.clickedRow) { onOpenInNewWindow?(notes[table.clickedRow].url) }
    }

    @objc private func deleteClicked() {
        if notes.indices.contains(table.clickedRow) { onDelete?(notes[table.clickedRow].url) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { notes.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, notes.indices.contains(table.selectedRow) else { return }
        onOpen?(notes[table.selectedRow].url)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SubtleRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NoteCell ?? NoteCell()
        cell.identifier = id
        cell.show(notes[row])
        return cell
    }
}

private final class SubtleRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.11).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 10, yRadius: 10).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

private final class NoteCell: NSView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 8, y: 6, width: bounds.width - 16, height: 17)
        detail.frame = NSRect(x: 8, y: 24, width: bounds.width - 16, height: 15)
    }

    func show(_ note: NoteSummary) {
        title.stringValue = note.title
        let date = Calendar.current.isDateInToday(note.modified)
            ? note.modified.formatted(date: .omitted, time: .shortened)
            : note.modified.formatted(.dateTime.month(.abbreviated).day())
        detail.stringValue = note.snippet.isEmpty ? date : "\(date)  \(note.snippet)"
    }
}
