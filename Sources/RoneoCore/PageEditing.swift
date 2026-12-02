import Foundation

/// When a window's pages can be edited, and the reason shown when they cannot.
public enum PageEditing {
    static let notAllowed = "This PDF doesn't allow page changes"

    /// Why page editing is unavailable, or nil when it is available.
    public static func reason(isBlank: Bool, allowsAssembly: Bool, isEncrypted: Bool) -> String? {
        if isBlank { return "Open a PDF to change its pages" }
        if !allowsAssembly { return notAllowed }
        if isEncrypted { return "roneo can't save page changes to an encrypted PDF" }
        return nil
    }

    /// Why dragging pages out is unavailable, or nil when it is available.
    public static func dragOutReason(allowsAssembly: Bool) -> String? {
        allowsAssembly ? nil : notAllowed
    }

    /// Deleting every page is refused.
    public static func canDelete(selected: Int, of count: Int) -> Bool {
        selected > 0 && selected < count
    }
}
