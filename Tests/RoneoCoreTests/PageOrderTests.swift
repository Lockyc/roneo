import XCTest
@testable import RoneoCore

final class PageOrderTests: XCTestCase {
    func testMove() {
        XCTAssertEqual(PageOrder.move([0], toGap: 3, count: 4), [1, 2, 0, 3])
        XCTAssertEqual(PageOrder.move([1, 3], toGap: 0, count: 4), [1, 3, 0, 2])
        XCTAssertEqual(PageOrder.move([1, 4], toGap: 3, count: 5), [0, 2, 1, 4, 3])
        XCTAssertEqual(PageOrder.move([2], toGap: 2, count: 4), [0, 1, 2, 3])
        XCTAssertEqual(PageOrder.move([0], toGap: 4, count: 4), [1, 2, 3, 0])
    }

    func testInverse() {
        XCTAssertEqual(PageOrder.inverse([1, 2, 0, 3]), [2, 0, 1, 3])
    }

    func testIndexAfterMove() {
        XCTAssertEqual(PageOrder.indexAfterMove(0, order: [1, 2, 0, 3]), 2)
        XCTAssertEqual(PageOrder.indexAfterMove(3, order: [1, 2, 0, 3]), 3)
    }
}
