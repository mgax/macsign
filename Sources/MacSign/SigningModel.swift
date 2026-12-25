import AppKit
import CryptoTokenKit
import PDFKit
import SigningCore
import UniformTypeIdentifiers

@MainActor
final class SigningModel: ObservableObject {
    @Published private(set) var fileURL: URL?
    @Published private(set) var document: PDFDocument?
    @Published var pageIndex = 0 {
        didSet { clampStamp() }
    }
    /// Bottom-left corner of the stamp, in points on the displayed page.
    @Published var stampOrigin = CGPoint.zero
    @Published private(set) var identities: [TokenIdentity] = []
    @Published var selectedID: Data?
    @Published private(set) var isSigning = false
    @Published private(set) var signedURL: URL?
    @Published var errorMessage: String?

    private var data = Data()
    private let watcher = TKTokenWatcher()

    init() {
        watcher.setInsertionHandler { [weak self] tokenID in
            Task { @MainActor in
                self?.watcher.addRemovalHandler({ _ in Task { @MainActor in self?.refreshIdentities() } }, forTokenID: tokenID)
                self?.refreshIdentities()
            }
        }
        refreshIdentities()
    }

    var selected: TokenIdentity? { identities.first { $0.id == selectedID } }

    var previewStamp: Stamp {
        let name = selected.map { Signer.displayName(of: $0.certificate) } ?? "Signature"
        return Stamp(name: name, date: Date())
    }

    /// Size of the current page as displayed, in points.
    var pageSize: CGSize {
        guard let page = document?.page(at: pageIndex) else { return .zero }
        let size = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    func refreshIdentities() {
        Task {
            let found = await Task.detached { TokenIdentity.all() }.value
            identities = found
            if selected == nil { selectedID = (found.first { !$0.isExpired } ?? found.first)?.id }
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard !isSigning else { return }
        do {
            let data = try Data(contentsOf: url)
            try checkSignable(data)
            guard let document = PDFDocument(data: data), document.pageCount > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.data = data
            self.document = document
            fileURL = url
            signedURL = nil
            pageIndex = 0
            stampOrigin = CGPoint(x: pageSize.width - previewStamp.size.width - 60, y: 60)
            clampStamp()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clampStamp() {
        let size = previewStamp.size
        stampOrigin.x = max(0, min(stampOrigin.x, pageSize.width - size.width))
        stampOrigin.y = max(0, min(stampOrigin.y, pageSize.height - size.height))
    }

    func sign() {
        guard let fileURL, let selected, !isSigning else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = fileURL.deletingLastPathComponent()
        panel.nameFieldStringValue = fileURL.deletingPathExtension().lastPathComponent + "-semnat.pdf"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        clampStamp()
        let placement = StampPlacement(pageIndex: pageIndex, origin: stampOrigin)
        let data = data
        isSigning = true
        signedURL = nil
        Task {
            defer { isSigning = false }
            do {
                // Blocks while macOS asks for the PIN, so keep it off the main thread.
                try await Task.detached {
                    let signed = try signPDF(data, signer: try selected.signer(), placement: placement)
                    try signed.write(to: destination, options: .atomic)
                }.value
                signedURL = destination
            } catch {
                if !Self.isCancellation(error) { errorMessage = error.localizedDescription }
            }
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == NSOSStatusErrorDomain, error.code == Int(errSecUserCanceled) { return true }
            if error.domain == TKErrorDomain, error.code == TKError.Code.canceledByUser.rawValue { return true }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
