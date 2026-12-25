import Foundation
import PDFKit

enum PDFKitPage {
    // PDFPage doesn't keep its document alive.
    private static var documents: [PDFDocument] = []

    static func load(_ data: Data) -> PDFPage? {
        guard let document = PDFDocument(data: data) else { return nil }
        documents.append(document)
        return document.page(at: 0)
    }
}
