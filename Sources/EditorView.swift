import AppKit

/// Window content: glass background, title, editor, character count, format button and optional sidebar.
final class RootView: NSView {
    static let sidebarWidth: CGFloat = 208

    let textView = NoteTextView(usingTextLayoutManager: true)
    let title = NSTextField(labelWithString: "Untitled")
    let count = NSTextField(labelWithString: "0 characters")
    let formatButton = NSButton()
    private let scroll = NSScrollView()
    private let glass = NSVisualEffectView()
    private let tint = NSView()

    var sidebar: NSView? {
        didSet { if let sidebar { addSubview(sidebar) } }
    }
    var sidebarOpen = false { didSet { needsLayout = true } }
    /// Set while the window animates: the editor keeps this width and the sidebar gets the rest.
    var pinnedEditorWidth: CGFloat? { didSet { needsLayout = true } }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        addSubview(glass)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(srgbRed: 0.075, green: 0.08, blue: 0.09, alpha: 0.78).cgColor
        addSubview(tint)

        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = .secondaryLabelColor
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        addSubview(title)

        textView.isRichText = false
        textView.enableMarkdown()
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.insertionPointColor = NSColor(srgbRed: 0.94, green: 0.41, blue: 0.41, alpha: 1)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 19, height: 10)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Note")
        textView.placeholder.textColor = .tertiaryLabelColor
        textView.addSubview(textView.placeholder)

        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)

        count.font = .systemFont(ofSize: 13)
        count.textColor = .tertiaryLabelColor
        count.alignment = .center
        addSubview(count)

        let glyph = NSFont.systemFont(ofSize: 17, weight: .medium)
        let serif = glyph.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 17) } ?? glyph
        formatButton.attributedTitle = NSAttributedString(string: "T", attributes: [.font: serif, .foregroundColor: NSColor.labelColor])
        formatButton.setAccessibilityLabel("Text style")
        formatButton.bezelStyle = .glass
        formatButton.borderShape = .circle
        formatButton.controlSize = .large
        formatButton.toolTip = "Text style"
        addSubview(formatButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setFont(_ font: NSFont) {
        textView.setBaseFont(font)
        textView.placeholder.font = font
        textView.placeholder.sizeToFit()
        // Labels and text containers both pad by a few points; these offsets line the two up.
        let padding = textView.textContainer?.lineFragmentPadding ?? 5
        textView.placeholder.setFrameOrigin(NSPoint(x: textView.textContainerInset.width + padding - 2,
                                                    y: textView.textContainerInset.height))
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        tint.frame = bounds
        let left: CGFloat
        if let pinnedEditorWidth {
            left = max(0, bounds.width - pinnedEditorWidth)
        } else {
            left = sidebarOpen ? Self.sidebarWidth : 0
        }
        sidebar?.isHidden = left < 9
        sidebar?.frame = NSRect(x: 8, y: 8, width: max(0, left - 8), height: bounds.height - 16)

        let top = max(safeAreaInsets.top, 40)
        let width = bounds.width - left
        // Keeps the centred title clear of the toolbar buttons.
        let titleWidth = max(40, width - 2 * 124)
        title.frame = NSRect(x: left + (width - titleWidth) / 2, y: (top - 17) / 2, width: titleWidth, height: 17)
        scroll.frame = NSRect(x: left, y: top, width: width, height: max(0, bounds.height - top - 46))
        textView.fitImages()
        count.frame = NSRect(x: left + 50, y: bounds.height - 32, width: max(0, width - 100), height: 18)
        formatButton.frame = NSRect(x: bounds.width - 40, y: bounds.height - 40, width: 32, height: 32)
    }
}
