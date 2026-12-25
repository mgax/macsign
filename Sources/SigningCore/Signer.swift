import CryptoKit
import Foundation
import Security

/// A certificate and its private key. The key may live on a smart card.
public struct Signer {
    public let certificate: SecCertificate
    public let privateKey: SecKey

    public init(certificate: SecCertificate, privateKey: SecKey) {
        self.certificate = certificate
        self.privateKey = privateKey
    }

    /// The certificate's common name in title case, as DigiSign's stamp shows it.
    public var displayName: String { Self.displayName(of: certificate) }

    public static func displayName(of certificate: SecCertificate) -> String {
        var name: CFString?
        SecCertificateCopyCommonName(certificate, &name)
        let text = (name as String?) ?? (SecCertificateCopySubjectSummary(certificate) as String?) ?? "Unknown"
        return text.capitalized
    }

    /// Detached CMS SignedData over a SHA-256 digest. Token keys prompt for the PIN here.
    func cms(digest: [UInt8]) throws -> [UInt8] {
        let certificateDER = [UInt8](SecCertificateCopyData(certificate) as Data)
        let sha256 = DER.sequence(DER.oid("2.16.840.1.101.3.4.2.1"), DER.null)
        let data = DER.oid("1.2.840.113549.1.7.1")

        func attribute(_ oid: String, _ value: [UInt8]) -> [UInt8] {
            DER.sequence(DER.oid(oid), DER.setOf([value]))
        }
        let certificateHash = [UInt8](SHA256.hash(data: certificateDER))
        let attributes = DER.setOf([
            attribute("1.2.840.113549.1.9.3", data),
            attribute("1.2.840.113549.1.9.4", DER.octets(digest)),
            // signingCertificateV2 ties the signature to this exact certificate.
            attribute("1.2.840.113549.1.9.16.2.47", DER.sequence(DER.sequence(DER.sequence(DER.octets(certificateHash))))),
        ])

        let algorithm: SecKeyAlgorithm
        let algorithmID: [UInt8]
        if SecKeyIsAlgorithmSupported(privateKey, .sign, .rsaSignatureMessagePKCS1v15SHA256) {
            algorithm = .rsaSignatureMessagePKCS1v15SHA256
            algorithmID = DER.sequence(DER.oid("1.2.840.113549.1.1.1"), DER.null)
        } else if SecKeyIsAlgorithmSupported(privateKey, .sign, .ecdsaSignatureMessageX962SHA256) {
            algorithm = .ecdsaSignatureMessageX962SHA256
            algorithmID = DER.sequence(DER.oid("1.2.840.10045.4.3.2"))
        } else {
            throw PDFError.unsupported("This certificate's key can't make SHA-256 signatures.")
        }

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(privateKey, algorithm, Data(attributes) as CFData, &error) else {
            throw error!.takeRetainedValue() as Error
        }
        guard let publicKey = SecCertificateCopyKey(certificate),
            SecKeyVerifySignature(publicKey, algorithm, Data(attributes) as CFData, signature, nil)
        else { throw PDFError.unsupported("The token returned a signature that doesn't match its certificate.") }

        let signerInfo = DER.sequence(
            DER.integer(1),
            try issuerAndSerial(certificateDER),
            sha256,
            [0xA0] + attributes.dropFirst(),  // the SET, retagged as [0] IMPLICIT
            algorithmID,
            DER.octets([UInt8](signature as Data))
        )
        let signedData = DER.sequence(
            DER.integer(1),
            DER.setOf([sha256]),
            DER.sequence(data),
            DER.tlv(0xA0, certificateDER),
            DER.setOf([signerInfo])
        )
        return DER.sequence(DER.oid("1.2.840.113549.1.7.2"), DER.tlv(0xA0, signedData))
    }

    private func issuerAndSerial(_ certificateDER: [UInt8]) throws -> [UInt8] {
        let bad = PDFError.unsupported("The certificate can't be read.")
        guard let outer = try DER.elements(certificateDER[...]).first,
            let tbs = try DER.elements(outer.content).first
        else { throw bad }
        var fields = try DER.elements(tbs.content)
        if fields.first?.tag == 0xA0 { fields.removeFirst() }  // version
        guard fields.count > 2 else { throw bad }
        // fields: serialNumber, signature algorithm, issuer, ...
        return DER.sequence(Array(fields[2].raw), Array(fields[0].raw))
    }
}
