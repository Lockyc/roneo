import CoreGraphics
import PDFKit
import XCTest
@testable import RoneoPDF

/// Records the fewest pages the document held while pages were removed or inserted.
private final class WatchedDocument: PDFDocument {
    var smallest = Int.max

    override func removePage(at index: Int) {
        super.removePage(at: index)
        smallest = min(smallest, pageCount)
    }

    override func insert(_ page: PDFPage, at index: Int) {
        super.insert(page, at: index)
        smallest = min(smallest, pageCount)
    }
}

/// A page whose `copy()` is not a page.
private final class UncopyablePage: PDFPage {
    override func copy(with zone: NSZone? = nil) -> Any { NSObject() }
}

final class PageCopyTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A document of `count` pages; page `i` has a media box `600 + i` wide.
    private func makeDoc(_ count: Int, encrypted: Bool = false) throws -> PDFDocument {
        let url = dir.appendingPathComponent("\(UUID().uuidString).pdf")
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: nil, nil))
        for index in 0..<count {
            var box = CGRect(x: 0, y: 0, width: 600 + index, height: 800)
            ctx.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        guard encrypted else { return doc }
        let out = dir.appendingPathComponent("enc-\(UUID().uuidString).pdf")
        XCTAssertTrue(doc.write(to: out, withOptions: [.userPasswordOption: "u", .ownerPasswordOption: "o"]))
        return try XCTUnwrap(PDFDocument(url: out))
    }

    private func widths(_ doc: PDFDocument) -> [Int] {
        (0..<doc.pageCount).map { Int(doc.page(at: $0)?.bounds(for: .mediaBox).width ?? -1) }
    }

    func testDataHoldsSelectedPagesInOrder() throws {
        let doc = try makeDoc(5)
        let out = try XCTUnwrap(PDFDocument(data: PageCopy.data(doc, pages: [3, 1])))
        XCTAssertEqual(widths(out), [601, 603])
    }

    func testReorderKeepsPageObjects() throws {
        let doc = try makeDoc(4)
        let first = try XCTUnwrap(doc.page(at: 0))
        PageCopy.reorder(doc, to: [1, 2, 0, 3])
        XCTAssertEqual(widths(doc), [601, 602, 600, 603])
        XCTAssertTrue(doc.page(at: 2) === first)
    }

    /// A page whose `document` is nil draws blank in a PDFView.
    func testReorderedPagesStayInTheDocument() throws {
        let doc = try makeDoc(5)
        PageCopy.reorder(doc, to: [4, 0, 3, 1, 2])
        XCTAssertEqual(widths(doc), [604, 600, 603, 601, 602])
        for index in 0..<5 { XCTAssertTrue(doc.page(at: index)?.document === doc, "page \(index)") }
    }

    func testReorderIgnoresNonPermutation() throws {
        let doc = try makeDoc(3)
        for bad in [[0, 1], [0, 0, 1], [0, 1, 3], [2, 1, 0, 0]] {
            PageCopy.reorder(doc, to: bad)
            XCTAssertEqual(widths(doc), [600, 601, 602])
        }
    }

    func testReorderNeverShrinksTheDocument() throws {
        let plain = try makeDoc(5)
        let doc = WatchedDocument()
        for index in 0..<5 { doc.insert(try XCTUnwrap(plain.page(at: index)), at: index) }
        doc.smallest = doc.pageCount
        let pages = try (0..<5).map { try XCTUnwrap(doc.page(at: $0)) }
        PageCopy.reorder(doc, to: [4, 3, 2, 1, 0])
        XCTAssertEqual(doc.smallest, 5)
        XCTAssertEqual(doc.pageCount, 5)
        for index in 0..<5 { XCTAssertTrue(doc.page(at: index) === pages[4 - index]) }
    }

    func testInsertCopiesAtGap() throws {
        let doc = try makeDoc(3)
        let source = try makeDoc(2)
        let added = try PageCopy.insert(source, pages: [0], into: doc, at: 1)
        XCTAssertEqual(doc.pageCount, 4)
        XCTAssertEqual(added, [1])
        XCTAssertEqual(widths(doc), [600, 600, 601, 602])
        XCTAssertEqual(source.pageCount, 2)
    }

    func testInsertIsAllOrNothing() throws {
        let doc = try makeDoc(3)
        let source = try makeDoc(2)
        source.insert(UncopyablePage(), at: 1)
        XCTAssertThrowsError(try PageCopy.insert(source, pages: [0, 1, 2], into: doc, at: 1))
        XCTAssertEqual(widths(doc), [600, 601, 602])
    }

    func testRemoveReturnsPages() throws {
        let doc = try makeDoc(4)
        let before = try (0..<4).map { try XCTUnwrap(doc.page(at: $0)) }
        let removed = PageCopy.remove([0, 2], from: doc)
        XCTAssertEqual(removed.count, 2)
        XCTAssertTrue(removed[0] === before[0])
        XCTAssertTrue(removed[1] === before[2])
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertEqual(widths(doc), [601, 603])
        XCTAssertEqual(removed.map { Int($0.bounds(for: .mediaBox).width) }, [600, 602])
    }

    func testExtractFromLockedDocumentIsPlain() throws {
        let doc = try makeDoc(2, encrypted: true)
        XCTAssertTrue(doc.isLocked)
        XCTAssertTrue(doc.unlock(withPassword: "u"))
        let out = try XCTUnwrap(PDFDocument(data: PageCopy.data(doc, pages: [0])))
        XCTAssertFalse(out.isLocked)
        XCTAssertFalse(out.isEncrypted)
        XCTAssertEqual(out.pageCount, 1)
    }
}
