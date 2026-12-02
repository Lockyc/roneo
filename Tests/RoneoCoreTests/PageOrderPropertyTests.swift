import Foundation
import PropertyBased
import Testing
@testable import RoneoCore

/// Generated moves, checked against what a reorder must preserve. Each run draws fresh inputs; a
/// failure prints the seed that reproduces it.
struct PageOrderPropertyTests {
    struct Input: CustomStringConvertible {
        var count: Int
        var picks: [Int]
        var gapPick: Int

        /// A non-empty selection within the document.
        var pages: IndexSet { IndexSet(picks.map { $0 % count }) }
        var gap: Int { gapPick % (count + 1) }
        var description: String { "count \(count), pages \(Array(pages)), gap \(gap)" }
    }

    static let input = zip(Gen.int(in: 1...40), Gen.int(in: 0...1000).array(of: 1...40), Gen.int(in: 0...1000))
        .map { Input(count: $0, picks: $1, gapPick: $2) }

    @Test func moveIsAPermutation() async {
        await propertyCheck(count: 500, input: Self.input) { input in
            let order = PageOrder.move(input.pages, toGap: input.gap, count: input.count)
            #expect(order.sorted() == Array(0..<input.count))
        }
    }

    @Test func selectedPagesAreContiguousAndAscending() async {
        await propertyCheck(count: 500, input: Self.input) { input in
            let order = PageOrder.move(input.pages, toGap: input.gap, count: input.count)
            let positions = order.indices.filter { input.pages.contains(order[$0]) }
            #expect(positions == Array(positions[0]...positions[positions.count - 1]))
            #expect(positions.map { order[$0] } == Array(input.pages))
        }
    }

    @Test func unselectedPagesKeepTheirOrder() async {
        await propertyCheck(count: 500, input: Self.input) { input in
            let order = PageOrder.move(input.pages, toGap: input.gap, count: input.count)
            #expect(order.filter { !input.pages.contains($0) } == (0..<input.count).filter { !input.pages.contains($0) })
        }
    }

    @Test func inverseUndoesTheMove() async {
        await propertyCheck(count: 500, input: Self.input) { input in
            let order = PageOrder.move(input.pages, toGap: input.gap, count: input.count)
            #expect(PageOrder.inverse(PageOrder.inverse(order)) == order)
            let original = Array(0..<input.count).map { "p\($0)" }
            let moved = order.map { original[$0] }
            let back = PageOrder.inverse(order).map { moved[$0] }
            #expect(back == original)
            for index in 0..<input.count {
                #expect(order[PageOrder.indexAfterMove(index, order: order)] == index)
            }
        }
    }
}
