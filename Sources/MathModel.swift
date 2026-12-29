import Foundation

struct MathSymbol: Equatable {
    enum Role { case variable, digit, ordinary, binary, relation, punctuation, function, space }
    let latex: String
    let glyph: String
    let role: Role
}

/// One item in a row: a symbol, or a structure whose parts are rows of their own.
final class MathAtom {
    enum Kind: Equatable {
        case symbol(MathSymbol)
        case command(String)                       // a \command still being typed
        case fraction, binomial                    // [top, bottom]
        case root(indexed: Bool)                   // [index?, radicand]
        case script(sub: Bool, sup: Bool)          // [sub?, sup?]
        case fence(String, String)                 // [contents]
        case big(String, String, limits: Bool)     // LaTeX, glyph; [lower, upper]
        case accent(String)                        // [contents]
    }
    var kind: Kind
    private(set) var rows: [MathRow] = []
    weak var row: MathRow?

    init(_ kind: Kind, _ rows: [MathRow] = []) {
        self.kind = kind
        setRows(rows)
    }

    func setRows(_ new: [MathRow]) {
        rows = new
        for row in new { row.owner = self }
    }

    var symbol: MathSymbol? { if case .symbol(let symbol) = kind { return symbol } else { return nil } }

    func sub() -> MathRow? {
        switch kind {
        case .script(sub: true, _), .big(_, _, limits: true): return rows[0]
        default: return nil
        }
    }
    func sup() -> MathRow? {
        switch kind {
        case .script(let sub, sup: true): return rows[sub ? 1 : 0]
        case .big(_, _, limits: true): return rows[1]
        default: return nil
        }
    }
    /// The parts reached with the up and down arrows.
    var upper: MathRow? { kind == .fraction || kind == .binomial ? rows[0] : sup() }
    var lower: MathRow? { kind == .fraction || kind == .binomial ? rows[1] : sub() }
}

final class MathRow {
    private(set) var atoms: [MathAtom] = []
    weak var owner: MathAtom?

    init(_ atoms: [MathAtom] = []) { replace(0..<0, with: atoms) }

    func replace(_ range: Range<Int>, with new: [MathAtom]) {
        atoms.replaceSubrange(range, with: new)
        for atom in new { atom.row = self }
    }
    /// Removes and returns atoms so they can be placed elsewhere.
    func take(_ range: Range<Int>) -> [MathAtom] {
        let taken = Array(atoms[range])
        atoms.removeSubrange(range)
        return taken
    }
    var isEmpty: Bool { atoms.isEmpty }
}

// MARK: - Symbols

enum MathSymbols {
    static let table: [String: MathSymbol] = {
        var table: [String: MathSymbol] = [:]
        func add(_ role: MathSymbol.Role, _ list: String) {
            let parts = list.split(separator: " ")
            for index in stride(from: 0, to: parts.count, by: 2) {
                table[String(parts[index])] = MathSymbol(latex: "\\" + parts[index], glyph: String(parts[index + 1]), role: role)
            }
        }
        add(.variable, """
            alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν \
            xi ξ pi π rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
            """)
        add(.ordinary, """
            Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ \
            Re ℜ Im ℑ aleph ℵ emptyset ∅ varnothing ∅ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ angle ∠ degree ° prime ′ top ⊤ bot ⊥ \
            ldots … dots … cdots ⋯ vdots ⋮ ddots ⋱ % % # # & & _ _
            """)
        add(.binary, """
            cdot · times × div ÷ pm ± mp ∓ ast ∗ star ⋆ circ ∘ bullet ∙ cup ∪ cap ∩ setminus ∖ wedge ∧ land ∧ vee ∨ lor ∨ \
            oplus ⊕ otimes ⊗
            """)
        add(.relation, """
            le ≤ leq ≤ ge ≥ geq ≥ ne ≠ neq ≠ approx ≈ equiv ≡ sim ∼ simeq ≃ cong ≅ propto ∝ ll ≪ gg ≫ in ∈ notin ∉ ni ∋ \
            subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ to → rightarrow → leftarrow ← gets ← leftrightarrow ↔ Rightarrow ⇒ implies ⇒ \
            Leftarrow ⇐ Leftrightarrow ⇔ iff ⇔ mapsto ↦ mid ∣ parallel ∥ perp ⟂ uparrow ↑ downarrow ↓ therefore ∴
            """)
        for (name, glyph) in [(",", "\u{2009}"), (":", "\u{2005}"), (";", "\u{2004}"), (" ", " "), ("quad", "\u{2003}"), ("qquad", "\u{2003}\u{2003}"), ("!", "")] {
            table[name] = MathSymbol(latex: "\\" + name, glyph: glyph, role: .space)
        }
        for name in functions { table[name] = MathSymbol(latex: "\\" + name, glyph: name, role: .function) }
        return table
    }()

    static let functions: Set<String> = ["sin", "cos", "tan", "sec", "csc", "cot", "sinh", "cosh", "tanh", "coth", "arcsin", "arccos",
                                         "arctan", "log", "ln", "lg", "exp", "lim", "max", "min", "sup", "inf", "det", "gcd", "dim", "ker",
                                         "deg", "arg"]
    static let big: [String: String] = ["sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
                                        "bigcup": "⋃", "bigcap": "⋂"]
    static let accents: Set<String> = ["overline", "bar", "vec", "hat", "underline", "dot"]
    /// Words that turn into symbols as they are typed, without a backslash.
    static let automatic: Set<String> = ["sqrt", "nthroot", "sum", "prod", "int", "infinity", "alpha", "beta", "gamma", "delta", "theta",
                                         "lambda", "sigma", "omega", "phi", "pi", "sin", "cos", "tan", "sec", "csc", "cot", "sinh", "cosh",
                                         "tanh", "arcsin", "arccos", "arctan", "log", "ln", "exp", "lim", "max", "min", "det", "gcd"]
    static let aliases = ["infinity": "infty", "inf": "infty", "union": "cup", "intersect": "cap", "deg": "degree"]

    static func character(_ character: Character) -> MathSymbol? {
        let string = String(character)
        switch character {
        case "0"..."9": return MathSymbol(latex: string, glyph: string, role: .digit)
        case "+": return MathSymbol(latex: "+", glyph: "+", role: .binary)
        case "-", "−": return MathSymbol(latex: "-", glyph: "−", role: .binary)
        case "*": return MathSymbol(latex: "*", glyph: "∗", role: .binary)
        case "=", "<", ">": return MathSymbol(latex: string, glyph: string, role: .relation)
        case ",", ";": return MathSymbol(latex: string, glyph: string, role: .punctuation)
        case ":": return MathSymbol(latex: ":", glyph: ":", role: .relation)
        case "'", "’": return MathSymbol(latex: "'", glyph: "′", role: .ordinary)
        case "%", "#", "&", "_", "$", "`", "\\", "{", "}", "^", "~": return nil
        default:
            if character.isWhitespace || character.isNewline || character.unicodeScalars.contains(where: { $0.value < 32 }) { return nil }
            return MathSymbol(latex: string, glyph: string, role: character.isLetter ? .variable : .ordinary)
        }
    }

    static func text(_ string: String) -> MathSymbol { MathSymbol(latex: "\\text{\(string)}", glyph: string, role: .ordinary) }
    static func atom(_ name: String) -> MathAtom { MathAtom(.symbol(table[name]!)) }
}

// MARK: - LaTeX

enum MathLatex {
    static let empty = "\\square"

    static func string(_ row: MathRow) -> String {
        var result = ""
        var previous: MathAtom?
        for atom in row.atoms {
            let next = string(atom)
            // "{}" keeps neighbouring scripts apart; "x^2^3" isn't valid LaTeX.
            if case .script = atom.kind, let previous {
                switch previous.kind {
                case .script, .big: result += "{}"
                default: break
                }
            }
            if case .command = atom.kind {} else { previous = atom }
            // "\pi r" needs its space; "\pi2" doesn't.
            if let first = next.first, first.isASCII, first.isLetter, endsInCommand(result) { result += " " }
            result += next
        }
        return result
    }

    private static func endsInCommand(_ latex: String) -> Bool {
        let letters = latex.reversed().prefix { $0.isASCII && $0.isLetter }.count
        return letters > 0 && latex.dropLast(letters).last == "\\"
    }

    private static func string(_ atom: MathAtom) -> String {
        func group(_ index: Int) -> String { "{" + string(atom.rows[index]) + "}" }
        func script(_ mark: String, _ row: MathRow?) -> String {
            guard let row else { return "" }
            let inner = string(row)
            return mark + (inner.count == 1 ? inner : "{\(inner)}")
        }
        switch atom.kind {
        case .symbol(let symbol): return symbol.latex
        case .command: return ""
        case .fraction: return "\\frac" + group(0) + group(1)
        case .binomial: return "\\binom" + group(0) + group(1)
        case .root(let indexed): return indexed ? "\\sqrt[" + string(atom.rows[0]) + "]" + group(1) : "\\sqrt" + group(0)
        case .script: return script("_", atom.sub()) + script("^", atom.sup())
        case .big(let latex, _, _): return latex + script("_", atom.sub()) + script("^", atom.sup())
        case .accent(let name): return "\\" + name + group(0)
        case .fence(let open, let close):
            func delimiter(_ mark: String) -> String { mark.isEmpty ? "." : mark == "{" || mark == "}" ? "\\" + mark : mark }
            let inner = string(atom.rows[0])
            return "\\left" + delimiter(open) + inner + "\\right" + delimiter(close)
        }
    }

    /// Returns nil for LaTeX this editor can't represent, so that it is never rewritten with parts missing.
    static func parse(_ latex: String) -> MathRow? {
        var parser = Parser(Array(latex))
        guard let atoms = parser.row(until: []), parser.position == parser.input.count else { return nil }
        return MathRow(atoms)
    }

    /// The equation as readable text, for titles and character counts.
    static func plain(_ row: MathRow) -> String {
        row.atoms.map { atom -> String in
            func part(_ row: MathRow) -> String {
                let text = plain(row)
                return row.atoms.count > 1 && !row.atoms.allSatisfy({ $0.symbol?.role == .digit }) ? "(\(text))" : text
            }
            func scripts() -> String { (atom.sub().map { "_" + part($0) } ?? "") + (atom.sup().map { "^" + part($0) } ?? "") }
            switch atom.kind {
            case .symbol(let symbol): return symbol.role == .function ? symbol.glyph + " " : symbol.glyph
            case .command: return ""
            case .fraction: return part(atom.rows[0]) + "/" + part(atom.rows[1])
            case .binomial: return "C(\(plain(atom.rows[0])),\(plain(atom.rows[1])))"
            case .root(let indexed): return (indexed ? plain(atom.rows[0]) : "") + "√" + part(atom.rows.last!)
            case .script: return scripts()
            case .big(_, let glyph, _): return glyph + scripts() + " "
            case .fence(let open, let close): return open + plain(atom.rows[0]) + close
            case .accent: return plain(atom.rows[0])
            }
        }.joined()
    }

    private struct Parser {
        let input: [Character]
        var position = 0
        var depth = 0
        init(_ input: [Character]) { self.input = input }

        var next: Character? { position < input.count ? input[position] : nil }
        mutating func skipSpaces() { while next == " " { position += 1 } }

        mutating func row(until stops: Set<Character>) -> [MathAtom]? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { return nil }
            var atoms: [MathAtom] = []
            var separated = false // by an empty group, so that a script doesn't join the one before
            while true {
                skipSpaces()
                guard let character = next, !stops.contains(character) else { return atoms }
                if input[position...].starts(with: Array("\\right")), !(input.count > position + 6 && input[position + 6].isLetter) { return atoms }
                switch character {
                case "}": return atoms
                case "{":
                    position += 1
                    guard let inner = row(until: []), take("}") else { return nil }
                    atoms += inner
                    separated = inner.isEmpty
                case "^", "_":
                    position += 1
                    guard let content = argument() else { return nil }
                    guard attach(MathRow(content), isSup: character == "^", to: &atoms, separated: separated) else { return nil }
                    separated = false
                default:
                    guard let new = item() else { return nil }
                    atoms += new
                    separated = false
                }
            }
        }

        mutating func take(_ character: Character) -> Bool {
            guard next == character else { return false }
            position += 1
            return true
        }

        private func attach(_ row: MathRow, isSup: Bool, to atoms: inout [MathAtom], separated: Bool) -> Bool {
            if !separated, let last = atoms.last {
                if case .big(let latex, let glyph, let limits) = last.kind {
                    if !limits {
                        last.kind = .big(latex, glyph, limits: true)
                        last.setRows([MathRow(), MathRow()])
                    }
                    var rows = last.rows
                    guard rows[isSup ? 1 : 0].isEmpty else { return false }
                    rows[isSup ? 1 : 0] = row
                    last.setRows(rows)
                    return true
                }
                if case .script(let sub, let sup) = last.kind {
                    if isSup ? sup : sub { return false }
                    last.setRows(isSup ? last.rows + [row] : [row] + last.rows)
                    last.kind = .script(sub: true, sup: true)
                    return true
                }
            }
            atoms.append(MathAtom(.script(sub: !isSup, sup: isSup), [row]))
            return true
        }

        /// A braced group or a single item.
        mutating func argument() -> [MathAtom]? {
            skipSpaces()
            guard let character = next, character != "}", character != "^", character != "_" else { return nil }
            if take("{") {
                guard let inner = row(until: []), take("}") else { return nil }
                return inner
            }
            return character == "\\" ? item() : single()
        }

        private mutating func single() -> [MathAtom]? {
            guard let character = next, let symbol = MathSymbols.character(character) else { return nil }
            position += 1
            return [MathAtom(.symbol(symbol))]
        }

        private mutating func name() -> String? {
            guard take("\\"), let first = next else { return nil }
            position += 1
            var name = String(first)
            if first.isASCII && first.isLetter {
                while let letter = next, letter.isASCII, letter.isLetter {
                    name.append(letter)
                    position += 1
                }
            }
            return name
        }

        private mutating func delimiter() -> String? {
            skipSpaces()
            guard let character = next else { return nil }
            if character == "\\" {
                guard let name = name() else { return nil }
                return ["{": "{", "}": "}", "|": "‖", "langle": "⟨", "rangle": "⟩", "lvert": "|", "rvert": "|"][name]
            }
            position += 1
            return ["(": "(", ")": ")", "[": "[", "]": "]", "|": "|", ".": ""][character]
        }

        /// Whether a bracket opened here is closed again within the same braces.
        private func closes() -> Bool {
            var brackets = 0, braces = 0
            for character in input[position...] {
                switch character {
                case "(", "[": brackets += 1
                case ")", "]":
                    brackets -= 1
                    if brackets == 0 { return braces == 0 }
                case "{": braces += 1
                case "}":
                    braces -= 1
                    if braces < 0 { return false }
                default: break
                }
            }
            return false
        }

        private mutating func item() -> [MathAtom]? {
            guard let character = next else { return nil }
            if character == "(" || character == "[", closes() {
                let start = position
                position += 1
                if let inner = row(until: [")", "]"]), let close = next, close == ")" || close == "]" {
                    position += 1
                    return [MathAtom(.fence(String(character), String(close)), [MathRow(inner)])]
                }
                position = start
                return single()
            }
            guard character == "\\" else { return single() }
            guard let name = name() else { return nil }
            func rows(_ count: Int) -> [MathRow]? {
                var rows: [MathRow] = []
                for _ in 0..<count {
                    guard let content = argument() else { return nil }
                    rows.append(MathRow(content))
                }
                return rows
            }
            switch name {
            case "square": return []
            case "frac", "dfrac", "tfrac": return rows(2).map { [MathAtom(.fraction, $0)] }
            case "binom": return rows(2).map { [MathAtom(.binomial, $0)] }
            case "sqrt":
                skipSpaces()
                if take("[") {
                    guard let index = row(until: ["]"]), take("]"), let radicand = rows(1) else { return nil }
                    return [MathAtom(.root(indexed: true), [MathRow(index)] + radicand)]
                }
                return rows(1).map { [MathAtom(.root(indexed: false), $0)] }
            case "left":
                guard let open = delimiter(), let inner = row(until: []), next == "\\", self.name() == "right",
                      let close = delimiter() else { return nil }
                return [MathAtom(.fence(open, close), [MathRow(inner)])]
            case "{":
                guard let inner = braceContents() else { return nil }
                return [MathAtom(.fence("{", "}"), [MathRow(inner)])]
            case "text", "mathrm", "operatorname":
                skipSpaces()
                guard take("{") else { return nil }
                var text = ""
                while let character = next, character != "}" {
                    if character == "\\" || character == "{" { return nil }
                    text.append(character)
                    position += 1
                }
                guard take("}") else { return nil }
                return [MathAtom(.symbol(MathSymbol(latex: "\\\(name){\(text)}", glyph: text, role: name == "operatorname" ? .function : .ordinary)))]
            default:
                if let glyph = MathSymbols.big[name] { return [MathAtom(.big("\\" + name, glyph, limits: false))] }
                if MathSymbols.accents.contains(name) { return rows(1).map { [MathAtom(.accent(name), $0)] } }
                return MathSymbols.table[name].map { [MathAtom(.symbol($0))] }
            }
        }

        /// Contents of "\{ … \}", up to the matching close.
        private mutating func braceContents() -> [MathAtom]? {
            var level = 1, end = position
            while end + 1 < input.count {
                if input[end] == "\\" {
                    if input[end + 1] == "{" { level += 1 }
                    if input[end + 1] == "}" { level -= 1 }
                    if level == 0 { break }
                    end += 1
                }
                end += 1
            }
            guard level == 0 else { return nil }
            var inner = Parser(Array(input[position..<end]))
            inner.depth = depth
            guard let atoms = inner.row(until: []), inner.position == inner.input.count else { return nil }
            position = end + 2
            return atoms
        }
    }
}

// MARK: - Editing

/// Cursor, selection and typing rules, modelled on MathQuill.
final class MathEditor {
    enum Exit { case left, right }
    private(set) var root: MathRow
    private(set) var row: MathRow
    private(set) var index: Int
    /// The other end of the selection, in the same row.
    private(set) var anchor: Int?

    init(_ root: MathRow, atStart: Bool = false) {
        self.root = root
        row = root
        index = atStart ? 0 : root.atoms.count
    }

    var latex: String { MathLatex.string(root) }
    var selection: Range<Int>? { anchor.flatMap { $0 == index ? nil : min($0, index)..<max($0, index) } }
    var selectedLatex: String? { selection.map { MathLatex.string(row, in: $0) } }

    func place(_ row: MathRow, _ index: Int, selecting: Bool = false) {
        if selecting, row === self.row { anchor = anchor ?? self.index } else { anchor = nil }
        self.row = row
        self.index = min(max(index, 0), row.atoms.count)
    }

    func selectAll() {
        finishCommand()
        row = root
        anchor = 0
        index = root.atoms.count
    }

    private var left: MathAtom? { index > 0 ? row.atoms[index - 1] : nil }

    private func insert(_ atom: MathAtom) {
        deleteSelection()
        row.replace(index..<index, with: [atom])
        index += 1
    }

    /// Inserts a structure, putting any selection inside `target`, and moves into the first empty part.
    private func insertStructure(_ atom: MathAtom, filling target: MathRow) {
        if let selection {
            let content = row.take(selection)
            index = selection.lowerBound
            anchor = nil
            target.replace(0..<0, with: content)
        }
        row.replace(index..<index, with: [atom])
        let destination = atom.rows.first { $0.isEmpty } ?? target
        place(destination, destination.atoms.count)
    }

    @discardableResult
    func deleteSelection() -> Bool {
        guard let selection else {
            anchor = nil
            return false
        }
        _ = row.take(selection)
        index = selection.lowerBound
        anchor = nil
        return true
    }

    func insert(latex: String) -> Bool {
        finishCommand()
        guard let parsed = MathLatex.parse(latex) else { return false }
        deleteSelection()
        let atoms = parsed.take(0..<parsed.atoms.count)
        row.replace(index..<index, with: atoms)
        index += atoms.count
        return true
    }

    // MARK: Typing

    func type(_ character: Character) {
        if case .command(let buffer)? = left?.kind, anchor == nil {
            if character.isASCII && character.isLetter {
                left!.kind = .command(buffer + String(character))
                return
            }
            if buffer.isEmpty && character != " " {
                _ = row.take(index - 1..<index)
                index -= 1
                if character == "{" || character == "}" || character == "|" { return typeSymbol(character) }
                if let symbol = MathSymbols.table[String(character)] { insert(MathAtom(.symbol(symbol))) }
                return
            }
            finishCommand()
            if character == " " { return }
        }
        typeSymbol(character)
    }

    private func typeSymbol(_ character: Character) {
        switch character {
        case "\\":
            insert(MathAtom(.command("")))
        case "/", "÷": typeFraction()
        case "^": typeScript(isSup: true)
        case "_": typeScript(isSup: false)
        case "(", "[", "{": open(String(character), ["(": ")", "[": "]", "{": "}"][String(character)]!)
        case ")", "]", "}": close(String(character))
        case "|":
            if selection == nil, case .fence("|", "|")? = row.owner?.kind { close("|") } else { open("|", "|") }
        case " ":
            // Space steps out of a finished part, as in "x^2 + 1".
            if row.owner != nil && !row.isEmpty { leave() }
        case "*": insert(MathSymbols.atom("cdot"))
        case "~": insert(MathSymbols.atom("sim"))
        case "%", "#", "&": insert(MathSymbols.atom(String(character)))
        default:
            guard let symbol = MathSymbols.character(character) else { return }
            if selection == nil, combine(character) { return }
            insert(MathAtom(.symbol(symbol)))
            if character.isASCII && character.isLetter { recogniseWord() }
        }
    }

    /// Turns pairs such as "<=" into one symbol, and "sin" + "h" into "sinh".
    private func combine(_ character: Character) -> Bool {
        guard let previous = left?.symbol else { return false }
        let pairs = ["<=": "le", ">=": "ge", "!=": "ne", "->": "to", "=>": "Rightarrow", "+-": "pm", "~=": "approx"]
        var name = pairs[previous.latex + String(character)]
        if previous.latex == "\\sim" && character == "=" { name = "approx" }
        if previous.role == .function, previous.latex.hasPrefix("\\"), !previous.latex.contains("{"),
           MathSymbols.functions.contains(previous.latex.dropFirst() + String(character)) {
            name = previous.latex.dropFirst() + String(character)
        }
        guard let name else { return false }
        _ = row.take(index - 1..<index)
        index -= 1
        insert(MathSymbols.atom(name))
        return true
    }

    private func recogniseWord() {
        var word = ""
        for atom in row.atoms[..<index].reversed() {
            guard word.count < 8, let symbol = atom.symbol, symbol.role == .variable, symbol.latex.count == 1,
                  symbol.latex.first!.isASCII else { break }
            word = symbol.latex + word
        }
        while word.count > 1 {
            if MathSymbols.automatic.contains(word) {
                _ = row.take(index - word.count..<index)
                index -= word.count
                return run(word)
            }
            word.removeFirst()
        }
    }

    private func run(_ typed: String) {
        let name = MathSymbols.aliases[typed] ?? typed
        let first = MathRow(), second = MathRow()
        switch name {
        case "frac": insertStructure(MathAtom(.fraction, [first, second]), filling: first)
        case "binom", "choose": insertStructure(MathAtom(.binomial, [first, second]), filling: first)
        case "sqrt": insertStructure(MathAtom(.root(indexed: false), [first]), filling: first)
        case "nthroot", "root": insertStructure(MathAtom(.root(indexed: true), [first, second]), filling: second)
        case "text": insert(MathAtom(.symbol(MathSymbols.text(" "))))
        default:
            if let glyph = MathSymbols.big[name] {
                deleteSelection()
                insertStructure(MathAtom(.big("\\" + name, glyph, limits: true), [first, second]), filling: first)
            } else if MathSymbols.accents.contains(name) {
                insertStructure(MathAtom(.accent(name), [first]), filling: first)
            } else if let symbol = MathSymbols.table[name] {
                insert(MathAtom(.symbol(symbol)))
            } else {
                insert(MathAtom(.symbol(MathSymbols.text(typed)))) // like MathQuill, unknown commands become text
            }
        }
    }

    /// Resolves a \command being typed. Returns whether there was one.
    @discardableResult
    func finishCommand() -> Bool {
        guard let position = row.atoms.firstIndex(where: { if case .command = $0.kind { return true } else { return false } }),
              case .command(let name) = row.atoms[position].kind else { return false }
        _ = row.take(position..<position + 1)
        if index > position { index -= 1 }
        anchor = nil
        if !name.isEmpty {
            index = position
            run(name)
        }
        return true
    }

    private func typeFraction() {
        let top = MathRow(), bottom = MathRow()
        if selection == nil {
            var start = index
            while start > 0 {
                let atom = row.atoms[start - 1]
                if let role = atom.symbol?.role, [.binary, .relation, .punctuation, .space].contains(role) { break }
                if case .big = atom.kind { break }
                start -= 1
            }
            top.replace(0..<0, with: row.take(start..<index))
            index = start
        }
        insertStructure(MathAtom(.fraction, [top, bottom]), filling: top)
    }

    private func typeScript(isSup: Bool) {
        // With the cursor between a letter and its script, that script is the one meant.
        if selection == nil, index < row.atoms.count, case .script = row.atoms[index].kind {
            let right = row.atoms[index]
            if let existing = isSup ? right.sup() : right.sub() { return place(existing, 0) }
            let new = MathRow()
            right.setRows(isSup ? right.rows + [new] : [new] + right.rows)
            right.kind = .script(sub: true, sup: true)
            return place(new, 0)
        }
        if selection == nil, let left {
            if let existing = isSup ? left.sup() : left.sub() { return place(existing, existing.atoms.count) }
            if case .script = left.kind {
                let new = MathRow()
                left.setRows(isSup ? left.rows + [new] : [new] + left.rows)
                left.kind = .script(sub: true, sup: true)
                return place(new, 0)
            }
            if case .big(let latex, let glyph, limits: false) = left.kind {
                left.kind = .big(latex, glyph, limits: true)
                left.setRows([MathRow(), MathRow()])
                return place(left.rows[isSup ? 1 : 0], 0)
            }
        }
        let content = MathRow()
        insertStructure(MathAtom(.script(sub: !isSup, sup: isSup), [content]), filling: content)
    }

    /// Opens brackets around the selection, or around everything up to the end of the row.
    private func open(_ open: String, _ close: String) {
        let hadSelection = selection != nil
        if !hadSelection { anchor = row.atoms.count }
        let content = MathRow()
        let atom = MathAtom(.fence(open, close), [content])
        insertStructure(atom, filling: content)
        if hadSelection { leave() } else { place(content, 0) }
    }

    /// Closes the nearest open bracket here; anything after the cursor moves outside it.
    private func close(_ mark: String) {
        guard let owner = row.owner, case .fence(let open, _) = owner.kind, let outer = owner.row else {
            if mark != "|", mark != "}" { insert(MathAtom(.symbol(MathSymbol(latex: mark, glyph: mark, role: .ordinary)))) }
            return
        }
        deleteSelection()
        owner.kind = .fence(open, mark)
        let rest = row.take(index..<row.atoms.count)
        let position = outer.atoms.firstIndex { $0 === owner }! + 1
        outer.replace(position..<position, with: rest)
        place(outer, position)
    }

    // MARK: Moving

    /// Puts the cursor just after (or before) the structure it is in.
    private func leave(before: Bool = false) {
        guard let owner = row.owner, let outer = owner.row, let position = outer.atoms.firstIndex(where: { $0 === owner }) else { return }
        place(outer, before ? position : position + 1)
    }

    func moveRight(selecting: Bool = false) -> Exit? {
        if finishCommand() { return nil }
        if selecting {
            place(row, index + 1, selecting: true)
        } else if let selection {
            place(row, selection.upperBound)
        } else if index < row.atoms.count {
            if let inner = row.atoms[index].rows.first { place(inner, 0) } else { place(row, index + 1) }
        } else if let owner = row.owner {
            let position = owner.rows.firstIndex { $0 === row }!
            if position + 1 < owner.rows.count { place(owner.rows[position + 1], 0) } else { leave() }
        } else {
            return .right
        }
        return nil
    }

    func moveLeft(selecting: Bool = false) -> Exit? {
        if finishCommand() { return nil }
        if selecting {
            place(row, index - 1, selecting: true)
        } else if let selection {
            place(row, selection.lowerBound)
        } else if index > 0 {
            if let inner = row.atoms[index - 1].rows.last { place(inner, inner.atoms.count) } else { place(row, index - 1) }
        } else if let owner = row.owner {
            let position = owner.rows.firstIndex { $0 === row }!
            if position > 0 { place(owner.rows[position - 1], owner.rows[position - 1].atoms.count) } else { leave(before: true) }
        } else {
            return .left
        }
        return nil
    }

    /// Moves between numerator and denominator, or into a neighbouring exponent or subscript. Returns whether it moved.
    func moveVertically(up: Bool) -> Bool {
        finishCommand()
        func target(_ atom: MathAtom) -> MathRow? { up ? atom.upper : atom.lower }
        if index < row.atoms.count, let inner = target(row.atoms[index]) {
            place(inner, 0)
            return true
        }
        if let left, let inner = target(left) {
            place(inner, inner.atoms.count)
            return true
        }
        var current = row
        while let owner = current.owner, let outer = owner.row {
            if let other = target(owner), other !== current {
                place(other, other.atoms.count)
                return true
            }
            current = outer
        }
        return false
    }

    /// Tab: on to the next part of this structure, then out of it.
    func moveToNextPart(backwards: Bool) -> Exit? {
        if finishCommand() { return nil }
        guard row.owner != nil else { return backwards ? .left : .right }
        place(row, backwards ? 0 : row.atoms.count)
        return backwards ? moveLeft() : moveRight()
    }

    // MARK: Deleting

    /// Returns false if there was nothing left to delete.
    func deleteBackward() -> Bool {
        if deleteSelection() { return true }
        if let left {
            if case .command(let buffer) = left.kind, !buffer.isEmpty {
                left.kind = .command(String(buffer.dropLast()))
            } else if left.rows.allSatisfy(\.isEmpty) {
                _ = row.take(index - 1..<index)
                index -= 1
            } else {
                place(left.rows.last!, left.rows.last!.atoms.count)
            }
            return true
        }
        guard let owner = row.owner, let outer = owner.row else { return !root.isEmpty }
        let position = outer.atoms.firstIndex { $0 === owner }!
        if case .script(sub: true, sup: true) = owner.kind, row.isEmpty {
            // Only the empty half goes.
            let wasSub = owner.rows[0] === row
            owner.setRows([owner.rows[wasSub ? 1 : 0]])
            owner.kind = .script(sub: !wasSub, sup: wasSub)
            place(outer, position + 1)
            return true
        }
        // At the start of a part, the structure dissolves and its contents stay.
        var contents: [MathAtom] = [], cursor = position
        for part in owner.rows {
            if part === row { cursor = position + contents.count }
            contents += part.take(0..<part.atoms.count)
        }
        outer.replace(position..<position + 1, with: contents)
        place(outer, cursor)
        return true
    }

    func deleteForward() {
        finishCommand()
        if deleteSelection() || index >= row.atoms.count { return }
        let atom = row.atoms[index]
        if atom.rows.allSatisfy(\.isEmpty) { _ = row.take(index..<index + 1) } else { place(atom.rows[0], 0) }
    }

    func deleteToStart() {
        finishCommand()
        if deleteSelection() { return }
        _ = row.take(0..<index)
        index = 0
    }
}

extension MathLatex {
    static func string(_ row: MathRow, in range: Range<Int>) -> String {
        let parts = Array(row.atoms[range])
        let copy = MathRow()
        copy.replace(0..<0, with: parts)
        defer { for part in parts { part.row = row } } // the atoms still belong to their own row
        return string(copy)
    }
}
