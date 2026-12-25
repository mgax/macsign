import AppKit
import Foundation
import Security
import XCTest

@testable import SigningCore

final class SigningTests: XCTestCase {
    static let signer = try! makeSigner(name: "POPESCU ȘTEFAN")
    let date = Date(timeIntervalSince1970: 1_798_014_384)
    let bucharest = TimeZone(identifier: "Europe/Bucharest")!

    /// A self-signed certificate with a throwaway software key.
    static func makeSigner(name: String) throws -> Signer {
        let key = SecKeyCreateRandomKey(
            [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
        let publicKey = [UInt8](SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data)
        let algorithm = DER.sequence(DER.oid("1.2.840.113549.1.1.11"), DER.null)
        let subject = DER.sequence(
            DER.setOf([DER.sequence(DER.oid("2.5.4.3"), DER.tlv(0x0C, Array(name.utf8)))]))
        let tbs = DER.sequence(
            DER.tlv(0xA0, DER.integer(2)), DER.integer(1), algorithm, subject,
            DER.sequence(DER.tlv(0x17, Array("250101000000Z".utf8)), DER.tlv(0x17, Array("450101000000Z".utf8))),
            subject,
            DER.sequence(
                DER.sequence(DER.oid("1.2.840.113549.1.1.1"), DER.null), DER.tlv(0x03, [0] + publicKey)))
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(tbs) as CFData, nil)!
        let der = DER.sequence(tbs, algorithm, DER.tlv(0x03, [0] + [UInt8](signature as Data)))
        return Signer(certificate: SecCertificateCreateWithData(nil, Data(der) as CFData)!, privateKey: key)
    }

    func makePDF(rotation: Int = 0, catalogExtra: String = "", trailerExtra: String = "") -> Data {
        let objects = [
            "<</Type/Catalog/Pages 2 0 R\(catalogExtra)>>",
            "<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 595 842]/Rotate \(rotation)>>",
            "<</Type/Page/Parent 2 0 R/Resources<<>>>>",
        ]
        var text = "%PDF-1.4\n"
        var xref = "xref\n0 4\n0000000000 65535 f\r\n"
        for (i, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n\r\n", text.utf8.count)
            text += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += xref + "trailer\n<</Size 4/Root 1 0 R\(trailerExtra)>>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }

    func sign(_ data: Data, page: Int = 0, at origin: CGPoint = CGPoint(x: 328, y: 60)) throws -> Data {
        try signPDF(
            data, signer: Self.signer, placement: StampPlacement(pageIndex: page, origin: origin),
            date: date, timeZone: bucharest)
    }

    /// Checks every signature with macOS's own CMS decoder.
    func assertSignaturesValid(_ data: Data, count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let pdf = try PDFFile(data)
        let form = try pdf.resolve(try pdf.catalog()["AcroForm"]).dictValue
        let fields = try pdf.resolve(form?["Fields"]).arrayValue ?? []
        XCTAssertEqual(fields.count, count, file: file, line: line)
        for field in fields {
            let signature = try pdf.resolve(try pdf.resolve(field).dictValue?["V"]).dictValue
            let r = try XCTUnwrap(signature?["ByteRange"]?.arrayValue?.compactMap(\.intValue))
            guard case .string(let contents)? = signature?["Contents"] else { return XCTFail("no contents") }
            var decoder: CMSDecoder?
            CMSDecoderCreate(&decoder)
            let cms = Data(try XCTUnwrap(DER.elements(contents[...].prefix(derLength(contents))).first).raw)
            XCTAssertEqual(CMSDecoderUpdateMessage(decoder!, [UInt8](cms), cms.count), errSecSuccess)
            CMSDecoderSetDetachedContent(decoder!, (data[r[0]..<r[0] + r[1]] + data[r[2]..<r[2] + r[3]]) as CFData)
            XCTAssertEqual(CMSDecoderFinalizeMessage(decoder!), errSecSuccess)
            var status = CMSSignerStatus.unsigned
            CMSDecoderCopySignerStatus(decoder!, 0, SecPolicyCreateBasicX509(), false, &status, nil, nil)
            XCTAssertEqual(status, .valid, file: file, line: line)
        }
    }

    /// Total length of the DER element that starts the zero-padded /Contents.
    func derLength(_ bytes: [UInt8]) -> Int {
        let count = Int(bytes[1]) - 128
        return 2 + count + bytes[2..<2 + count].reduce(0) { $0 << 8 | Int($1) }
    }

    func testSigningTwiceKeepsTheFirstSignature() throws {
        let original = makePDF()
        let once = try sign(original)
        let twice = try sign(once, at: CGPoint(x: 50, y: 400))
        XCTAssertTrue(once.starts(with: original))
        XCTAssertTrue(twice.starts(with: once))
        try assertSignaturesValid(twice, count: 2)
        XCTAssertEqual(CGPDFDocument(CGDataProvider(data: twice as CFData)!)?.numberOfPages, 1)
    }

    func testTamperingIsDetected() throws {
        var signed = try sign(makePDF())
        signed[7] = UInt8(ascii: "7")  // the version in the header
        XCTExpectFailure { try? assertSignaturesValid(signed, count: 1) }
    }

    func testXrefStreamFixture() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/xref-stream", withExtension: "pdf"))
        let once = try sign(try Data(contentsOf: url), page: 1)
        XCTAssertTrue(try PDFFile(once).usesXrefStream)
        try assertSignaturesValid(try sign(once), count: 2)
    }

    func testStampIsUprightOnRotatedPages() throws {
        let origin = CGPoint(x: 100, y: 50)
        for rotation in [0, 90, 180, 270] {
            var signed = try sign(makePDF(rotation: rotation), at: origin)
            // PDFKit doesn't draw signature fields on rotated pages, so make it a text field.
            signed.replaceSubrange(try XCTUnwrap(signed.range(of: Data("/FT /Sig".utf8))), with: Data("/FT /Tx ".utf8))
            let size = rotation % 180 == 0 ? CGSize(width: 595, height: 842) : CGSize(width: 842, height: 595)
            let ink = try inkBounds(signed, size: size)
            // Both lines start at the left margin; the date is the wider one.
            XCTAssertEqual(ink.minX, origin.x + 7, accuracy: 3, "rotation \(rotation)")
            XCTAssertEqual(ink.minY, origin.y + 6, accuracy: 4, "rotation \(rotation)")
            XCTAssertGreaterThan(ink.width, 170, "rotation \(rotation)")
            XCTAssertLessThan(ink.height, 35, "rotation \(rotation)")
        }
    }

    /// Renders the widget's appearance as a viewer would, and finds the dark pixels.
    func inkBounds(_ data: Data, size: CGSize) throws -> CGRect {
        let page = try XCTUnwrap(PDFKitPage.load(data))
        let (w, h) = (Int(size.width), Int(size.height))
        var pixels = [UInt8](repeating: 255, count: w * h)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            let image = page.thumbnail(of: size, for: .cropBox)
            context.draw(
                image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(origin: .zero, size: size))
        }
        var bounds = CGRect.null
        for y in 0..<h {
            for x in 0..<w where pixels[y * w + x] < 128 {
                bounds = bounds.union(CGRect(x: x, y: h - 1 - y, width: 1, height: 1))
            }
        }
        return bounds
    }

    func testStampText() {
        let stamp = Stamp(name: "Popescu Ion", date: date, timeZone: bucharest)
        XCTAssertEqual(stamp.lines, ["Popescu Ion", "23/12/2026 10:26:24 UTC+02"])
        XCTAssertEqual(stamp.size, CGSize(width: 206, height: 40))
        XCTAssertEqual(
            Stamp(name: "x", date: date, timeZone: TimeZone(identifier: "Asia/Kolkata")!).lines[1],
            "23/12/2026 13:56:24 UTC+05:30")
        XCTAssertEqual(Self.signer.displayName, "Popescu Ștefan")
    }

    func testUnsupportedFilesAreRefused() {
        XCTAssertThrowsError(try checkSignable(Data("hello".utf8)))
        XCTAssertThrowsError(try checkSignable(makePDF(trailerExtra: "/Encrypt<<>>")))
        XCTAssertThrowsError(try checkSignable(makePDF(catalogExtra: "/AcroForm<</XFA[]>>")))
        XCTAssertThrowsError(
            try checkSignable(
                makePDF(catalogExtra: "/Perms<</DocMDP<</Reference[<</TransformParams<</P 1>>>>]>>>>")))
        XCTAssertNoThrow(try checkSignable(makePDF()))
    }

    /// MACSIGN_TEST_INPUT=in.pdf MACSIGN_TEST_OUTPUT=out.pdf swift test
    /// signs a real file with the throwaway key, for checking with other tools.
    func testExternalFile() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let input = environment["MACSIGN_TEST_INPUT"], let output = environment["MACSIGN_TEST_OUTPUT"] else {
            throw XCTSkip("MACSIGN_TEST_INPUT and MACSIGN_TEST_OUTPUT aren't set")
        }
        let signed = try sign(try Data(contentsOf: URL(fileURLWithPath: input)), at: CGPoint(x: 60, y: 60))
        try signed.write(to: URL(fileURLWithPath: output))
    }
}
