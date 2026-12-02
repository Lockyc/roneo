import Foundation

/// What a drop on a window's page sidebar does.
public enum PageDrop {
    /// Pages dragged from a roneo sidebar: the source document's identifier, unique across
    /// launches, and its zero-based page indices.
    public struct Pages: Codable, Equatable, Sendable {
        public let document: UUID
        public let pages: [Int]

        public init(document: UUID, pages: IndexSet) {
            self.document = document
            self.pages = Array(pages)
        }

        /// Decodes `data`; nil when it isn't a payload or names no pages.
        public init?(data: Data) {
            guard let decoded = try? JSONDecoder().decode(Pages.self, from: data), !decoded.pages.isEmpty
            else { return nil }
            self = decoded
        }

        public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
        public var indexSet: IndexSet { IndexSet(pages) }
    }

    /// A dropped file, as it opened.
    public struct File: Equatable, Sendable {
        public let isPDF: Bool
        /// Needs a password to open.
        public let isLocked: Bool
        /// Its permissions allow taking pages out of it.
        public let allowsAssembly: Bool

        public init(isPDF: Bool, isLocked: Bool, allowsAssembly: Bool) {
            self.isPDF = isPDF
            self.isLocked = isLocked
            self.allowsAssembly = allowsAssembly
        }
    }

    /// What was dragged in.
    public enum Source: Equatable, Sendable {
        case pages(Pages)
        /// File URLs, in pasteboard order.
        case files([File])
        case other
    }

    public enum Action: Equatable, Sendable {
        /// Move these pages of the target document.
        case move(IndexSet)
        /// Insert copies of another document's pages.
        case copy(Pages)
        /// Insert every page of each dropped file.
        case insertFiles
    }

    /// The action for dropping `source` on the sidebar of `document`, or nil when the drop is
    /// refused. Files insert only when every one is a PDF that opens without a password and
    /// allows page changes, the same permission that lets its pages be dragged out of a window.
    public static func action(for source: Source, into document: UUID, editingAvailable: Bool) -> Action? {
        guard editingAvailable else { return nil }
        switch source {
        case .pages(let pages):
            return pages.document == document ? .move(pages.indexSet) : .copy(pages)
        case .files(let files):
            let insertable = !files.isEmpty && files.allSatisfy { $0.isPDF && !$0.isLocked && $0.allowsAssembly }
            return insertable ? .insertFiles : nil
        case .other:
            return nil
        }
    }

    /// The gap a drop before item `index` lands in: 0...count.
    public static func gap(before index: Int, count: Int) -> Int {
        min(max(index, 0), count)
    }

    /// The gap a drop onto item `index` lands in: before it over its upper half, after it over its
    /// lower half.
    public static func gap(onto index: Int, lowerHalf: Bool, count: Int) -> Int {
        gap(before: lowerHalf ? index + 1 : index, count: count)
    }
}
