import Foundation

public enum PDFError: LocalizedError, Equatable {
    case malformed(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let what): return "This PDF can't be read: \(what)."
        case .unsupported(let what): return what
        }
    }
}

struct PDFRef: Hashable {
    var number: Int
    var generation: Int
}

/// Dictionary that keeps key order. Keys are raw name tokens, without the slash.
struct PDFDict {
    private(set) var entries: [(key: String, value: PDFObject)] = []

    subscript(key: String) -> PDFObject? {
        get { entries.first { $0.key == key }?.value }
        set {
            let index = entries.firstIndex { $0.key == key }
            switch (index, newValue) {
            case (let i?, let value?): entries[i].value = value
            case (let i?, nil): entries.remove(at: i)
            case (nil, let value?): entries.append((key, value))
            case (nil, nil): break
            }
        }
    }
}

/// Numbers and names keep their source spelling, so rewriting an object doesn't alter them.
indirect enum PDFObject {
    case null
    case bool(Bool)
    case number(String)
    case name(String)
    case string([UInt8])
    case array([PDFObject])
    case dict(PDFDict)
    case stream(PDFDict, dataOffset: Int)
    case ref(PDFRef)

    static func int(_ value: Int) -> PDFObject { .number(String(value)) }

    static func real(_ value: Double) -> PDFObject {
        .number(String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value))
    }

    var intValue: Int? {
        guard case .number(let s) = self else { return nil }
        return Int(s)
    }

    var doubleValue: Double? {
        guard case .number(let s) = self else { return nil }
        return Double(s)
    }

    var nameValue: String? {
        guard case .name(let s) = self else { return nil }
        return s
    }

    var arrayValue: [PDFObject]? {
        guard case .array(let a) = self else { return nil }
        return a
    }

    var dictValue: PDFDict? {
        switch self {
        case .dict(let d), .stream(let d, _): return d
        default: return nil
        }
    }

    var refValue: PDFRef? {
        guard case .ref(let r) = self else { return nil }
        return r
    }

    /// Streams are never re-serialized; only their dictionaries would be written here.
    var serialized: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let s): return s
        case .name(let s): return "/" + s
        case .string(let bytes): return "<" + hexString(bytes) + ">"
        case .array(let items): return "[" + items.map(\.serialized).joined(separator: " ") + "]"
        case .dict(let d), .stream(let d, _):
            return "<<" + d.entries.map { "/\($0.key) \($0.value.serialized)" }.joined(separator: "\n") + ">>"
        case .ref(let r): return "\(r.number) \(r.generation) R"
        }
    }
}

func hexString<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    let digits = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    for b in bytes {
        out.append(digits[Int(b >> 4)])
        out.append(digits[Int(b & 15)])
    }
    return String(decoding: out, as: UTF8.self)
}
