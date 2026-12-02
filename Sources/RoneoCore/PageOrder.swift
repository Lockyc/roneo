import Foundation

/// Page-order arithmetic for moving pages within a document.
public enum PageOrder {
    /// The order after moving `pages` to `gap`: `result[newIndex] = oldIndex`. `gap` is a position
    /// 0...count in the old order (gap g sits just before old page g). The moved pages keep their
    /// relative order; every other page keeps its place relative to the rest.
    public static func move(_ pages: IndexSet, toGap gap: Int, count: Int) -> [Int] {
        let moved = Array(pages.filter { $0 >= 0 && $0 < count })
        let rest = (0..<count).filter { !pages.contains($0) }
        let split = rest.filter { $0 < gap }.count
        return Array(rest[..<split]) + moved + Array(rest[split...])
    }

    /// The order that undoes `order`: `inverse(order)[oldIndex] = newIndex`.
    public static func inverse(_ order: [Int]) -> [Int] {
        var result = [Int](repeating: 0, count: order.count)
        for (newIndex, oldIndex) in order.enumerated() { result[oldIndex] = newIndex }
        return result
    }

    /// Where the page at `index` before the move sits after it.
    public static func indexAfterMove(_ index: Int, order: [Int]) -> Int {
        order.firstIndex(of: index) ?? index
    }
}
