import Compression
import CoreGraphics
import Foundation

struct PDFPageInfo {
    var ref: PDFRef
    var dict: PDFDict
    var cropBox: CGRect
    /// Clockwise display rotation: 0, 90, 180 or 270.
    var rotation: Int
}

/// Reads just enough of a PDF's structure to append an incremental update to it.
final class PDFFile {
    enum Entry {
        case free
        case offset(Int, generation: Int)
        case compressed(container: Int, index: Int)
    }

    let bytes: [UInt8]
    private(set) var entries: [Int: Entry] = [:]
    private(set) var trailer = PDFDict()
    private(set) var lastXrefOffset = 0
    private(set) var usesXrefStream = false
    private var objectStreams: [Int: [PDFObject]] = [:]

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.starts(with: "%PDF-".utf8) else {
            throw PDFError.malformed("it doesn't start with a PDF header")
        }
        try loadXrefs()
    }

    // MARK: Cross-reference data

    private func loadXrefs() throws {
        guard let marker = Data(bytes).range(of: Data("startxref".utf8), options: .backwards) else {
            throw PDFError.malformed("startxref is missing")
        }
        var parser = PDFParser(bytes, at: marker.upperBound)
        lastXrefOffset = try parser.integer()

        var pending = [lastXrefOffset]
        var seen = Set<Int>()
        while !pending.isEmpty {
            let offset = pending.removeFirst()
            guard seen.insert(offset).inserted else { continue }
            guard bytes.indices.contains(offset) else {
                throw PDFError.malformed("a cross-reference offset is out of range")
            }
            var parser = PDFParser(bytes, at: offset)
            let isTable = parser.accept("xref")
            let dict = isTable ? try readTable(&parser) : try readXrefStream(at: offset)
            if seen.count == 1 {
                trailer = dict
                usesXrefStream = !isTable
            }
            if let hybrid = dict["XRefStm"]?.intValue { pending.append(hybrid) }
            if let previous = dict["Prev"]?.intValue { pending.append(previous) }
        }
        guard trailer["Root"]?.refValue != nil, trailer["Size"]?.intValue != nil else {
            throw PDFError.malformed("the trailer is incomplete")
        }
    }

    /// Sections are read newest first, so the first entry seen for an object wins.
    private func add(_ number: Int, _ entry: Entry) {
        if entries[number] == nil { entries[number] = entry }
    }

    private func readTable(_ parser: inout PDFParser) throws -> PDFDict {
        while !parser.accept("trailer") {
            let first = try parser.integer()
            let count = try parser.integer()
            guard first >= 0, count >= 0, count <= bytes.count else {
                throw PDFError.malformed("bad cross-reference table")
            }
            for i in 0..<count {
                let offset = try parser.integer()
                let generation = try parser.integer()
                if parser.accept("n") {
                    add(first + i, .offset(offset, generation: generation))
                } else {
                    try parser.expect("f")
                    add(first + i, .free)
                }
            }
        }
        guard case .dict(let dict) = try parser.object() else {
            throw PDFError.malformed("bad trailer")
        }
        return dict
    }

    private func readXrefStream(at offset: Int) throws -> PDFDict {
        let (_, object) = try indirectObject(at: offset)
        guard case .stream(let dict, let dataOffset) = object, dict["Type"]?.nameValue == "XRef" else {
            throw PDFError.malformed("bad cross-reference stream")
        }
        let data = try decodedStream(dict, dataOffset: dataOffset)
        let widths = dict["W"]?.arrayValue?.compactMap(\.intValue) ?? []
        guard widths.count == 3, widths.allSatisfy({ (0...8).contains($0) }), let size = dict["Size"]?.intValue else {
            throw PDFError.malformed("bad cross-reference stream")
        }
        let index = dict["Index"]?.arrayValue?.compactMap(\.intValue) ?? [0, size]
        let rowLength = widths.reduce(0, +)
        guard rowLength > 0, index.count % 2 == 0 else {
            throw PDFError.malformed("bad cross-reference stream")
        }
        var pos = 0
        func field(_ width: Int, default fallback: Int) -> Int {
            if width == 0 { return fallback }
            defer { pos += width }
            return data[pos..<pos + width].reduce(0) { ($0 & (Int.max >> 8)) << 8 | Int($1) }
        }
        for section in stride(from: 0, to: index.count, by: 2) {
            var number = index[section]
            var remaining = index[section + 1]
            while remaining > 0, pos + rowLength <= data.count {
                let type = field(widths[0], default: 1)
                let second = field(widths[1], default: 0)
                let third = field(widths[2], default: 0)
                switch type {
                case 0: add(number, .free)
                case 1: add(number, .offset(second, generation: third))
                case 2: add(number, .compressed(container: second, index: third))
                default: break
                }
                number += 1
                remaining -= 1
            }
        }
        return dict
    }

    // MARK: Objects

    private func indirectObject(at offset: Int) throws -> (PDFRef, PDFObject) {
        guard bytes.indices.contains(offset) else {
            throw PDFError.malformed("an object offset is out of range")
        }
        var parser = PDFParser(bytes, at: offset)
        let number = try parser.integer()
        let generation = try parser.integer()
        try parser.expect("obj")
        var object = try parser.object()
        if case .dict(let dict) = object, parser.accept("stream") {
            if parser.peek == 0x0D { parser.pos += 1 }
            if parser.peek == 0x0A { parser.pos += 1 }
            object = .stream(dict, dataOffset: parser.pos)
        }
        return (PDFRef(number: number, generation: generation), object)
    }

    func object(_ ref: PDFRef) throws -> PDFObject {
        switch entries[ref.number] {
        case nil, .free: return .null
        case .offset(let offset, _):
            let (found, object) = try indirectObject(at: offset)
            guard found.number == ref.number else {
                throw PDFError.malformed("the cross-reference table is damaged")
            }
            return object
        case .compressed(let container, let index):
            let objects = try objectStream(container)
            guard objects.indices.contains(index) else {
                throw PDFError.malformed("bad object stream")
            }
            return objects[index]
        }
    }

    func resolve(_ object: PDFObject?) throws -> PDFObject {
        var current = object ?? .null
        for _ in 0..<32 {
            guard case .ref(let ref) = current else { return current }
            current = try self.object(ref)
        }
        throw PDFError.malformed("circular reference")
    }

    private func objectStream(_ number: Int) throws -> [PDFObject] {
        if let cached = objectStreams[number] { return cached }
        guard case .offset(let offset, _)? = entries[number],
            case .stream(let dict, let dataOffset) = try indirectObject(at: offset).1,
            let count = dict["N"]?.intValue, let first = dict["First"]?.intValue, count >= 0, first >= 0
        else { throw PDFError.malformed("bad object stream") }
        let data = try decodedStream(dict, dataOffset: dataOffset)
        var header = PDFParser(data)
        var objects: [PDFObject] = []
        for _ in 0..<count {
            _ = try header.integer()
            var body = PDFParser(data, at: first + (try header.integer()))
            objects.append(try body.object())
        }
        objectStreams[number] = objects
        return objects
    }

    private func decodedStream(_ dict: PDFDict, dataOffset: Int) throws -> [UInt8] {
        guard let length = try resolve(dict["Length"]).intValue, length >= 0, dataOffset + length <= bytes.count else {
            throw PDFError.malformed("bad stream length")
        }
        let raw = Array(bytes[dataOffset..<dataOffset + length])
        var filter = try resolve(dict["Filter"])
        var params = try resolve(dict["DecodeParms"])
        if case .array(let filters) = filter {
            guard filters.count <= 1 else { throw PDFError.unsupported("This PDF uses an unsupported stream filter.") }
            filter = try resolve(filters.first)
            params = try resolve(params.arrayValue?.first ?? params)
        }
        if case .null = filter { return raw }
        guard filter.nameValue == "FlateDecode" else {
            throw PDFError.unsupported("This PDF uses an unsupported stream filter.")
        }
        let inflated = try inflate(raw)
        let predictor = params.dictValue?["Predictor"]?.intValue ?? 1
        if predictor == 1 { return inflated }
        guard predictor >= 10 else { throw PDFError.unsupported("This PDF uses an unsupported stream filter.") }
        let columns = params.dictValue?["Columns"]?.intValue ?? 1
        guard (1...4096).contains(columns) else { throw PDFError.malformed("bad stream parameters") }
        return try undoPNGPredictor(inflated, columns: columns)
    }

    private func inflate(_ data: [UInt8]) throws -> [UInt8] {
        // COMPRESSION_ZLIB is raw deflate, so skip the two-byte zlib header.
        guard data.count > 2 else { throw PDFError.malformed("bad compressed stream") }
        var input = Data(data[2...])
        var output: [UInt8] = []
        let filter = try InputFilter(.decompress, using: .zlib) { (count: Int) -> Data? in
            let chunk = input.prefix(count)
            input = input.dropFirst(count)
            return chunk.isEmpty ? nil : Data(chunk)
        }
        while let chunk = try filter.readData(ofLength: 65536), !chunk.isEmpty { output += chunk }
        return output
    }

    private func undoPNGPredictor(_ data: [UInt8], columns: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var previous = [UInt8](repeating: 0, count: columns)
        for start in stride(from: 0, to: data.count - columns, by: columns + 1) {
            var row = Array(data[start + 1...start + columns])
            for i in 0..<columns {
                let left = i > 0 ? Int(row[i - 1]) : 0
                let up = Int(previous[i])
                let upLeft = i > 0 ? Int(previous[i - 1]) : 0
                let prediction: Int
                switch data[start] {
                case 0: prediction = 0
                case 1: prediction = left
                case 2: prediction = up
                case 3: prediction = (left + up) / 2
                case 4:
                    let p = left + up - upLeft
                    let (a, b, c) = (abs(p - left), abs(p - up), abs(p - upLeft))
                    prediction = a <= b && a <= c ? left : (b <= c ? up : upLeft)
                default: throw PDFError.malformed("bad stream predictor")
                }
                row[i] &+= UInt8(prediction)
            }
            out += row
            previous = row
        }
        return out
    }

    // MARK: Document

    var catalogRef: PDFRef { trailer["Root"]!.refValue! }

    func catalog() throws -> PDFDict {
        guard let dict = try object(catalogRef).dictValue else {
            throw PDFError.malformed("the catalog is missing")
        }
        return dict
    }

    func pages() throws -> [PDFPageInfo] {
        var result: [PDFPageInfo] = []
        var seen = Set<PDFRef>()

        func visit(_ object: PDFObject?, box: PDFObject?, crop: PDFObject?, rotate: PDFObject?) throws {
            guard let ref = object?.refValue, let dict = try self.object(ref).dictValue else {
                throw PDFError.malformed("bad page tree")
            }
            let box = dict["MediaBox"] ?? box
            let crop = dict["CropBox"] ?? crop
            let rotate = dict["Rotate"] ?? rotate
            if let kids = try resolve(dict["Kids"]).arrayValue {
                guard seen.insert(ref).inserted else { throw PDFError.malformed("circular page tree") }
                for kid in kids { try visit(kid, box: box, crop: crop, rotate: rotate) }
                return
            }
            let media = try rect(box) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
            var visible = try rect(crop)?.intersection(media) ?? media
            if visible.isEmpty { visible = media }
            let degrees = try resolve(rotate).intValue ?? 0
            result.append(PDFPageInfo(ref: ref, dict: dict, cropBox: visible, rotation: ((degrees % 360) + 360) % 360))
        }
        try visit(try catalog()["Pages"], box: nil, crop: nil, rotate: nil)
        return result
    }

    private func rect(_ object: PDFObject?) throws -> CGRect? {
        guard let items = try resolve(object).arrayValue else { return nil }
        let n = try items.compactMap { try resolve($0).doubleValue }
        guard n.count == 4 else { return nil }
        return CGRect(x: min(n[0], n[2]), y: min(n[1], n[3]), width: abs(n[2] - n[0]), height: abs(n[3] - n[1]))
    }
}
