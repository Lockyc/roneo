import AppKit
import PDFKit
import RoneoCore

/// A window's page sidebar: a thumbnail per page above its label, in one column. Click selects and
/// shows a page, ⌘-click and ⇧-click select several; with one page selected the selection follows
/// the page in view. Selected pages are dragged to reorder them, to another roneo window to copy
/// them, or out to the Finder as a new PDF; PDF files dropped on it insert their pages; ⌫ deletes
/// the selection (`DocumentWindowController.deletePages(_:)`).
final class PageSidebar: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    /// The document whose pages are edited; nil leaves the sidebar without a drop target.
    var document: PDFFileDocument? {
        didSet { reload() }
    }

    /// The view whose document the sidebar lists and whose page it follows.
    weak var pdfView: PDFView? {
        didSet {
            let center = NotificationCenter.default
            if let oldValue {
                center.removeObserver(self, name: .PDFViewPageChanged, object: oldValue)
                center.removeObserver(self, name: .PDFViewDocumentChanged, object: oldValue)
            }
            if let pdfView {
                center.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: pdfView)
                center.addObserver(self, selector: #selector(documentChanged(_:)), name: .PDFViewDocumentChanged, object: pdfView)
            }
            reload()
        }
    }

    /// The selected pages' indices.
    var selectedPages: IndexSet {
        get { IndexSet(collection.selectionIndexPaths.map(\.item)) }
        set {
            let count = pages?.pageCount ?? 0
            collection.selectionIndexPaths = Set(newValue.filter { $0 < count }.map { IndexPath(item: $0, section: 0) })
        }
    }

    static let thumbnailSize = NSSize(width: 96, height: 128)

    private let collection = PageCollectionView()
    private let scroll = NSScrollView()
    private let thumbnails = NSCache<PDFPage, NSImage>()
    private var rendering = Set<ObjectIdentifier>()
    private let renderQueue = DispatchQueue(label: "roneo.thumbnails", qos: .userInitiated)
    private let dropReader = PageDropReader()
    /// The selected page objects when the pages began to change, reselected wherever they land.
    private var selectionBeforeEdit: [PDFPage] = []
    /// The pages in their order when the pages began to change.
    private var orderBeforeEdit: [PDFPage] = []
    /// Pages whose thumbnail was being drawn when they moved; that drawing is discarded.
    private var staleRenders = Set<ObjectIdentifier>()

    /// The sidebar holds keyboard focus, so ⌫ and Edit → Delete act on its selection.
    var hasFocus: Bool { window?.firstResponder === collection }

    /// The document shown, which the sidebar lists.
    private var pages: PDFDocument? { pdfView?.document }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let layout = ColumnLayout()
        layout.sectionInset = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        layout.minimumLineSpacing = 4
        collection.collectionViewLayout = layout
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.windowBackgroundColor]
        collection.register(PageItem.self, forItemWithIdentifier: PageItem.identifier)
        collection.registerForDraggedTypes([PageDrag.pagesType, .fileURL])
        collection.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)

        scroll.documentView = collection
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Re-lists the pages and shows why editing is unavailable, if it is, as the tooltip.
    func reload() {
        collection.toolTip = document?.editingUnavailableReason
        collection.reloadData()
        followCurrentPage()
    }

    /// Called just before the document's pages change.
    func pagesWillChange() {
        guard let pages else { return }
        selectionBeforeEdit = selectedPages.compactMap { pages.page(at: $0) }
        orderBeforeEdit = (0..<pages.pageCount).compactMap { pages.page(at: $0) }
    }

    /// Called after the document's pages change: re-lists them, redraws the thumbnails of pages
    /// that moved or came back, and reselects the selected pages that are still there.
    func pagesDidChange() {
        if let pages {
            let before = Dictionary(orderBeforeEdit.enumerated().map { (ObjectIdentifier($1), $0) },
                                    uniquingKeysWith: { first, _ in first })
            for index in 0..<pages.pageCount {
                guard let page = pages.page(at: index), before[ObjectIdentifier(page)] != index else { continue }
                forgetThumbnail(of: page)
            }
        }
        collection.toolTip = document?.editingUnavailableReason
        collection.reloadData()
        if let pages {
            selectedPages = IndexSet(selectionBeforeEdit.map { pages.index(for: $0) }.filter { $0 != NSNotFound })
        }
        selectionBeforeEdit = []
        orderBeforeEdit = []
    }

    /// A page is briefly outside its document while it moves, and draws blank then; a thumbnail
    /// cached or being drawn across an edit is drawn again.
    private func forgetThumbnail(of page: PDFPage) {
        thumbnails.removeObject(forKey: page)
        if rendering.contains(ObjectIdentifier(page)) { staleRenders.insert(ObjectIdentifier(page)) }
    }

    /// With at most one page selected, selects the page in view and scrolls it into sight.
    func followCurrentPage() {
        guard collection.selectionIndexPaths.count <= 1, let pages, let page = pdfView?.currentPage else { return }
        let index = pages.index(for: page)
        guard index != NSNotFound, index < collection.numberOfItems(inSection: 0) else { return }
        let path = IndexPath(item: index, section: 0)
        guard collection.selectionIndexPaths != [path] else { return }
        collection.selectionIndexPaths = [path]
        collection.scrollToItems(at: [path], scrollPosition: .nearestHorizontalEdge)
    }

    @objc private func pageChanged(_ note: Notification) { followCurrentPage() }
    /// A new document (opened, reloaded or reverted) starts with only the page in view selected.
    @objc private func documentChanged(_ note: Notification) {
        collection.selectionIndexPaths = []
        reload()
    }

    // MARK: Data source

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let pages, !pages.isLocked else { return 0 }
        return pages.pageCount
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: PageItem.identifier, for: indexPath)
        guard let item = item as? PageItem, let page = pages?.page(at: indexPath.item) else { return item }
        item.page = page
        item.label.stringValue = page.label ?? "\(indexPath.item + 1)"
        item.thumbnail.image = thumbnail(for: page)
        return item
    }

    /// The cached thumbnail of `page`, or nil while it is drawn off the main thread; the item
    /// showing the page gets it when it is ready.
    private func thumbnail(for page: PDFPage) -> NSImage? {
        if let image = thumbnails.object(forKey: page) { return image }
        guard rendering.insert(ObjectIdentifier(page)).inserted else { return nil }
        let drawn = UncheckedPage(page: page)
        renderQueue.async { [weak self] in
            let image = UncheckedImage(image: drawn.page.thumbnail(of: Self.thumbnailSize, for: .cropBox))
            DispatchQueue.main.async {
                guard let self else { return }
                let id = ObjectIdentifier(drawn.page)
                self.rendering.remove(id)
                let stale = self.staleRenders.remove(id) != nil
                if !stale { self.thumbnails.setObject(image.image, forKey: drawn.page) }
                for case let item as PageItem in self.collection.visibleItems() where item.page === drawn.page {
                    item.thumbnail.image = stale ? self.thumbnail(for: drawn.page) : image.image
                }
            }
        }
        return nil
    }

    // MARK: Selection

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.map(\.item).min(), let page = pages?.page(at: index) else { return }
        pdfView?.go(to: page)
    }

    // MARK: Drag source

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>,
                        with event: NSEvent) -> Bool {
        document?.dragOutUnavailableReason == nil
    }

    /// Dragging a selected page drags the whole selection; dragging another page drags it alone.
    func collectionView(_ collectionView: NSCollectionView,
                        pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard let document else { return nil }
        let selected = selectedPages
        let dragged = selected.contains(indexPath.item) ? selected : IndexSet(integer: indexPath.item)
        return PageDragItem(source: document, pages: dragged, promisesFile: indexPath.item == dragged.first)
    }

    // MARK: Drop target

    func collectionView(_ collectionView: NSCollectionView, validateDrop info: NSDraggingInfo,
                        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        guard let action = dropAction(for: info), let count = pages?.pageCount else { return [] }
        if dropOperation.pointee == .on {
            let index = proposedIndexPath.pointee.item
            let point = collectionView.convert(info.draggingLocation, from: nil)
            let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
            let gap = PageDrop.gap(onto: index, lowerHalf: frame.map { point.y > $0.midY } ?? false, count: count)
            proposedIndexPath.pointee = IndexPath(item: gap, section: 0) as NSIndexPath
            dropOperation.pointee = .before
        }
        if case .move = action { return .move }
        return .copy
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop info: NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let document, let action = dropAction(for: info), let pdf = pages else { return false }
        let gap = PageDrop.gap(before: indexPath.item, count: pdf.pageCount)
        let before = pdf.pageCount
        switch action {
        case .move(let moved):
            document.movePages(moved, toGap: gap)
            return true
        case .copy(let copied):
            guard let source = PageDrag.document(identifiedBy: copied.document)?.pdf else { return false }
            document.insertPages(from: source, pages: copied.indexSet, atGap: gap)
        case .insertFiles:
            document.insertPages(from: dropReader.read(info).files, atGap: gap)
        }
        selectedPages = IndexSet(integersIn: gap..<(gap + pdf.pageCount - before))
        return true
    }

    /// What dropping `info` does, or nil when the drop is refused.
    private func dropAction(for info: NSDraggingInfo) -> PageDrop.Action? {
        guard let document, pages != nil else { return nil }
        let action = PageDrop.action(for: dropReader.read(info).source, into: document.dragIdentifier,
                                     editingAvailable: document.editingUnavailableReason == nil)
        if case .copy(let copied) = action, PageDrag.document(identifiedBy: copied.document)?.pdf == nil {
            return nil
        }
        return action
    }
}

/// A page and a thumbnail crossing to and from the queue that draws thumbnails. The page is only
/// read there, and the image is handed over whole.
private struct UncheckedPage: @unchecked Sendable { let page: PDFPage }
private struct UncheckedImage: @unchecked Sendable { let image: NSImage }

/// Takes ⌫ and ⌦ to Delete.
private final class PageCollectionView: NSCollectionView {
    override func keyDown(with event: NSEvent) {
        let deleteKeys: Set<Character> = ["\u{7F}", Character(UnicodeScalar(UInt32(NSDeleteFunctionKey))!)]
        if let key = event.charactersIgnoringModifiers?.first, deleteKeys.contains(key) {
            NSApp.sendAction(#selector(DocumentWindowController.deletePages(_:)), to: nil, from: self)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A flow layout of one full-width item per row.
private final class ColumnLayout: NSCollectionViewFlowLayout {
    private static let labelHeight: CGFloat = 18

    override func prepare() {
        if let width = collectionView?.bounds.width {
            itemSize = NSSize(width: max(width - sectionInset.left - sectionInset.right, 40),
                              height: PageSidebar.thumbnailSize.height + Self.labelHeight + 12)
        }
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
    }
}

/// One page: its thumbnail above its label, on a rounded highlight while selected.
private final class PageItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("PageItem")

    let thumbnail = NSImageView()
    let label = NSTextField(labelWithString: "")
    /// The page shown, so a thumbnail drawn later reaches the right item.
    weak var page: PDFPage?

    override func loadView() {
        let view = HighlightView()
        thumbnail.imageScaling = .scaleProportionallyDown
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(thumbnail)
        view.addSubview(label)
        // Full size when the sidebar is wide enough, scaled down to fit a narrower one.
        let fullWidth = thumbnail.widthAnchor.constraint(equalToConstant: PageSidebar.thumbnailSize.width)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            thumbnail.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            thumbnail.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -8),
            fullWidth,
            thumbnail.heightAnchor.constraint(equalToConstant: PageSidebar.thumbnailSize.height),
            label.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.view = view
        imageView = thumbnail
        textField = label
    }

    override var isSelected: Bool {
        didSet { (view as? HighlightView)?.isHighlighted = isSelected }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.image = nil
        page = nil
    }
}

private final class HighlightView: NSView {
    var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isHighlighted else { return }
        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}
