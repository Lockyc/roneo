import XCTest
@testable import RoneoCore

final class PageEditingTests: XCTestCase {
    func testReasons() {
        XCTAssertEqual(PageEditing.reason(isBlank: false, allowsAssembly: false, isEncrypted: false), "This PDF doesn't allow page changes")
        XCTAssertEqual(PageEditing.reason(isBlank: false, allowsAssembly: true, isEncrypted: true), "roneo can't save page changes to an encrypted PDF")
        XCTAssertNil(PageEditing.reason(isBlank: false, allowsAssembly: true, isEncrypted: false))
        XCTAssertNotNil(PageEditing.reason(isBlank: true, allowsAssembly: true, isEncrypted: false))
    }

    func testDragOut() {
        XCTAssertEqual(PageEditing.dragOutReason(allowsAssembly: false), "This PDF doesn't allow page changes")
        XCTAssertNil(PageEditing.dragOutReason(allowsAssembly: true))
    }

    func testCanDelete() {
        XCTAssertFalse(PageEditing.canDelete(selected: 3, of: 3))
        XCTAssertFalse(PageEditing.canDelete(selected: 0, of: 3))
        XCTAssertTrue(PageEditing.canDelete(selected: 2, of: 3))
    }
}
