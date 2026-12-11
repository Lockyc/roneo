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

    /// Why Edit → Delete is unavailable, or nil when it deletes the selected pages: editing is
    /// unavailable (`editing`, from `reason`), the sidebar isn't where the pages are selected, or
    /// the selection is every page.
    public static func deleteReason(editing: String?, sidebarFocused: Bool, selected: Int,
                                    of count: Int) -> String? {
        if let editing { return editing }
        if !sidebarFocused || selected == 0 { return "Select pages in the sidebar to delete them" }
        if !canDelete(selected: selected, of: count) { return "A PDF keeps at least one page" }
        return nil
    }

    /// The index, after `deleted` are removed from `count` pages, of the page to keep in view when
    /// page `index` was in view: that page itself, or when it was deleted the next surviving page,
    /// or the last surviving one before it.
    public static func indexAfterDelete(_ index: Int, deleted: IndexSet, count: Int) -> Int {
        let survivors = (0..<count).filter { !deleted.contains($0) }
        let kept = survivors.first { $0 >= index } ?? survivors.last ?? 0
        return survivors.firstIndex(of: kept) ?? 0
    }
}
