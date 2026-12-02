import CoreGraphics
import PDFKit
import XCTest
@testable import RoneoPDF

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

    func testInsertCopiesAtGap() throws {
        let doc = try makeDoc(3)
        let source = try makeDoc(2)
        let added = try PageCopy.insert(source, pages: [0], into: doc, at: 1)
        XCTAssertEqual(doc.pageCount, 4)
        XCTAssertEqual(added, [1])
        XCTAssertEqual(widths(doc), [600, 600, 601, 602])
        XCTAssertEqual(source.pageCount, 2)
    }

    func testRemoveReturnsPages() throws {
        let doc = try makeDoc(4)
        let removed = PageCopy.remove([0, 2], from: doc)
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
