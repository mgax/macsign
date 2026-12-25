import Foundation

enum DER {
    static func tlv(_ tag: UInt8, _ parts: [UInt8]...) -> [UInt8] {
        let content = parts.flatMap { $0 }
        var length: [UInt8] = []
        if content.count < 128 {
            length = [UInt8(content.count)]
        } else {
            var n = content.count
            while n > 0 {
                length.insert(UInt8(n & 255), at: 0)
                n >>= 8
            }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return [tag] + length + content
    }

    static func sequence(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func octets(_ bytes: [UInt8]) -> [UInt8] { tlv(0x04, bytes) }
    static func integer(_ value: UInt8) -> [UInt8] { tlv(0x02, [value]) }
    static let null: [UInt8] = [0x05, 0x00]

    /// DER requires the members of a SET OF to be sorted by their encoding.
    static func setOf(_ items: [[UInt8]]) -> [UInt8] {
        tlv(0x31, items.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 })
    }

    static func oid(_ text: String) -> [UInt8] {
        let arcs = text.split(separator: ".").map { Int($0)! }
        var out: [UInt8] = []
        for arc in [arcs[0] * 40 + arcs[1]] + arcs[2...] {
            var group = [UInt8(arc & 127)]
            var rest = arc >> 7
            while rest > 0 {
                group.insert(UInt8(rest & 127) | 128, at: 0)
                rest >>= 7
            }
            out += group
        }
        return tlv(0x06, out)
    }

    /// Splits DER data into its top-level elements.
    static func elements(_ data: ArraySlice<UInt8>) throws -> [(tag: UInt8, content: ArraySlice<UInt8>, raw: ArraySlice<UInt8>)] {
        let bad = PDFError.unsupported("The certificate can't be read.")
        var result: [(tag: UInt8, content: ArraySlice<UInt8>, raw: ArraySlice<UInt8>)] = []
        var pos = data.startIndex
        while pos < data.endIndex {
            let start = pos
            guard pos + 2 <= data.endIndex else { throw bad }
            let tag = data[pos]
            var length = Int(data[pos + 1])
            pos += 2
            if length >= 128 {
                let count = length - 128
                guard (1...4).contains(count), pos + count <= data.endIndex else { throw bad }
                length = data[pos..<pos + count].reduce(0) { $0 << 8 | Int($1) }
                pos += count
            }
            guard pos + length <= data.endIndex else { throw bad }
            result.append((tag, data[pos..<pos + length], data[start..<pos + length]))
            pos += length
        }
        return result
    }
}
