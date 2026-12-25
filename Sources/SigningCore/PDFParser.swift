import Foundation

struct PDFParser {
    let bytes: [UInt8]
    var pos: Int

    init(_ bytes: [UInt8], at pos: Int = 0) {
        self.bytes = bytes
        self.pos = pos
    }

    static func isSpace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 || b == 0x0C || b == 0
    }

    static func isDelimiter(_ b: UInt8) -> Bool {
        "()<>[]{}/%".utf8.contains(b)
    }

    var peek: UInt8? { pos >= 0 && pos < bytes.count ? bytes[pos] : nil }

    mutating func skipSpace() {
        while let b = peek {
            if Self.isSpace(b) {
                pos += 1
            } else if b == UInt8(ascii: "%") {
                while let c = peek, c != 0x0A, c != 0x0D { pos += 1 }
            } else {
                return
            }
        }
    }

    func starts(with text: String) -> Bool {
        pos >= 0 && bytes[min(pos, bytes.count)...].starts(with: text.utf8)
    }

    mutating func accept(_ keyword: String) -> Bool {
        skipSpace()
        guard starts(with: keyword) else { return false }
        pos += keyword.utf8.count
        return true
    }

    mutating func expect(_ keyword: String) throws {
        guard accept(keyword) else {
            throw PDFError.malformed("expected “\(keyword)” at byte \(pos)")
        }
    }

    private mutating func token() -> String {
        let start = pos
        while let b = peek, !Self.isSpace(b), !Self.isDelimiter(b) { pos += 1 }
        return String(bytes[start..<pos].map { Character(UnicodeScalar($0)) })
    }

    mutating func integer() throws -> Int {
        skipSpace()
        guard let value = Int(token()) else {
            throw PDFError.malformed("expected a number at byte \(pos)")
        }
        return value
    }

    mutating func object(depth: Int = 0) throws -> PDFObject {
        guard depth < 100 else { throw PDFError.malformed("objects are nested too deeply") }
        skipSpace()
        guard let b = peek else { throw PDFError.malformed("unexpected end of file") }
        switch b {
        case UInt8(ascii: "/"):
            pos += 1
            return .name(token())
        case UInt8(ascii: "("):
            return .string(try literalString())
        case UInt8(ascii: "["):
            pos += 1
            var items: [PDFObject] = []
            while !accept("]") { items.append(try object(depth: depth + 1)) }
            return .array(items)
        case UInt8(ascii: "<"):
            if !starts(with: "<<") { return .string(try hexStringToken()) }
            pos += 2
            var dict = PDFDict()
            while !accept(">>") {
                guard case .name(let key) = try object(depth: depth + 1) else {
                    throw PDFError.malformed("bad dictionary key at byte \(pos)")
                }
                dict[key] = try object(depth: depth + 1)
            }
            return .dict(dict)
        default:
            let start = pos
            let word = token()
            switch word {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default: break
            }
            guard Double(word) != nil else {
                throw PDFError.malformed("unexpected data at byte \(start)")
            }
            // "12 0 R" is a reference; otherwise back up and return the number.
            if let number = Int(word), number >= 0 {
                let afterNumber = pos
                skipSpace()
                if let generation = Int(token()), generation >= 0 {
                    skipSpace()
                    if token() == "R" { return .ref(PDFRef(number: number, generation: generation)) }
                }
                pos = afterNumber
            }
            return .number(word)
        }
    }

    private mutating func literalString() throws -> [UInt8] {
        pos += 1
        var out: [UInt8] = []
        var depth = 1
        while let b = peek {
            pos += 1
            switch b {
            case UInt8(ascii: "("):
                depth += 1
                out.append(b)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return out }
                out.append(b)
            case UInt8(ascii: "\\"):
                guard let e = peek else { break }
                pos += 1
                switch e {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case 0x0A: break
                case 0x0D: if peek == 0x0A { pos += 1 }
                case 0x30...0x37:
                    var value = Int(e - 0x30)
                    for _ in 0..<2 {
                        guard let d = peek, (0x30...0x37).contains(d) else { break }
                        value = value * 8 + Int(d - 0x30)
                        pos += 1
                    }
                    out.append(UInt8(value & 255))
                default: out.append(e)
                }
            default: out.append(b)
            }
        }
        throw PDFError.malformed("unterminated string")
    }

    private mutating func hexStringToken() throws -> [UInt8] {
        pos += 1
        var nibbles: [UInt8] = []
        while let b = peek {
            pos += 1
            if b == UInt8(ascii: ">") {
                if nibbles.count % 2 == 1 { nibbles.append(0) }
                return stride(from: 0, to: nibbles.count, by: 2).map { nibbles[$0] << 4 | nibbles[$0 + 1] }
            }
            if Self.isSpace(b) { continue }
            guard let v = Character(UnicodeScalar(b)).hexDigitValue else {
                throw PDFError.malformed("bad hex string at byte \(pos)")
            }
            nibbles.append(UInt8(v))
        }
        throw PDFError.malformed("unterminated hex string")
    }
}
