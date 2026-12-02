import Foundation
import PDFKit

/// Page-level operations on PDFKit documents. Copies come from `PDFPage.copy()`, so a copy from a
/// document unlocked with a password carries no encryption.
public enum PageCopy {
    /// A fresh, unencrypted document holding copies of `pages`, in ascending page order. Indices
    /// outside the document are skipped.
    public static func document(_ doc: PDFDocument, pages: IndexSet) throws -> PDFDocument {
        let out = PDFDocument()
        for index in pages where index >= 0 && index < doc.pageCount {
            guard let page = doc.page(at: index)?.copy() as? PDFPage else {
                throw CocoaError(.fileWriteUnknown)
            }
            out.insert(page, at: out.pageCount)
        }
        return out
    }

    /// The bytes of `document(_:pages:)`. Throws when PDFKit can't serialise it.
    public static func data(_ doc: PDFDocument, pages: IndexSet) throws -> Data {
        guard let data = try document(doc, pages: pages).dataRepresentation() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    /// Rearranges `doc`'s own page objects so the page now at `newIndex` is the one that was at
    /// `order[newIndex]`. The page objects are moved, not copied, so annotations and any view
    /// holding them survive. `order` must be a permutation of `0..<doc.pageCount`; anything else
    /// leaves the document untouched.
    public static func reorder(_ doc: PDFDocument, to order: [Int]) {
        guard order.count == doc.pageCount, Set(order) == Set(0..<doc.pageCount) else { return }
        let pages = order.compactMap { doc.page(at: $0) }
        guard pages.count == order.count else { return }
        for index in stride(from: doc.pageCount - 1, through: 0, by: -1) {
            doc.removePage(at: index)
        }
        for (index, page) in pages.enumerated() {
            doc.insert(page, at: index)
        }
    }

    /// Inserts copies of `pages` of `source` into `doc` before the page at `gap` (clamped to the
    /// document), in ascending order, and returns the indices they now occupy.
    public static func insert(
        _ source: PDFDocument, pages: IndexSet, into doc: PDFDocument, at gap: Int
    ) throws -> IndexSet {
        let copies = try document(source, pages: pages)
        let start = min(max(gap, 0), doc.pageCount)
        for index in 0..<copies.pageCount {
            guard let page = copies.page(at: index) else { throw CocoaError(.fileWriteUnknown) }
            doc.insert(page, at: start + index)
        }
        return IndexSet(integersIn: start..<(start + copies.pageCount))
    }

    /// Removes `pages` from `doc` and returns them in ascending index order, so an undo can put
    /// them back.
    public static func remove(_ pages: IndexSet, from doc: PDFDocument) -> [PDFPage] {
        let valid = pages.filter { $0 >= 0 && $0 < doc.pageCount }
        let removed = valid.compactMap { doc.page(at: $0) }
        for index in valid.reversed() {
            doc.removePage(at: index)
        }
        return removed
    }
}
