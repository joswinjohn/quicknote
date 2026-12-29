import AppKit

extension NSAttributedString.Key {
    /// Marks a paragraph drawn as a horizontal line.
    static let markdownRule = NSAttributedString.Key("quicknote.rule")
    /// Marks the "-", "*" or "+" that is drawn as a bullet.
    static let markdownBullet = NSAttributedString.Key("quicknote.bullet")
    /// Whether a checklist item is checked, on the "- [ ] " that is drawn as a checkbox.
    static let markdownCheckbox = NSAttributedString.Key("quicknote.checkbox")
    /// A `MarkdownImage`, on the reference it is drawn in place of.
    static let markdownImage = NSAttributedString.Key("quicknote.image")
    /// A `MathBox`, on the LaTeX it is drawn in place of.
    static let markdownMath = NSAttributedString.Key("quicknote.math")
}

private func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

/// Styles Markdown in place. The text itself is never changed, so notes stay plain Markdown files.
enum Markdown {
    static let rule = regex(#"^ {0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#)
    static let heading = regex(#"^(#{1,6})[ \t]+"#)
    /// Groups: indentation, marker, digits (numbered lists only), state (checklists only; a space means unchecked).
    static let list = regex(#"^([ \t]*)([-*+]|(\d{1,9})[.)])[ \t]+(?:\[([ xX])\][ \t]+)?"#)

    /// A stored image on a line of its own. Group: file name.
    static let image = regex(#"^!\[[^\]\n]*\]\(images/([A-Za-z0-9-]+\.[a-z]+)\)[ \t]*$"#)
    private static let anyImage = regex(#"!\[[^\]\n]*\]\(images/[A-Za-z0-9-]+\.[a-z]+\)"#)

    static func reference(to imageName: String) -> String { "![](\(ImageLibrary.folder)/\(imageName))" }
    static func isImage(_ line: String) -> Bool {
        image.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil
    }
    /// The text a person would count or search, without image file names.
    static func withoutImages(_ text: String) -> String {
        guard text.contains("](images/") else { return text }
        return anyImage.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: "")
    }

    /// Groups: contents of $$…$$, or contents of $…$. As in other Markdown apps the dollar signs must touch the contents, and
    /// extra checks on what follows keep amounts like "$5-$10" and paths like "$HOME/$USER" as text.
    private static let math = regex(#"(?<!\\)(?:\$\$(?=[^\s$])([^$\n]*[^\s$\\])\$\$|\$(?=[^\s$])([^$\n]*[^\s$\\])\$(?!\d)(?<![-/:,.=+_]\$(?=[A-Za-z])))"#)

    /// Equations in a line: the whole range, and the range of the LaTeX inside.
    static func equations(in line: String) -> [(range: NSRange, latex: NSRange)] {
        guard line.contains("$") else { return [] }
        return math.matches(in: line, range: NSRange(location: 0, length: line.utf16.count)).map {
            ($0.range, $0.range(at: 1).location == NSNotFound ? $0.range(at: 2) : $0.range(at: 1))
        }
    }

    /// The text as a person would read it: no image file names, and equations without LaTeX commands.
    static func readable(_ text: String) -> String {
        let text = withoutImages(text)
        let result = NSMutableString(string: text)
        for (range, latex) in equations(in: text).reversed() {
            if let row = MathLatex.parse((text as NSString).substring(with: latex)) {
                result.replaceCharacters(in: range, with: MathLatex.plain(row).trimmingCharacters(in: .whitespaces))
            }
        }
        return result as String
    }

    private static let code = regex(#"(`+)([^`]+)\1(?!`)"#)
    private static let bold = [regex(#"(\*\*)(?=\S)(.+?)(?<=\S)\*\*(?!\*)"#), regex(#"(?<!\w)(__)(?=\S)(.+?)(?<=\S)__(?!\w)"#)]
    private static let strike = regex(#"(~~)(?=\S)(.+?)(?<=\S)~~"#)
    private static let italic = [regex(#"(?<![*\w])(\*)(?=[^\s*])(.+?)(?<=[^\s*])\*(?![*\w])"#),
                                 regex(#"(?<![_\w])(_)(?=[^\s_])(.+?)(?<=[^\s_])_(?![_\w])"#)]

    static func headingSize(_ level: Int, _ base: CGFloat) -> CGFloat {
        let scale: [CGFloat] = [1.75, 1.45, 1.2, 1.1, 1, 1]
        return (base * scale[level - 1]).rounded()
    }

    /// Restyles one paragraph. Marks are shown while `editing` it and hidden otherwise.
    static func style(_ storage: NSTextStorage, paragraph: NSRange, base: NSFont, editing: Bool,
                      findImage: (String) -> MarkdownImage?,
                      findMath: (_ latex: String, _ location: Int, _ size: CGFloat) -> MathBox?) {
        storage.setAttributes([.font: base, .foregroundColor: NSColor.labelColor], range: paragraph)
        var line = (storage.string as NSString).substring(with: paragraph)
        while let last = line.last, last.isNewline { line.removeLast() }
        guard !line.isEmpty else { return }
        let text = NSMutableString(string: line)
        let whole = NSRange(location: 0, length: text.length)
        func absolute(_ range: NSRange) -> NSRange { NSRange(location: paragraph.location + range.location, length: range.length) }
        func dim(_ range: NSRange) {
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: absolute(range))
        }
        func mark(_ range: NSRange) {
            if editing { return dim(range) }
            storage.addAttributes([.font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear], range: absolute(range))
        }

        if let match = image.firstMatch(in: line, range: whole) {
            guard let picture = findImage(text.substring(with: match.range(at: 1))) else { return dim(whole) }
            let height = picture.size.height + 2 * MarkdownFragment.imageMargin
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.minimumLineHeight = height
            paragraphStyle.maximumLineHeight = height
            storage.addAttributes([.font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear,
                                   .paragraphStyle: paragraphStyle], range: paragraph)
            storage.addAttribute(.markdownImage, value: picture, range: absolute(whole)) // not the line break
            // Puts the cursor at the image's right edge when it is after the image.
            storage.addAttribute(.kern, value: picture.size.width,
                                 range: NSRange(location: paragraph.location + whole.length - 1, length: 1))
            return
        }

        if rule.firstMatch(in: line, range: whole) != nil {
            if editing {
                dim(whole)
            } else {
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: absolute(whole))
                storage.addAttribute(.markdownRule, value: true, range: paragraph)
            }
            return
        }

        if let match = heading.firstMatch(in: line, range: whole) {
            let size = headingSize(match.range(at: 1).length, base.pointSize)
            storage.addAttribute(.font, value: adding(.bold, to: base.withSize(size)), range: paragraph)
            if match.range.length < whole.length { mark(match.range) } else { dim(match.range) }
        } else if let match = list.firstMatch(in: line, range: whole) {
            let marker = match.range(at: 2), state = match.range(at: 4)
            let numbered = match.range(at: 3).location != NSNotFound, checklist = state.location != NSNotFound
            if checklist {
                let checked = text.substring(with: state) != " "
                // The box takes the place of the bullet, but goes after a number.
                let start = numbered ? state.location - 1 : marker.location
                let bracket = NSRange(location: NSMaxRange(state), length: 1)
                storage.addAttributes([.foregroundColor: NSColor.clear, .markdownCheckbox: checked],
                                      range: absolute(NSRange(location: start, length: NSMaxRange(match.range) - start)))
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 0.01),
                                     range: absolute(NSRange(location: start, length: bracket.location - start)))
                // The closing bracket makes room for the box, so the width is the same in both states.
                let advance = ("]" as NSString).size(withAttributes: [.font: base]).width
                storage.addAttribute(.kern, value: base.pointSize * 1.2 - advance, range: absolute(bracket))
                if checked {
                    let content = NSRange(location: NSMaxRange(match.range), length: whole.length - NSMaxRange(match.range))
                    storage.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor,
                                           .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: absolute(content))
                }
            }
            let paragraphStyle = NSMutableParagraphStyle()
            let prefix = storage.attributedSubstring(from: absolute(match.range))
            paragraphStyle.headIndent = prefix.size().width // wrapped lines align with the item's text
            storage.addAttribute(.paragraphStyle, value: paragraphStyle, range: paragraph)
            if checklist && !numbered {
                text.replaceCharacters(in: marker, with: "-")
            } else if !numbered {
                storage.addAttributes([.foregroundColor: NSColor.clear, .markdownBullet: true], range: absolute(marker))
                text.replaceCharacters(in: marker, with: "-") // so a "*" bullet can't pair up as italics
            } else {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(marker))
            }
        }

        // Handled marks are blanked out so that later patterns don't match them again.
        func blank(_ range: NSRange) {
            text.replaceCharacters(in: range, with: String(repeating: "\u{1}", count: range.length))
        }
        func inline(_ pattern: NSRegularExpression, blankContent: Bool = false, apply: (NSRange) -> Void) {
            for match in pattern.matches(in: text as String, range: whole) {
                let open = match.range(at: 1)
                let close = NSRange(location: NSMaxRange(match.range) - open.length, length: open.length)
                apply(absolute(match.range(at: 2)))
                mark(open)
                mark(close)
                if blankContent { blank(match.range) } else { blank(open); blank(close) }
            }
        }
        func trait(_ trait: NSFontDescriptor.SymbolicTraits) -> (NSRange) -> Void {
            { range in
                storage.enumerateAttribute(.font, in: range) { value, part, _ in
                    guard let font = value as? NSFont, font.pointSize > 1,
                          storage.attribute(.markdownMath, at: part.location, effectiveRange: nil) == nil else { return }
                    storage.addAttribute(.font, value: adding(trait, to: font), range: part)
                }
            }
        }
        inline(code, blankContent: true) { range in
            let size = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize ?? base.pointSize
            storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size * 0.93, weight: .regular),
                                   .backgroundColor: NSColor.white.withAlphaComponent(0.09)], range: range)
        }
        for (range, latex) in equations(in: text as String) {
            let place = absolute(range)
            let size = (storage.attribute(.font, at: place.location, effectiveRange: nil) as? NSFont)?.pointSize ?? base.pointSize
            guard let box = findMath(text.substring(with: latex), place.location, size) else {
                dim(range)
                blank(range)
                continue
            }
            storage.addAttributes([.font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear, .markdownMath: box], range: place)
            // The last character makes room: its size and offset give the line the height needed, its kerning the width.
            let unit = NSFont.systemFont(ofSize: 100)
            let up = unit.ascender / 100, down = -unit.descender / 100
            let spacer = NSFont.systemFont(ofSize: max((box.ascent + box.descent) / (up + down), 1))
            let last = NSRange(location: NSMaxRange(place) - 1, length: 1)
            let advance = ("$" as NSString).size(withAttributes: [.font: spacer]).width
            storage.addAttributes([.font: spacer, .baselineOffset: box.ascent - spacer.ascender, .kern: box.width - advance], range: last)
            blank(range)
        }
        for pattern in bold { inline(pattern, apply: trait(.bold)) }
        inline(strike) { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: $0) }
        for pattern in italic { inline(pattern, apply: trait(.italic)) }
    }

    private static func adding(_ trait: NSFontDescriptor.SymbolicTraits, to font: NSFont) -> NSFont {
        let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait))
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    /// A line as plain text for titles and previews, or nil if there is nothing to show.
    static func plain(_ line: String) -> String? {
        let whole = NSRange(location: 0, length: line.utf16.count)
        if rule.firstMatch(in: line, range: whole) != nil { return nil }
        var result = readable(line)
        for pattern in [heading, list] {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count), withTemplate: "")
        }
        // The same patterns as the editor, so only marks that are hidden there are removed here.
        for pattern in [code] + bold + [strike] + italic {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count), withTemplate: "$2")
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }
}

/// Draws bullets, checkboxes, horizontal lines and images over the (invisible) characters that stand for them.
final class MarkdownFragment: NSTextLayoutFragment {
    private var attributed: NSAttributedString? { (textElement as? NSTextParagraph)?.attributedString }
    private var lineWidth: CGFloat {
        guard let container = textLayoutManager?.textContainer else { return 0 }
        return container.size.width - 2 * container.lineFragmentPadding
    }

    static let imageMargin: CGFloat = 6

    /// The image and its place in this fragment's coordinates.
    var image: (image: MarkdownImage, frame: CGRect)? {
        guard let attributed, attributed.length > 0, let line = textLineFragments.first,
              let image = attributed.attribute(.markdownImage, at: 0, effectiveRange: nil) as? MarkdownImage else { return nil }
        let origin = CGPoint(x: line.typographicBounds.minX, y: line.typographicBounds.minY + Self.imageMargin)
        return (image, CGRect(origin: origin, size: image.size))
    }

    /// The checkbox, the place of its state character in this paragraph, and its frame in this fragment's coordinates.
    var checkbox: (checked: Bool, state: Int, frame: CGRect)? {
        guard let attributed, let line = textLineFragments.first else { return nil }
        var result: (Bool, Int, CGRect)?
        attributed.enumerateAttribute(.markdownCheckbox, in: NSRange(location: 0, length: attributed.length)) { value, range, stop in
            guard let checked = value as? Bool else { return }
            stop.pointee = true
            let bracket = (attributed.string as NSString).range(of: "]", range: range).location
            guard bracket != NSNotFound, let font = attributed.attribute(.font, at: bracket, effectiveRange: nil) as? NSFont else { return }
            let side = (font.pointSize * 0.95).rounded()
            result = (checked, bracket - 1, CGRect(
                x: line.typographicBounds.minX + line.locationForCharacter(at: bracket).x + 1,
                y: line.typographicBounds.minY + line.glyphOrigin.y - (font.capHeight + side) / 2, width: side, height: side))
        }
        return result
    }

    /// Equations and the points where they start on the baseline, in this fragment's coordinates.
    var equations: [(box: MathBox, range: NSRange, baseline: CGPoint)] {
        guard let attributed else { return [] }
        var result: [(MathBox, NSRange, CGPoint)] = []
        attributed.enumerateAttribute(.markdownMath, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            let last = NSMaxRange(range) - 1
            guard let box = value as? MathBox, let line = textLineFragments.first(where: { NSLocationInRange(last, $0.characterRange) }) else { return }
            result.append((box, range, CGPoint(x: line.typographicBounds.minX + line.locationForCharacter(at: last).x,
                                               y: line.typographicBounds.minY + line.glyphOrigin.y)))
        }
        return result
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: 0, y: 0, width: lineWidth, height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let attributed, attributed.length > 0, let line = textLineFragments.first else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if let (image, frame) = image {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            let target = frame.offsetBy(dx: point.x, dy: point.y)
            NSBezierPath(roundedRect: target, xRadius: 6, yRadius: 6).addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            image.library.picture(image.url)?.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1,
                                                   respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        for (box, _, baseline) in equations where !box.isBeingEdited {
            box.layout.draw(in: context, at: CGPoint(x: point.x + baseline.x + MathBox.margin * box.scale, y: point.y + baseline.y), scale: box.scale)
        }
        if attributed.attribute(.markdownRule, at: 0, effectiveRange: nil) != nil {
            context.setFillColor(NSColor.white.withAlphaComponent(0.2).cgColor)
            let x = point.x + line.typographicBounds.minX
            context.fill(CGRect(x: x, y: point.y + line.typographicBounds.midY.rounded(), width: lineWidth, height: 1))
        }
        if let (checked, _, frame) = checkbox { drawCheckbox(checked, in: frame.offsetBy(dx: point.x, dy: point.y), context) }
        attributed.enumerateAttribute(.markdownBullet, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            guard value != nil, let font = attributed.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            let left = line.locationForCharacter(at: range.location).x
            let right = line.locationForCharacter(at: NSMaxRange(range)).x
            let radius = font.pointSize * 0.17
            let x = point.x + line.typographicBounds.minX + (left + right) / 2
            let y = point.y + line.typographicBounds.minY + line.glyphOrigin.y - font.xHeight / 2
            context.setFillColor(NSColor.white.withAlphaComponent(0.7).cgColor)
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
    }

    private func drawCheckbox(_ checked: Bool, in frame: CGRect, _ context: CGContext) {
        let side = frame.width, radius = side * 0.25
        guard checked else {
            context.addPath(CGPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
            context.setLineWidth(1)
            return context.strokePath()
        }
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        context.fillPath()
        context.addLines(between: [(0.25, 0.53), (0.43, 0.71), (0.76, 0.31)].map {
            CGPoint(x: frame.minX + $0.0 * side, y: frame.minY + $0.1 * side)
        })
        context.setStrokeColor(NSColor(srgbRed: 0.075, green: 0.08, blue: 0.09, alpha: 1).cgColor)
        context.setLineWidth(side * 0.13)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }
}
