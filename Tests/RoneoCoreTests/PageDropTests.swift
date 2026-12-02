import XCTest
@testable import RoneoCore

final class PageDropTests: XCTestCase {
    private let own = UUID(), other = UUID()
    private let insertable = PageDrop.File(isPDF: true, isLocked: false, allowsAssembly: true)

    func testOwnPagesMove() {
        let pages = PageDrop.Pages(document: own, pages: [1, 3])
        XCTAssertEqual(PageDrop.action(for: .pages(pages), into: own, editingAvailable: true), .move([1, 3]))
    }

    func testAnotherDocumentsPagesCopy() {
        let pages = PageDrop.Pages(document: other, pages: [0])
        XCTAssertEqual(PageDrop.action(for: .pages(pages), into: own, editingAvailable: true), .copy(pages))
    }

    func testPDFFilesThatAllowPageChangesInsert() {
        XCTAssertEqual(PageDrop.action(for: .files([insertable, insertable]), into: own, editingAvailable: true),
                       .insertFiles)
    }

    func testFilesAreRefusedUnlessEveryOneIsInsertable() {
        let refused = [
            PageDrop.File(isPDF: false, isLocked: false, allowsAssembly: false),
            PageDrop.File(isPDF: true, isLocked: true, allowsAssembly: true),
            PageDrop.File(isPDF: true, isLocked: false, allowsAssembly: false),
        ]
        for file in refused {
            XCTAssertNil(PageDrop.action(for: .files([insertable, file]), into: own, editingAvailable: true), "\(file)")
        }
        XCTAssertNil(PageDrop.action(for: .files([]), into: own, editingAvailable: true))
    }

    func testOtherDragsAreRefused() {
        XCTAssertNil(PageDrop.action(for: .other, into: own, editingAvailable: true))
    }

    func testNothingIsAcceptedWhenEditingIsUnavailable() {
        let sources: [PageDrop.Source] = [
            .pages(.init(document: own, pages: [0])), .pages(.init(document: other, pages: [0])),
            .files([insertable]),
        ]
        for source in sources {
            XCTAssertNil(PageDrop.action(for: source, into: own, editingAvailable: false))
        }
    }

    func testPayloadRoundTrips() {
        let pages = PageDrop.Pages(document: own, pages: [0, 2, 5])
        XCTAssertEqual(PageDrop.Pages(data: pages.data), pages)
        XCTAssertEqual(pages.indexSet, [0, 2, 5])
    }

    func testMalformedOrEmptyPayloadIsNil() {
        XCTAssertNil(PageDrop.Pages(data: Data("nope".utf8)))
        XCTAssertNil(PageDrop.Pages(data: PageDrop.Pages(document: own, pages: []).data))
    }

    func testGapIsClampedToTheDocument() {
        XCTAssertEqual(PageDrop.gap(before: 2, count: 6), 2)
        XCTAssertEqual(PageDrop.gap(before: 6, count: 6), 6)
        XCTAssertEqual(PageDrop.gap(before: 9, count: 6), 6)
        XCTAssertEqual(PageDrop.gap(before: -1, count: 6), 0)
    }

    func testDropOntoAPageLandsOnTheNearerSide() {
        XCTAssertEqual(PageDrop.gap(onto: 2, lowerHalf: false, count: 6), 2)
        XCTAssertEqual(PageDrop.gap(onto: 2, lowerHalf: true, count: 6), 3)
        XCTAssertEqual(PageDrop.gap(onto: 5, lowerHalf: true, count: 6), 6)
    }
}
