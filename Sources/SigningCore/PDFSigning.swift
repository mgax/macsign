import CryptoKit
import Foundation

public struct StampPlacement {
    public var pageIndex: Int
    /// Bottom-left corner of the stamp, in points from the bottom-left of the page as displayed.
    public var origin: CGPoint

    public init(pageIndex: Int, origin: CGPoint) {
        self.pageIndex = pageIndex
        self.origin = origin
    }
}

/// Signs a PDF by appending an incremental update. The original bytes stay
/// untouched, so signatures already in the file remain valid.
public func signPDF(
    _ data: Data, signer: Signer, placement: StampPlacement, date: Date = Date(), timeZone: TimeZone = .current
) throws -> Data {
    let file = try PDFFile(data)
    try checkSignable(file)
    let pages = try file.pages()
    guard pages.indices.contains(placement.pageIndex) else {
        throw PDFError.malformed("page \(placement.pageIndex + 1) is missing")
    }
    let page = pages[placement.pageIndex]
    let stamp = Stamp(name: signer.displayName, date: date, timeZone: timeZone)

    var update = IncrementalUpdate(file: file)
    let appearanceRef = update.newRef()
    let signatureRef = update.newRef()
    let fieldRef = update.newRef()

    // Stamp
    let (rect, matrix) = stampGeometry(page: page, origin: placement.origin, size: stamp.size)
    let content = stamp.contentStream
    var appearance = PDFDict()
    appearance["Type"] = .name("XObject")
    appearance["Subtype"] = .name("Form")
    appearance["BBox"] = .array([.int(0), .int(0), .real(stamp.size.width), .real(stamp.size.height)])
    appearance["Matrix"] = .array(matrix.map { .real($0) })
    appearance["Resources"] = .dict(PDFDict())
    appearance["Length"] = .int(content.utf8.count)
    update.write(appearanceRef, PDFObject.dict(appearance).serialized + "\nstream\n" + content + "endstream")

    // Signature, with placeholders that are filled in below
    let contentsSize = 16384
    let rangePlaceholder = "[" + String(repeating: " ", count: 60) + "]"
    let utc = DateFormatter()
    utc.locale = Locale(identifier: "en_US_POSIX")
    utc.timeZone = TimeZone(identifier: "UTC")
    utc.dateFormat = "yyyyMMddHHmmss"
    let name = PDFObject.string([0xFE, 0xFF] + signer.displayName.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] })
    let beforeRange = "<</Type /Sig\n/Filter /Adobe.PPKLite\n/SubFilter /adbe.pkcs7.detached\n/ByteRange "
    let beforeContents =
        beforeRange + rangePlaceholder + "\n/M (D:\(utc.string(from: date))Z)\n/Name \(name.serialized)\n/Contents "
    let signatureStart = update.write(
        signatureRef, beforeContents + "<" + String(repeating: "0", count: contentsSize * 2) + ">>>")
    let rangeStart = signatureStart + beforeRange.utf8.count
    let contentsStart = signatureStart + beforeContents.utf8.count
    let contentsEnd = contentsStart + contentsSize * 2 + 2

    // Form field, which is also the widget showing the stamp
    var catalog = try file.catalog()
    var form = try file.resolve(catalog["AcroForm"]).dictValue ?? PDFDict()
    var fields = try file.resolve(form["Fields"]).arrayValue ?? []
    var appearances = PDFDict()
    appearances["N"] = .ref(appearanceRef)
    var field = PDFDict()
    field["Type"] = .name("Annot")
    field["Subtype"] = .name("Widget")
    field["FT"] = .name("Sig")
    field["T"] = .string(Array(try unusedFieldName(file, fields).utf8))
    field["F"] = .int(132)  // print, locked
    field["P"] = .ref(page.ref)
    field["Rect"] = .array([rect.minX, rect.minY, rect.maxX, rect.maxY].map { .real($0) })
    field["AP"] = .dict(appearances)
    field["V"] = .ref(signatureRef)
    update.write(fieldRef, .dict(field))

    fields.append(.ref(fieldRef))
    form["Fields"] = .array(fields)
    form["SigFlags"] = .int(3)  // signatures exist, append only
    if let formRef = catalog["AcroForm"]?.refValue {
        update.write(formRef, .dict(form))
    } else {
        catalog["AcroForm"] = .dict(form)
        update.write(file.catalogRef, .dict(catalog))
    }

    let annotations = (try file.resolve(page.dict["Annots"]).arrayValue ?? []) + [.ref(fieldRef)]
    if let annotationsRef = page.dict["Annots"]?.refValue {
        update.write(annotationsRef, .array(annotations))
    } else {
        var dict = page.dict
        dict["Annots"] = .array(annotations)
        update.write(page.ref, .dict(dict))
    }

    var output = update.finish()

    // Everything except the /Contents value is signed.
    let range = "[0 \(contentsStart) \(contentsEnd) \(output.count - contentsEnd)"
    let paddedRange = range + String(repeating: " ", count: rangePlaceholder.utf8.count - range.utf8.count - 1) + "]"
    output.replaceSubrange(rangeStart..<rangeStart + paddedRange.utf8.count, with: paddedRange.utf8)
    var hash = SHA256()
    hash.update(data: output[..<contentsStart])
    hash.update(data: output[contentsEnd...])
    let cms = try signer.cms(digest: Array(hash.finalize()))
    guard cms.count <= contentsSize else {
        throw PDFError.unsupported("The signature is too large to fit in the PDF.")
    }
    output.replaceSubrange(contentsStart + 1..<contentsStart + 1 + cms.count * 2, with: hexString(cms).utf8)
    return Data(output)
}

/// Throws if the PDF is of a kind that can't be signed. Useful when opening a file.
public func checkSignable(_ data: Data) throws {
    let file = try PDFFile(data)
    try checkSignable(file)
    _ = try file.pages()
}

private func checkSignable(_ file: PDFFile) throws {
    if file.trailer["Encrypt"] != nil {
        throw PDFError.unsupported("This PDF is encrypted or restricted, which isn't supported.")
    }
    let catalog = try file.catalog()
    if let form = try file.resolve(catalog["AcroForm"]).dictValue, form["XFA"] != nil {
        throw PDFError.unsupported("This PDF is an XFA form, which needs to be signed in Adobe Acrobat.")
    }
    // A certifying signature can forbid any later change, including signatures.
    if let permissions = try file.resolve(catalog["Perms"]).dictValue,
        let certification = try file.resolve(permissions["DocMDP"]).dictValue
    {
        for item in try file.resolve(certification["Reference"]).arrayValue ?? [] {
            let reference = try file.resolve(item).dictValue
            let params = try file.resolve(reference?["TransformParams"]).dictValue
            if try file.resolve(params?["P"]).intValue == 1 {
                throw PDFError.unsupported("This PDF is certified, and doesn't allow adding signatures.")
            }
        }
    }
}

private func unusedFieldName(_ file: PDFFile, _ fields: [PDFObject]) throws -> String {
    var used = Set<[UInt8]>()
    for field in fields {
        if case .string(let name) = try file.resolve(try file.resolve(field).dictValue?["T"]) { used.insert(name) }
    }
    // Names may be stored as UTF-16, so check both spellings.
    func isUsed(_ name: String) -> Bool {
        used.contains(Array(name.utf8)) || used.contains([0xFE, 0xFF] + name.utf8.flatMap { [0, $0] })
    }
    var number = 1
    while isUsed("Signature\(number)") { number += 1 }
    return "Signature\(number)"
}

/// Converts from the page as displayed to its own coordinates, keeping the stamp upright.
func stampGeometry(page: PDFPageInfo, origin: CGPoint, size: CGSize) -> (rect: CGRect, matrix: [CGFloat]) {
    let box = page.cropBox
    func convert(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        switch page.rotation {
        case 90: return CGPoint(x: box.maxX - y, y: box.minY + x)
        case 180: return CGPoint(x: box.maxX - x, y: box.maxY - y)
        case 270: return CGPoint(x: box.minX + y, y: box.maxY - x)
        default: return CGPoint(x: box.minX + x, y: box.minY + y)
        }
    }
    let a = convert(origin.x, origin.y)
    let b = convert(origin.x + size.width, origin.y + size.height)
    let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    // The translation moves the rotated box back to the origin.
    let matrix: [CGFloat]
    switch page.rotation {
    case 90: matrix = [0, 1, -1, 0, size.height, 0]
    case 180: matrix = [-1, 0, 0, -1, size.width, size.height]
    case 270: matrix = [0, -1, 1, 0, 0, size.width]
    default: matrix = [1, 0, 0, 1, 0, 0]
    }
    return (rect, matrix)
}

private struct IncrementalUpdate {
    let file: PDFFile
    private var output: [UInt8]
    private var offsets: [PDFRef: Int] = [:]
    private var nextNumber: Int

    init(file: PDFFile) {
        self.file = file
        output = file.bytes
        if output.last != 0x0A { output.append(0x0A) }
        nextNumber = max(file.trailer["Size"]!.intValue!, (file.entries.keys.max() ?? 0) + 1)
    }

    mutating func newRef() -> PDFRef {
        defer { nextNumber += 1 }
        return PDFRef(number: nextNumber, generation: 0)
    }

    mutating func write(_ ref: PDFRef, _ object: PDFObject) {
        write(ref, object.serialized)
    }

    /// Returns the offset at which the body starts. Names may hold raw Latin-1 bytes.
    @discardableResult
    mutating func write(_ ref: PDFRef, _ body: String) -> Int {
        offsets[ref] = output.count
        output += "\(ref.number) \(ref.generation) obj\n".utf8
        let start = output.count
        output += body.unicodeScalars.map { UInt8($0.value) }
        output += "\nendobj\n".utf8
        return start
    }

    /// Writes the cross-reference section in the same form as the file's last one.
    mutating func finish() -> [UInt8] {
        let xrefRef = file.usesXrefStream ? newRef() : nil
        let xrefOffset = output.count
        if let xrefRef { offsets[xrefRef] = xrefOffset }

        var trailer = PDFDict()
        trailer["Size"] = .int(nextNumber)
        trailer["Prev"] = .int(file.lastXrefOffset)
        trailer["Root"] = file.trailer["Root"]
        trailer["Info"] = file.trailer["Info"]
        if let id = (try? file.resolve(file.trailer["ID"]))?.arrayValue?.first {
            let unique = SHA256.hash(data: output + Array(UUID().uuidString.utf8)).prefix(16)
            trailer["ID"] = .array([id, .string(Array(unique))])
        }

        let sorted = offsets.sorted { $0.key.number < $1.key.number }
        if let xrefRef {
            var rows: [UInt8] = []
            for (ref, offset) in sorted {
                rows.append(1)
                rows += (0..<8).reversed().map { UInt8(offset >> ($0 * 8) & 255) }
                rows += [UInt8(ref.generation >> 8 & 255), UInt8(ref.generation & 255)]
            }
            trailer["Type"] = .name("XRef")
            trailer["W"] = .array([.int(1), .int(8), .int(2)])
            trailer["Index"] = .array(sorted.flatMap { [.int($0.key.number), .int(1)] })
            trailer["Length"] = .int(rows.count)
            output += "\(xrefRef.number) 0 obj\n\(PDFObject.dict(trailer).serialized)\nstream\n".utf8
            output += rows
            output += "\nendstream\nendobj\n".utf8
        } else {
            output += "xref\n".utf8
            for (ref, offset) in sorted {
                output += "\(ref.number) 1\n".utf8
                output += String(format: "%010d %05d n\r\n", offset, ref.generation).utf8
            }
            output += "trailer\n\(PDFObject.dict(trailer).serialized)\n".utf8
        }
        output += "startxref\n\(xrefOffset)\n%%EOF\n".utf8
        return output
    }
}
