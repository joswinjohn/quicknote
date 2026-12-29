import AppKit

/// An equation measured and ready to draw. Coordinates have y pointing down with 0 on the baseline.
struct MathLayout {
    struct RowFrame {
        let row: MathRow
        var origin: CGPoint
        let stops: [CGFloat]     // cursor positions, one more than there are atoms
        let ascent, descent: CGFloat
        var frame: CGRect { CGRect(x: origin.x, y: origin.y - ascent, width: max(stops.last!, 4), height: ascent + descent) }
    }
    private enum Mark {
        case line(CTLine, dim: Bool)
        case path(CGPath)
        case box(CGSize)
    }

    private(set) var width: CGFloat = 0
    private(set) var ascent: CGFloat = 0
    private(set) var descent: CGFloat = 0
    private(set) var rows: [RowFrame] = []
    private var marks: [(mark: Mark, at: CGPoint)] = []

    init(_ root: MathRow, size: CGFloat, editing: Bool = false) {
        self = Self.row(root, size, editing, isRoot: true)
    }
    private init() {}

    // MARK: Building

    private mutating func add(_ other: MathLayout, x: CGFloat, y: CGFloat = 0) {
        marks += other.marks.map { ($0.mark, CGPoint(x: $0.at.x + x, y: $0.at.y + y)) }
        rows += other.rows.map { frame in
            var frame = frame
            frame.origin.x += x
            frame.origin.y += y
            return frame
        }
        width = max(width, x + other.width)
        ascent = max(ascent, other.ascent - y)
        descent = max(descent, other.descent + y)
    }

    private mutating func fill(_ rect: CGRect) { marks.append((.path(CGPath(rect: rect, transform: nil)), .zero)) }

    private static func row(_ row: MathRow, _ size: CGFloat, _ editing: Bool, isRoot: Bool = false) -> MathLayout {
        var result = MathLayout()
        var stops: [CGFloat] = [0]
        var x: CGFloat = 0
        var previous: MathAtom?
        var previousPiece: MathLayout? // scripts attach to this
        if row.isEmpty && (editing || isRoot) {
            let box = CGSize(width: size * 0.5, height: size * 0.72)
            result.marks.append((.box(box), CGPoint(x: size * 0.05, y: -size * 0.68)))
            result.width = size * 0.6
            stops = [size * 0.3]
        }
        for (index, atom) in row.atoms.enumerated() {
            let piece = Self.atom(atom, size, editing, after: previousPiece)
            let next = index + 1 < row.atoms.count ? row.atoms[index + 1] : nil
            let space = spacing(atom, previous: previous, next: next)
            x += space.before * size
            result.add(piece, x: x)
            x += piece.width + space.after * size
            stops.append(x)
            previous = atom
            previousPiece = piece
        }
        result.width = max(result.width, x)
        // Rows keep at least a letter's height, so the line doesn't jump while typing.
        result.ascent = max(result.ascent, size * 0.7)
        result.descent = max(result.descent, size * 0.2)
        result.rows.insert(RowFrame(row: row, origin: .zero, stops: stops, ascent: result.ascent, descent: result.descent), at: 0)
        return result
    }

    private static func spacing(_ atom: MathAtom, previous: MathAtom?, next: MathAtom?) -> (before: CGFloat, after: CGFloat) {
        switch atom.kind {
        case .symbol(let symbol):
            switch symbol.role {
            case .binary:
                // A sign at the start or after another operator belongs to what follows it.
                let role = previous?.symbol?.role
                if previous == nil || role == .binary || role == .relation || role == .punctuation || role == .function { return (0, 0) }
                return (0.2, 0.2)
            case .relation: return (previous == nil ? 0 : 0.26, 0.26)
            case .punctuation: return (0, 0.18)
            case .function:
                let isTight: Bool
                switch next?.kind {
                case .fence?, .script?, nil: isTight = true
                default: isTight = false
                }
                let role = previous?.symbol?.role
                return (role == .variable || role == .digit ? 0.16 : 0, isTight ? 0 : 0.16)
            default: return (0, 0)
            }
        case .script:
            if previous?.symbol?.role == .function, case .symbol? = next?.kind { return (0, 0.16) }
            return (0, 0.03)
        case .big: return (previous == nil ? 0 : 0.12, 0.14)
        case .fraction: return (0.06, 0.06)
        default: return (0, 0.02)
        }
    }

    private static func atom(_ atom: MathAtom, _ size: CGFloat, _ editing: Bool, after base: MathLayout?) -> MathLayout {
        var result = MathLayout()
        let axis = size * 0.27 // height of the fraction bar and of "+"
        let bar = max(0.8, size * 0.055)
        let small = max(size * 0.72, 7)
        switch atom.kind {
        case .symbol(let symbol):
            if symbol.glyph.isEmpty { return result }
            return text(symbol.role == .variable ? italic(symbol.glyph) : symbol.glyph, size)

        case .command(let name):
            result = text("\\" + name, size, dim: true)

        case .fraction, .binomial:
            let inner = max(size * 0.88, 7)
            let top = row(atom.rows[0], inner, editing), bottom = row(atom.rows[1], inner, editing)
            let isFraction = atom.kind == .fraction
            let gap = size * (isFraction ? 0.12 : 0.06), side = size * 0.08
            let width = max(top.width, bottom.width) + 2 * side
            var stack = MathLayout()
            stack.add(top, x: (width - top.width) / 2, y: -axis - bar / 2 - gap - top.descent)
            stack.add(bottom, x: (width - bottom.width) / 2, y: -axis + bar / 2 + gap + bottom.ascent)
            stack.width = width
            if isFraction {
                stack.fill(CGRect(x: 0, y: -axis - bar / 2, width: width, height: bar))
                return stack
            }
            result = fenced(stack, "(", ")", size)

        case .root(let indexed):
            let inside = row(atom.rows.last!, size, editing)
            let gap = size * 0.12, hook = size * 0.55
            let top = -inside.ascent - gap, bottom = inside.descent
            var left: CGFloat = 0
            if indexed {
                let index = row(atom.rows[0], max(size * 0.6, 6), editing)
                left = max(0, index.width - hook * 0.45)
                result.add(index, x: 0, y: min(bottom - (bottom - top) * 0.45, 0) - index.descent - size * 0.1)
            }
            let path = CGMutablePath()
            let middle = bottom - (bottom - top) * 0.42
            path.move(to: CGPoint(x: left + hook * 0.06, y: middle + size * 0.05))
            path.addLine(to: CGPoint(x: left + hook * 0.25, y: middle - size * 0.03))
            path.addLine(to: CGPoint(x: left + hook * 0.55, y: bottom))
            path.addLine(to: CGPoint(x: left + hook * 0.95, y: top))
            path.addLine(to: CGPoint(x: left + hook + inside.width + size * 0.08, y: top))
            result.marks.append((.path(path.copy(strokingWithWidth: bar, lineCap: .round, lineJoin: .round, miterLimit: 4)), .zero))
            result.add(inside, x: left + hook)
            result.width = left + hook + inside.width + size * 0.1
            result.ascent = max(result.ascent, -top + bar)

        case .script:
            let baseAscent = base?.ascent ?? size * 0.7, baseDescent = base?.descent ?? 0
            var top: MathLayout?, bottom: MathLayout?
            if let sup = atom.sup() { top = row(sup, small, editing) }
            if let sub = atom.sub() { bottom = row(sub, small, editing) }
            var up = top.map { max(size * 0.36 + max(0, $0.descent - size * 0.15), baseAscent - $0.ascent * 0.45) } ?? 0
            let down = bottom.map { max(size * 0.2, baseDescent + size * 0.05, $0.ascent - size * 0.42) } ?? 0
            if let top, let bottom { up = max(up, top.descent + bottom.ascent - down) }
            if let top { result.add(top, x: size * 0.04, y: -up) }
            if let bottom { result.add(bottom, x: size * 0.02, y: down) }

        case .fence(let open, let close):
            result = fenced(row(atom.rows[0], size, editing), open, close, size)

        case .big(let latex, let glyph, let limits):
            let isIntegral = latex.hasSuffix("int")
            var sign = text(glyph, size * (isIntegral ? 1.5 : 1.3))
            let shift = (sign.ascent - sign.descent) / 2 - axis // centred on the axis
            var centred = MathLayout()
            centred.add(sign, x: 0, y: shift)
            sign = centred
            guard limits else { return sign }
            let lower = row(atom.rows[0], small, editing), upper = row(atom.rows[1], small, editing)
            let showsLower = editing || !atom.rows[0].isEmpty, showsUpper = editing || !atom.rows[1].isEmpty
            if isIntegral {
                result.add(sign, x: 0)
                if showsUpper { result.add(upper, x: sign.width + size * 0.05, y: -sign.ascent + upper.ascent * 0.6) }
                if showsLower { result.add(lower, x: sign.width - size * 0.2, y: sign.descent) }
            } else {
                let width = max(sign.width, showsLower ? lower.width : 0, showsUpper ? upper.width : 0)
                result.add(sign, x: (width - sign.width) / 2)
                let gap = size * 0.06
                if showsUpper { result.add(upper, x: (width - upper.width) / 2, y: -sign.ascent - gap - upper.descent) }
                if showsLower { result.add(lower, x: (width - lower.width) / 2, y: sign.descent + gap + lower.ascent) }
                result.width = width
            }

        case .accent(let name):
            let inside = row(atom.rows[0], size, editing)
            result.add(inside, x: 0)
            let y = -inside.ascent - size * 0.08, middle = inside.width / 2
            let path = CGMutablePath()
            switch name {
            case "underline":
                path.move(to: CGPoint(x: 0, y: inside.descent + bar))
                path.addLine(to: CGPoint(x: inside.width, y: inside.descent + bar))
                result.descent += 2 * bar
            case "vec":
                let end = max(inside.width, size * 0.5), wing = size * 0.09
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: end, y: y))
                path.move(to: CGPoint(x: end - wing, y: y - wing))
                path.addLine(to: CGPoint(x: end, y: y))
                path.addLine(to: CGPoint(x: end - wing, y: y + wing))
            case "hat":
                let half = min(inside.width / 2, size * 0.25)
                path.move(to: CGPoint(x: middle - half, y: y + size * 0.04))
                path.addLine(to: CGPoint(x: middle, y: y - size * 0.1))
                path.addLine(to: CGPoint(x: middle + half, y: y + size * 0.04))
            case "dot":
                path.addEllipse(in: CGRect(x: middle - bar * 0.7, y: y - bar * 0.7, width: bar * 1.4, height: bar * 1.4))
            default:
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: inside.width, y: y))
            }
            result.marks.append((.path(path.copy(strokingWithWidth: bar, lineCap: .round, lineJoin: .round, miterLimit: 4)), .zero))
            result.ascent = max(result.ascent, -y + size * 0.12)
        }
        return result
    }

    /// Brackets drawn as glyphs stretched to the height of what they enclose.
    private static func fenced(_ inside: MathLayout, _ open: String, _ close: String, _ size: CGFloat) -> MathLayout {
        var result = MathLayout()
        let axis = size * 0.27
        let half = max(inside.ascent - axis, inside.descent + axis, size * 0.5) + size * 0.04
        func add(_ mark: String, x: CGFloat) -> CGFloat {
            guard !mark.isEmpty else { return x + size * 0.06 }
            let font = mathFont(size) as CTFont
            var character = Array(mark.utf16)[0], glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
                  let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return x }
            let bounds = path.boundingBoxOfPath
            let stretch = 2 * half / bounds.height
            let widen = min(1.5, max(1, stretch.squareRoot()))
            var transform = CGAffineTransform(a: widen, b: 0, c: 0, d: -stretch, tx: x + size * 0.05 - bounds.minX * widen,
                                              ty: -axis + bounds.midY * stretch)
            if let placed = path.copy(using: &transform) { result.marks.append((.path(placed), .zero)) }
            return x + bounds.width * widen + size * 0.1
        }
        let start = add(open, x: 0)
        result.add(inside, x: start)
        result.width = add(close, x: start + inside.width)
        result.ascent = max(result.ascent, half + axis)
        result.descent = max(result.descent, half - axis)
        return result
    }

    private static func mathFont(_ size: CGFloat) -> NSFont {
        NSFont(name: "STIXTwoMath-Regular", size: size) ?? NSFont(name: "Times New Roman", size: size) ?? .systemFont(ofSize: size)
    }

    private static func text(_ string: String, _ size: CGFloat, dim: Bool = false) -> MathLayout {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: mathFont(size), .init(kCTForegroundColorFromContextAttributeName as String): true]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        var result = MathLayout()
        result.width = CTLineGetTypographicBounds(line, nil, nil, nil)
        if !bounds.isNull {
            result.ascent = max(0, bounds.maxY)
            result.descent = max(0, -bounds.minY)
        }
        result.marks = [(.line(line, dim: dim), .zero)]
        return result
    }

    /// Letters in the mathematical italic alphabet.
    private static func italic(_ string: String) -> String {
        guard let scalar = string.unicodeScalars.first, string.unicodeScalars.count == 1 else { return string }
        let value: UInt32
        switch scalar.value {
        case 0x68: value = 0x210E // "h" has its own place in Unicode
        case 0x61...0x7A: value = 0x1D44E + scalar.value - 0x61
        case 0x41...0x5A: value = 0x1D434 + scalar.value - 0x41
        case 0x3B1...0x3C9: value = 0x1D6FC + scalar.value - 0x3B1
        default: return string
        }
        return Unicode.Scalar(value).map(String.init) ?? string
    }

    // MARK: Drawing and hit testing

    /// Draws with the baseline starting at `origin` in a flipped context.
    func draw(in context: CGContext, at origin: CGPoint, scale: CGFloat = 1) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        for (mark, at) in marks {
            context.setFillColor(CGColor(gray: 1, alpha: 0.85))
            switch mark {
            case .line(let line, let dim):
                if dim { context.setFillColor(CGColor(gray: 1, alpha: 0.5)) }
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = at
                CTLineDraw(line, context)
            case .path(let path):
                context.saveGState()
                context.translateBy(x: at.x, y: at.y)
                context.addPath(path)
                context.fillPath()
                context.restoreGState()
            case .box(let size):
                context.setFillColor(CGColor(gray: 1, alpha: 0.13))
                context.addPath(CGPath(roundedRect: CGRect(origin: at, size: size), cornerWidth: 2, cornerHeight: 2, transform: nil))
                context.fillPath()
            }
        }
    }

    func frame(of row: MathRow) -> RowFrame? { rows.first { $0.row === row } }

    /// The row and cursor position nearest to a point, preferring the innermost row that contains it.
    func position(at point: CGPoint) -> (row: MathRow, index: Int)? {
        let hits = rows.filter { $0.frame.insetBy(dx: -2, dy: -1).contains(point) }
        guard let best = hits.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) ?? rows.first else { return nil }
        return (best.row, index(in: best, x: point.x))
    }

    func index(in frame: RowFrame, x: CGFloat) -> Int {
        frame.stops.indices.min { abs(frame.stops[$0] + frame.origin.x - x) < abs(frame.stops[$1] + frame.origin.x - x) } ?? 0
    }
}

/// An equation as placed in a note.
final class MathBox: NSObject {
    let layout: MathLayout
    let scale: CGFloat
    /// The live editor draws itself, so the text only reserves space for it.
    let isBeingEdited: Bool

    init(layout: MathLayout, fitting width: CGFloat, isBeingEdited: Bool = false) {
        self.layout = layout
        scale = min(1, max(width, 40) / max(layout.width + 2 * Self.margin, 1))
        self.isBeingEdited = isBeingEdited
    }

    static let margin: CGFloat = 2
    var width: CGFloat { (layout.width + 2 * Self.margin) * scale }
    var ascent: CGFloat { (layout.ascent + Self.margin) * scale }
    var descent: CGFloat { (layout.descent + Self.margin) * scale }
    /// Frame relative to the point where the equation starts on the baseline.
    var frame: CGRect { CGRect(x: 0, y: -ascent, width: width, height: ascent + descent) }
}
