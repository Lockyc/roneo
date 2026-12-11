import Foundation

/// Why a View or Go menu item (zoom, Find, Go to Page) is unavailable, shown as its tooltip.
public enum ViewerMenu {
    /// Why the window's PDF can't be viewed, or nil when it can.
    public static func reason(hasPDF: Bool, isLocked: Bool, pageCount: Int) -> String? {
        if !hasPDF { return BarState.noPDF }
        if isLocked { return "Unlock the PDF first" }
        if pageCount == 0 { return "This PDF has no pages" }
        return nil
    }

    public static let atLargest = "Already at the largest size"
    public static let atSmallest = "Already at the smallest size"
}
