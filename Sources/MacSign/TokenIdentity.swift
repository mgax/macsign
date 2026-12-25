import Foundation
import Security
import SigningCore

struct TokenIdentity: Identifiable, Hashable {
    let id: Data
    let certificate: SecCertificate
    let identity: SecIdentity
    let name: String
    let expires: Date?

    var isExpired: Bool { expires.map { $0 < Date() } ?? false }

    /// Certificates on connected tokens. Reading them doesn't need the PIN.
    static func all() -> [TokenIdentity] {
        let query: [CFString: Any] = [
            kSecClass: kSecClassIdentity,
            kSecAttrAccessGroup: kSecAttrAccessGroupToken,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let identities = result as? [SecIdentity]
        else { return [] }
        return identities.compactMap { identity in
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else {
                return nil
            }
            return TokenIdentity(
                id: SecCertificateCopyData(certificate) as Data,
                certificate: certificate,
                identity: identity,
                name: (SecCertificateCopySubjectSummary(certificate) as String?) ?? "Unknown",
                expires: SecCertificateCopyNotValidAfterDate(certificate) as Date?)
        }
    }

    func signer() throws -> Signer {
        var key: SecKey?
        let status = SecIdentityCopyPrivateKey(identity, &key)
        guard status == errSecSuccess, let key else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return Signer(certificate: certificate, privateKey: key)
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
