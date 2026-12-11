import Foundation

/// What the Copies field means.
public enum Copies {
    /// The copies the field's `text` asks for while it is being typed in: ASCII digits as a
    /// number, cut back to `max`; anything else (empty, letters, non-ASCII digits) is 0, which
    /// Preflight refuses until editing ends.
    public static func parse(_ text: String, max: Int) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let copies = trimmed.allSatisfy(\.isASCII) ? Int(trimmed) ?? 0 : 0
        return min(copies, max)
    }

    /// The copies once editing ends: below 1 becomes 1, so the field and the stepper agree on what
    /// Print sends.
    public static func settled(_ copies: Int) -> Int {
        Swift.max(copies, 1)
    }
}

extension JobState {
    /// The state right after a job is sent: the one page for Pages: Current, else the page count
    /// the selection covers in a `pageCount`-page PDF.
    public static func sent(for pages: PageSelection, currentPage: Int, pageCount: Int) -> JobState {
        pages == .current ? .sentPage(currentPage) : .sent(pages: pages.pageCount(of: pageCount) ?? 0)
    }

    /// The status when `command` gave no answer: it may have queued the job before it stopped.
    public static func noAnswer(from command: String) -> String {
        "No answer from \(command); check the printer's queue before printing again"
    }
}
