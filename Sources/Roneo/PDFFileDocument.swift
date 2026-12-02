import AppKit
import OSLog
import PDFKit
import RoneoCore
import RoneoPDF

/// A PDF open for viewing and page editing. Page moves, deletes and inserts are undoable and
/// autosave in place, as in Preview. The whole file is read into memory, so the window keeps
/// showing it if the file is replaced mid-write or deleted.
@objc(PDFFileDocument) final class PDFFileDocument: NSDocument {
    /// Posted on the main queue, with the document as object, just before its pages change.
    static let willChangePages = Notification.Name("PDFFileDocumentWillChangePages")
    /// Posted on the main queue, with the document as object, after its pages change.
    static let didChangePages = Notification.Name("PDFFileDocumentDidChangePages")

    private(set) var pdf: PDFDocument?
    /// Names this document in a page drag (`PageDrop.Pages`).
    let dragIdentifier = UUID()
    /// The bytes `pdf` was parsed from, or last written to its file.
    private(set) var data: Data?
    /// True once the pages changed after `data` was read or written.
    private var editedSinceRead = false
    /// The password that unlocked this file, reused when a change on disk reloads it and when
    /// printing unlocks its own copy of `data`.
    private(set) var password: String?
    /// Page and zoom from window restoration, applied once the document is viewable (after unlock).
    private var restoredView: DocumentWindowController.ViewState?
    /// True once the window has shown the document or asked for its password; later `showWindows`
    /// calls (reopening an open file) only bring the window forward.
    private var didPresent = false
    private var passwordSheetIsUp = false
    private var reloadSheetIsUp = false
    private var reload = ReloadGate<DocumentWindowController.ViewState>()
    private var reloadTimer: Timer?
    private var watcher: FileWatcher?
    private static let log = Logger(subsystem: "com.lockyc.roneo", category: "reload")

    /// How long the file must go without changing before it is re-read.
    private static let settleDelay: TimeInterval = 0.1

    private static let pdfType = "com.adobe.pdf"

    override class var autosavesInPlace: Bool { true }
    override class var autosavesDrafts: Bool { false }
    override class var writableTypes: [String] { [pdfType] }
    override class func isNativeType(_ type: String) -> Bool { type == pdfType }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }
    override var isEntireFileLoaded: Bool { true }

    override func read(from url: URL, ofType typeName: String) throws {
        let stamp = FileStamp(of: url)
        try super.read(from: url, ofType: typeName)
        reload.didRead(stamp)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let pdf = PDFDocument(data: data) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if pdf.isLocked, let password { pdf.unlock(withPassword: password) }
        self.pdf = pdf
        self.data = data
        editedSinceRead = false
    }

    // MARK: Saving

    /// The bytes `data(ofType:)` last produced, for `writeSafely` to keep once they are written.
    private var lastWritten: Data?

    override func data(ofType typeName: String) throws -> Data {
        guard let data = pdf?.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        lastWritten = data
        return data
    }

    /// A write to the document's own file becomes what was read, so the gate ignores the change
    /// it causes on disk and Print sends the written bytes.
    override func writeSafely(to url: URL, ofType typeName: String,
                              for saveOperation: NSDocument.SaveOperationType) throws {
        lastWritten = nil
        try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
        guard url == fileURL else { return }
        if let lastWritten {
            data = lastWritten
            editedSinceRead = false
        }
        lastWritten = nil
        reload.didRead(FileStamp(of: url))
    }

    /// While the file has changed on disk and the gate is settling or the "changed on disk" sheet
    /// is up, a periodic autosave is skipped, so NSDocument's own changed-file alert never
    /// competes with the sheet; Keep My Changes saves explicitly. The autosave a close or quit
    /// needs is not implicitly cancellable and always runs, so skipping it can't lose edits.
    override func autosave(withImplicitCancellability autosavingIsImplicitlyCancellable: Bool,
                           completionHandler: @escaping (Error?) -> Void) {
        if autosavingIsImplicitlyCancellable, reloadSheetIsUp || reload.isWaiting {
            completionHandler(nil)
            return
        }
        super.autosave(withImplicitCancellability: autosavingIsImplicitlyCancellable,
                       completionHandler: completionHandler)
    }

    /// Close and quit wait while the "changed on disk" sheet is up: its question is answered first,
    /// so NSDocument's own changed-file alert never stacks on it.
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        guard reloadSheetIsUp else {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        guard let shouldCloseSelector, let target = delegate as? NSObject else { return }
        typealias ShouldClose = @convention(c) (NSObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
        let answer = unsafeBitCast(target.method(for: shouldCloseSelector), to: ShouldClose.self)
        answer(target, shouldCloseSelector, self, false, contextInfo)
    }

    /// A blank window has nothing to duplicate, rename, move or revert.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(duplicate(_:)), #selector(rename(_:)), #selector(move(_:)),
             #selector(revertToSaved(_:)), #selector(browseVersions(_:)):
            return !isBlank && super.validateUserInterfaceItem(item)
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// The bytes Print sends: those read or last written until the pages change, then the pages as
    /// edited.
    var printData: Data? {
        editedSinceRead ? pdf?.dataRepresentation() : data
    }

    // MARK: Page editing

    /// Why the pages can't be moved, deleted or inserted; nil when they can.
    var editingUnavailableReason: String? {
        PageEditing.reason(isBlank: isBlank, allowsAssembly: pdf?.allowsDocumentAssembly ?? false,
                           isEncrypted: pdf?.isEncrypted ?? false)
    }

    /// Why pages can't be dragged out to a new PDF; nil when they can.
    var dragOutUnavailableReason: String? {
        guard let pdf else { return editingUnavailableReason }
        return PageEditing.dragOutReason(allowsAssembly: pdf.allowsDocumentAssembly)
    }

    /// Moves `pages` to `gap` (a position in the current order, before the page at that index).
    func movePages(_ pages: IndexSet, toGap gap: Int) {
        guard editingUnavailableReason == nil, let pdf else { return }
        let order = PageOrder.move(pages, toGap: gap, count: pdf.pageCount)
        guard order != Array(0..<pdf.pageCount) else { return }
        let moved = pages.count(where: { $0 >= 0 && $0 < pdf.pageCount })
        reorder(to: order, actionName: moved == 1 ? "Move Page" : "Move Pages")
    }

    /// Deletes `pages`; deleting every page is refused.
    func deletePages(_ pages: IndexSet) {
        guard editingUnavailableReason == nil, let pdf else { return }
        let valid = IndexSet(pages.filter { $0 >= 0 && $0 < pdf.pageCount })
        guard PageEditing.canDelete(selected: valid.count, of: pdf.pageCount) else { return }
        remove(valid, actionName: valid.count == 1 ? "Delete Page" : "Delete Pages")
    }

    /// Inserts copies of `pages` of `source` before the page at `gap`.
    func insertPages(from source: PDFDocument, pages: IndexSet, atGap gap: Int) {
        guard editingUnavailableReason == nil, let pdf,
              pages.contains(where: { $0 >= 0 && $0 < source.pageCount }) else { return }
        let inserted: IndexSet
        pagesWillChange()
        do {
            inserted = try PageCopy.insert(source, pages: pages, into: pdf, at: gap)
        } catch {
            Self.log.error("insert failed: \(error.localizedDescription, privacy: .public)")
            pagesDidChange(edited: false)
            return
        }
        if !inserted.isEmpty {
            let name = Self.insertActionName(inserted.count)
            undoManager?.registerUndo(withTarget: self) { $0.remove(inserted, actionName: name) }
            undoManager?.setActionName(name)
        }
        pagesDidChange(edited: !inserted.isEmpty)
    }

    /// Inserts every page of each of `files`, in order, from `gap` on, as one undoable step, and
    /// returns the indices the pages now occupy.
    @discardableResult
    func insertPages(from files: [PDFDocument], atGap gap: Int) -> IndexSet {
        guard let pdf else { return [] }
        let start = min(max(gap, 0), pdf.pageCount)
        var next = start
        undoManager?.beginUndoGrouping()
        for file in files {
            let before = pdf.pageCount
            insertPages(from: file, pages: IndexSet(integersIn: 0..<file.pageCount), atGap: next)
            next += pdf.pageCount - before
        }
        if next > start { undoManager?.setActionName(Self.insertActionName(next - start)) }
        undoManager?.endUndoGrouping()
        return IndexSet(integersIn: start..<next)
    }

    private static func insertActionName(_ count: Int) -> String {
        count == 1 ? "Insert Page" : "Insert Pages"
    }

    /// Applies `order` (`PageOrder.move`'s direction) and registers its inverse.
    private func reorder(to order: [Int], actionName: String) {
        guard let pdf else { return }
        pagesWillChange()
        PageCopy.reorder(pdf, to: order)
        let inverse = PageOrder.inverse(order)
        undoManager?.registerUndo(withTarget: self) { $0.reorder(to: inverse, actionName: actionName) }
        undoManager?.setActionName(actionName)
        pagesDidChange()
    }

    /// Removes `indices` and registers putting the same page objects back.
    private func remove(_ indices: IndexSet, actionName: String) {
        guard let pdf else { return }
        pagesWillChange()
        let removed = PageCopy.remove(indices, from: pdf)
        undoManager?.registerUndo(withTarget: self) { $0.restore(removed, at: indices, actionName: actionName) }
        undoManager?.setActionName(actionName)
        pagesDidChange()
    }

    /// Puts `pages` back at `indices` (ascending, as `PageCopy.remove` returned them) and registers
    /// removing them again.
    private func restore(_ pages: [PDFPage], at indices: IndexSet, actionName: String) {
        guard let pdf else { return }
        pagesWillChange()
        for (page, index) in zip(pages, indices) { pdf.insert(page, at: min(index, pdf.pageCount)) }
        undoManager?.registerUndo(withTarget: self) { $0.remove(indices, actionName: actionName) }
        undoManager?.setActionName(actionName)
        pagesDidChange()
    }

    private func pagesWillChange() {
        NotificationCenter.default.post(name: Self.willChangePages, object: self)
    }

    /// Follows every `pagesWillChange`; `edited` is false when the pages ended as they were.
    private func pagesDidChange(edited: Bool = true) {
        if edited { editedSinceRead = true }
        NotificationCenter.default.post(name: Self.didChangePages, object: self)
    }

    override func makeWindowControllers() {
        let window = DocumentWindowController()
        addWindowController(window)
        window.printController = PrintController(window: window, document: self)
    }

    private var controller: DocumentWindowController? {
        windowControllers.first as? DocumentWindowController
    }

    /// A document with no PDF: the window a launch or Dock click shows when it opens nothing. A
    /// duplicate has no file yet but is not blank.
    var isBlank: Bool { pdf == nil }

    /// Shows a blank window: the document layout with no PDF and Print disabled. It is never
    /// restored, and opening a PDF closes it.
    static func openBlank() {
        let blank = PDFFileDocument()
        NSDocumentController.shared.addDocument(blank)
        blank.makeWindowControllers()
        blank.controller?.window?.isRestorable = false
        blank.controller?.showEmpty()
        blank.showWindows()
    }

    override func showWindows() {
        super.showWindows()
        if !isBlank {
            for case let blank as PDFFileDocument in NSDocumentController.shared.documents where blank.isBlank {
                blank.close()
            }
        }
        present(restoring: restoredView)
    }

    /// Shows the document in its window, or asks for its password, once: from `showWindows` when
    /// opened, from `restoreState` when window restoration reopens it (which never calls
    /// `showWindows`), whichever comes first.
    private func present(restoring view: DocumentWindowController.ViewState?) {
        guard !didPresent, let pdf, let controller else { return }
        didPresent = true
        watch()
        if pdf.isLocked {
            askForPassword(wrong: false)
        } else {
            controller.display(pdf, restoring: view)
        }
    }

    // MARK: Password

    private func askForPassword(wrong: Bool) {
        guard !passwordSheetIsUp, let window = controller?.window else { return }
        passwordSheetIsUp = true
        let alert = NSAlert()
        alert.messageText = "“\(displayName ?? "This PDF")” is locked"
        alert.informativeText = wrong ? "Wrong password" : "Enter the password to open it."
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.window.animationBehavior = .none
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.passwordSheetIsUp = false
            guard response == .alertFirstButtonReturn else {
                self.close()
                return
            }
            guard let pdf = self.pdf else { return }
            // A reload while the sheet was up may have brought an unencrypted file.
            if pdf.isLocked {
                guard pdf.unlock(withPassword: field.stringValue) else {
                    self.askForPassword(wrong: true)
                    return
                }
                self.password = field.stringValue
            }
            self.controller?.display(pdf, restoring: self.reload.takePreReloadView() ?? self.restoredView)
        }
    }

    // MARK: Reload on change

    /// The file at `fileURL` is watched (`FileWatcher`) from when the document is first shown, and
    /// the watch follows a move of the file.
    override var fileURL: URL? {
        didSet {
            guard fileURL != oldValue else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.watcher != nil else { return }
                self.watch()
            }
        }
    }

    private func watch() {
        watcher?.cancel()
        watcher = fileURL.map { FileWatcher(url: $0) { [weak self] in self?.fileMayHaveChanged() } }
    }

    override func close() {
        watcher?.cancel()
        watcher = nil
        reloadTimer?.invalidate()
        super.close()
    }

    /// Coordinated writes reach the document as a presenter too; both feed the same gate.
    override func presentedItemDidChange() {
        DispatchQueue.main.async { [weak self] in self?.fileMayHaveChanged() }
    }

    /// Re-reads the file once it has stopped changing (`ReloadGate`), keeping the window's page and
    /// zoom; a file that can't be read leaves the last good content on screen, and a deleted one
    /// disables Print.
    private func fileMayHaveChanged() {
        guard let url = fileURL else { return }
        let view = pdf?.isLocked == false ? controller?.viewState : nil
        guard reload.changed(stamp: FileStamp(of: url), size: fileSize, view: view) else { return }
        Self.log.debug("change seen, settling")
        startSettleTimer()
        controller?.printController?.refresh()
    }

    override func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
        DispatchQueue.main.async { [weak self] in self?.fileMayHaveChanged() }
    }

    private var fileSize: Int? {
        guard let path = fileURL?.path else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int
    }

    private func startSettleTimer() {
        reloadTimer?.invalidate()
        reloadTimer = Timer.scheduledTimer(withTimeInterval: Self.settleDelay, repeats: false) { [weak self] _ in
            self?.reloadIfSettled()
        }
    }

    private func reloadIfSettled() {
        reloadTimer = nil
        let settle = reload.settled(size: fileSize, hasUnsavedEdits: isDocumentEdited)
        Self.log.info("settled: \(String(describing: settle), privacy: .public)")
        switch settle {
        case .keepLastContent: return
        case .wait: startSettleTimer()
        case .reload: revertToFile()
        case .askBeforeReload: askBeforeReload()
        }
    }

    /// The file changed on disk under unsaved edits: keep them (writing over the file) or reload.
    /// Either answer settles this version of the file, so the gate doesn't ask about it again.
    private func askBeforeReload() {
        guard !reloadSheetIsUp, let window = controller?.window else { return }
        reloadSheetIsUp = true
        let alert = NSAlert()
        alert.messageText = "“\(displayName ?? "This PDF")” changed on disk"
        alert.addButton(withTitle: "Keep My Changes")
        alert.addButton(withTitle: "Revert")
        alert.window.animationBehavior = .none
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.reloadSheetIsUp = false
            guard response == .alertFirstButtonReturn else {
                self.revertToFile()
                return
            }
            guard let url = self.fileURL else { return }
            self.reload.didRead(FileStamp(of: url))
            _ = self.reload.takePreReloadView()
            if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date {
                // NSDocument refuses to save over a file modified since it last read or wrote it.
                self.fileModificationDate = modified
            }
            self.save(nil)
        }
    }

    /// Re-reads the file for a change on disk; a file that can't be read leaves the last content.
    private func revertToFile() {
        guard let url = fileURL, let fileType else { return }
        let previous = (pdf, data, reload)
        do {
            try revert(toContentsOf: url, ofType: fileType)
        } catch {
            Self.log.error("reload failed, keeping last content: \(error.localizedDescription, privacy: .public)")
            (pdf, data, reload) = previous
        }
    }

    /// Every revert (a change on disk, Revert To ▸ Last Saved, a restored version, NSDocument's own
    /// changed-file alert) shows the content read, at the page and zoom the window had, or asks
    /// for the password when the file read is locked.
    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        let view = pdf?.isLocked == false ? controller?.viewState : nil
        try super.revert(toContentsOf: url, ofType: typeName)
        guard let pdf, let controller, didPresent else { return }
        if pdf.isLocked {
            // The password changed with the file.
            password = nil
            askForPassword(wrong: false)
        } else if !passwordSheetIsUp {
            controller.display(pdf, restoring: reload.takePreReloadView() ?? view)
        }
    }

    // MARK: Restoration

    private static let pageKey = "pageIndex", scaleKey = "scaleFactor", fitKey = "fitsWidth"

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        guard let controller, pdf?.isLocked == false else { return }
        let view = controller.viewState
        coder.encode(view.page, forKey: Self.pageKey)
        coder.encode(Double(view.scale), forKey: Self.scaleKey)
        coder.encode(view.autoScales, forKey: Self.fitKey)
    }

    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)
        if coder.containsValue(forKey: Self.pageKey) {
            restoredView = DocumentWindowController.ViewState(
                page: coder.decodeInteger(forKey: Self.pageKey), point: nil,
                autoScales: coder.decodeBool(forKey: Self.fitKey),
                scale: CGFloat(coder.decodeDouble(forKey: Self.scaleKey)))
        }
        if didPresent {
            if let pdf, !pdf.isLocked, let restoredView { controller?.display(pdf, restoring: restoredView) }
        } else {
            present(restoring: restoredView)
        }
    }
}
