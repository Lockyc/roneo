import XCTest
@testable import RoneoCore

final class CopiesTests: XCTestCase {
    func testDigitsAreTheCopiesUpToTheMaximum() {
        XCTAssertEqual(Copies.parse("3", max: 999), 3)
        XCTAssertEqual(Copies.parse(" 12 ", max: 999), 12)
        XCTAssertEqual(Copies.parse("5000", max: 999), 999)
    }

    /// Anything that isn't ASCII digits is 0, which Preflight refuses, so Print never sends a
    /// count the field doesn't show.
    func testAnythingElseIsZero() {
        XCTAssertEqual(Copies.parse("", max: 999), 0)
        XCTAssertEqual(Copies.parse("two", max: 999), 0)
        XCTAssertEqual(Copies.parse("٣", max: 999), 0)
    }

    func testEditingEndsAtOneOrMore() {
        XCTAssertEqual(Copies.settled(0), 1)
        XCTAssertEqual(Copies.settled(-2), 1)
        XCTAssertEqual(Copies.settled(4), 4)
    }

    func testSentNamesThePageForCurrentElseTheCount() {
        XCTAssertEqual(JobState.sent(for: .current, currentPage: 3, pageCount: 9), .sentPage(3))
        XCTAssertEqual(JobState.sent(for: .all, currentPage: 3, pageCount: 9), .sent(pages: 9))
        XCTAssertEqual(JobState.sent(for: .range("2-4"), currentPage: 3, pageCount: 9), .sent(pages: 3))
    }

    func testNoAnswerNamesTheCommand() {
        XCTAssertEqual(JobState.noAnswer(from: "lp"),
                       "No answer from lp; check the printer's queue before printing again")
    }
}
