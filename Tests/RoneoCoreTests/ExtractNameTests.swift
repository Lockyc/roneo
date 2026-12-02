import XCTest
@testable import RoneoCore

final class ExtractNameTests: XCTestCase {
    private func name(_ pages: IndexSet) -> String {
        ExtractName.make(document: "Invoice", pages: pages)
    }

    func testNames() {
        XCTAssertEqual(name([2]), "Invoice (page 3).pdf")
        XCTAssertEqual(name([2, 3]), "Invoice (pages 3–4).pdf")
        XCTAssertEqual(name([0, 2, 4]), "Invoice (pages 1, 3, 5).pdf")
        XCTAssertEqual(name([0, 1, 2, 4]), "Invoice (pages 1–3, 5).pdf")
    }

    func testDocumentNameDropsOnlyAPDFExtension() {
        XCTAssertEqual(ExtractName.documentName("Invoice.pdf"), "Invoice")
        XCTAssertEqual(ExtractName.documentName("Invoice.PDF"), "Invoice")
        XCTAssertEqual(ExtractName.documentName("Invoice"), "Invoice")
        XCTAssertEqual(ExtractName.documentName("v1.2 notes"), "v1.2 notes")
    }
}
