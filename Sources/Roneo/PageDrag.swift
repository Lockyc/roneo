import AppKit
import OSLog
import PDFKit
import RoneoCore
import RoneoPDF
import UniformTypeIdentifiers

/// The pasteboard side of dragging pages: what a dragged thumbnail writes, and what a drop on a
/// sidebar carries.
enum PageDrag {
    /// Pages dragged from a roneo sidebar (`PageDrop.Pages`), readable only within this app.
    static let pagesType = NSPasteboard.PasteboardType("com.lockyc.roneo.pages")

    /// Identifies an open document in a `PageDrop.Pages` payload.
    static func identifier(of document: PDFFileDocument) -> Int {
        ObjectIdentifier(document).hashValue
    }

    /// The open document `identifier(of:)` named.
    static func document(identifiedBy id: Int) -> PDFFileDocument? {
        NSDocumentController.shared.documents.lazy
            .compactMap { $0 as? PDFFileDocument }
            .first { identifier(of: $0) == id }
    }
}

/// One dragged thumbnail on the pasteboard: every item carries the dragged pages
/// (`PageDrag.pagesType`); the lead item, the first dragged page, also promises them as one new
/// PDF, so a drag to the Finder makes one file however many pages are dragged.
final class PageDragItem: NSFilePromiseProvider, NSFilePromiseProviderDelegate {
    private weak var source: PDFFileDocument?
    private let payload: PageDrop.Pages
    private let promisesFile: Bool
    private static let log = Logger(subsystem: "com.lockyc.roneo", category: "drag")

    init(source: PDFFileDocument, pages: IndexSet, promisesFile: Bool) {
        self.source = source
        payload = PageDrop.Pages(document: PageDrag.identifier(of: source), pages: pages)
        self.promisesFile = promisesFile
        super.init()
        fileType = UTType.pdf.identifier
        delegate = self
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        (promisesFile ? super.writableTypes(for: pasteboard) : []) + [PageDrag.pagesType]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType,
                                 pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == PageDrag.pagesType ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == PageDrag.pagesType ? payload.data : super.pasteboardPropertyList(forType: type)
    }

    private func fileName(taken: (String) -> Bool) -> String {
        ExtractName.make(document: ExtractName.documentName(source?.displayName ?? "Untitled"),
                         pages: payload.indexSet, taken: taken)
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        fileName { _ in false }
    }

    /// Writes the pages, in document order, under the name `fileName` picks in the destination
    /// folder.
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let folder = url.deletingLastPathComponent()
        let name = fileName { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        do {
            guard let pdf = source?.pdf else { throw CocoaError(.fileWriteUnknown) }
            try PageCopy.data(pdf, pages: payload.indexSet).write(to: folder.appendingPathComponent(name))
            completionHandler(nil)
        } catch {
            Self.log.error("drag out failed: \(error.localizedDescription, privacy: .public)")
            completionHandler(error)
        }
    }
}

/// Reads what a drag over a sidebar carries, opening dropped files once per drag rather than on
/// every movement of the pointer.
final class PageDropReader {
    struct Contents {
        let source: PageDrop.Source
        /// The dropped files, opened, in pasteboard order; empty unless `source` is `.files`.
        let files: [PDFDocument]
    }

    private var sequence: Int?
    private var contents = Contents(source: .other, files: [])

    func read(_ info: NSDraggingInfo) -> Contents {
        if info.draggingSequenceNumber == sequence { return contents }
        sequence = info.draggingSequenceNumber
        contents = Self.contents(of: info.draggingPasteboard)
        return contents
    }

    private static func contents(of pasteboard: NSPasteboard) -> Contents {
        if let data = pasteboard.data(forType: PageDrag.pagesType), let pages = PageDrop.Pages(data: data) {
            return Contents(source: .pages(pages), files: [])
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return Contents(source: .other, files: []) }
        let files = urls.compactMap { url in PDFDocument(url: url).flatMap { $0.isLocked ? nil : $0 } }
        return Contents(source: .files(allOpenUnlocked: files.count == urls.count), files: files)
    }
}
