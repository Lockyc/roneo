import Foundation

/// File names for PDFs made by dragging pages out of a document.
public enum ExtractName {
    /// `<document> (page 3).pdf`, `<document> (pages 3–4).pdf` or `<document> (pages 1–3, 5).pdf`.
    /// `pages` are zero-based; the name counts from one. A name `taken` reports in use gets ` 2`,
    /// ` 3`… before `.pdf`.
    public static func make(document: String, pages: IndexSet, taken: (String) -> Bool) -> String {
        let label = pages.count == 1 ? "page" : "pages"
        let runs = pages.rangeView.map { run -> String in
            run.count == 1 ? "\(run.lowerBound + 1)" : "\(run.lowerBound + 1)–\(run.upperBound)"
        }
        let base = "\(document) (\(label) \(runs.joined(separator: ", ")))"
        var name = base + ".pdf"
        var n = 2
        while taken(name) {
            name = "\(base) \(n).pdf"
            n += 1
        }
        return name
    }

    /// The `document` part of a name: `displayName` without a `.pdf` extension.
    public static func documentName(_ displayName: String) -> String {
        let ext = (displayName as NSString).pathExtension
        return ext.lowercased() == "pdf" ? (displayName as NSString).deletingPathExtension : displayName
    }
}
