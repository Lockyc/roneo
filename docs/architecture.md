---
type: architecture
links:
  - rel: part-of
    to: CLAUDE.md
    note: CLAUDE.md points here before changing the viewer, the print bar or the print path
  - rel: covers
    to: Sources
---

# Architecture

roneo is a PDF viewer whose print controls sit in the window, so printing single- or
double-sided at 100% scale is one click, not a trip through the system print dialog. It prints
the file itself, so 100% is exact.

## Targets

- `RoneoCore` — Foundation only. Print-job decisions: settings and their defaults, preflight,
  the `lp` arguments (double-sided binding included), page ranges, CUPS queries and job state,
  the bar's display choices (`BarChoices`) and which printer it is on and why Print is blocked
  (`BarState`); and when an open file may have changed on disk (`FileWatcher`), whether it did
  (`FileStamp`) and when it is re-read (`ReloadGate`); and page editing: the order after a move
  (`PageOrder`), the name of a PDF made from dragged-out pages (`ExtractName`), when pages can be
  edited and deleted and where the view goes after a delete (`PageEditing`), and what a drop on
  the sidebar does (`PageDrop`).
- `RoneoPDF` — Foundation and PDFKit. Document facts the print path needs: first-page
  orientation, print permission, and the file `lp` receives (`PrintableFile`); and page
  operations on a `PDFDocument`: copy, reorder, insert and remove (`PageCopy`).
- `Roneo` — the AppKit executable: document, window, viewer, page sidebar and print bar. `PrinterDirectory`
  reads the printer list for every window; `PrintController` drives one window's bar (controls,
  Print, job polling); `PrintBarView` is layout only. It holds no decision the unit tests should cover; those live in the two libraries.

## Viewer

An AppKit document-based app (`NSDocument`) hosts PDFKit's `PDFView`: continuous
vertical scroll, a page sidebar (⌥⌘2; see Pages), zoom (actual size ⌘0, fit width, ⌘+ and ⌘−),
Find (⌘F, ⌘G), page up and down, and go-to-page (⌥⌘G).

- One window per document. Automatic window tabbing is off. A launch or Dock click that opens
  and restores nothing shows a blank window (`PDFFileDocument.openBlank`), never the Open panel.
- Window restoration reopens what was open at quit at the same page and zoom (viewing state, not
  print state); Open Recent reopens a file at its first page.
- PDF is declared as a Default-rank document type with the Editor role. "Make roneo the default PDF viewer" calls
  `NSWorkspace.setDefaultApplication(at:toOpen:)`; once roneo is the default the item
  is disabled with "roneo is the default PDF viewer".
- The view reloads when the file changes on disk, keeping page and zoom, so a regenerated sheet
  reprints without reopening. A deleted file stays on screen as last read. With unsaved page
  edits (`ReloadGate.Settle.askBeforeReload`), a sheet asks instead: "“<doc>” changed on disk",
  Keep My Changes (saves over the file) or Revert (reloads it). roneo's own saves never reload.

## Pages

The sidebar (`PageSidebar`) lists one thumbnail per page with its label beneath, in a single column. Click selects and shows a page; ⌘-click and ⇧-click select several. With one page selected, the selection follows the page in view.

- Reorder: drag the selected thumbnails within the sidebar; an insertion line shows the gap (`PageOrder.move`).
- Delete: ⌫ or Edit → Delete while the sidebar has focus. Deleting every page is refused (`PageEditing.canDelete`), and the view keeps the nearest surviving page (`PageEditing.indexAfterDelete`).
- Drag out: to the Finder or any app taking files writes one new PDF of the selected pages in document order, named by `ExtractName` (`<doc> (page 3).pdf`, `<doc> (pages 3–4).pdf`, `<doc> (pages 1–3, 5).pdf`). The receiving app picks the folder and sets the name apart from a file already there.
- Drag between roneo windows copies the pages into the target at the drop gap; a drag within one window moves them.
- Drop from the Finder: a PDF dropped on the sidebar inserts all its pages at the gap. A password-protected PDF, one that forbids page changes, or a non-PDF is refused (`PageDrop.action`).
- Undo and redo go through the document's undo manager: "Move Page(s)", "Delete Page(s)", "Insert Page(s)". Pages are moved, not copied, within a document (`PageCopy.reorder`), so annotations survive.
- Saving: page edits autosave in place, as Preview does (`autosavesInPlace`). File gains Duplicate (⇧⌘S), Rename…, Move To… and Revert To ▸ (Browse All Versions…), the `NSDocument` standard actions.
- When editing is unavailable (`PageEditing.reason`), the sidebar stays, every editing affordance is disabled, nothing is dropped, and the sidebar's tooltip gives the reason: the PDF forbids document assembly ("This PDF doesn't allow page changes"), or it is encrypted ("roneo can't save page changes to an encrypted PDF": a write would strip the encryption), or the window is blank ("Open a PDF to change its pages"). Drag out is unavailable only when the PDF forbids assembly (`PageEditing.dragOutReason`).
- Print sends the document as edited (`PDFFileDocument.printData`) once pages have changed, and the bytes last read or written before that; pages are never re-rendered, so 100% stays exact.

## Print bar

A strip across the full width of each document window, above the sidebar and the page, always
visible:

```
Printer [name        ▾]  Paper [ ▾]  Type [ ▾]  Tray [ ▾]       │ Copies [1 ⌃⌄]
  Pages [All|Current|Range] [___]  Sides [Single|Double]  Scale [100%|Fit]  Colour [Colour|Grey]  │ [   Print   ]
```

- The settings are a grid with the labels trailing-aligned in their own columns. When the window
  is too narrow for two rows they reflow to four, two pairs to a row; the window's minimum width
  is the four-row bar (`PrintBarView.minimumWidth`).
- The bar never moves while the view scrolls: the Current segment keeps one width per document,
  sized for its largest page number (`PrintBarView.setCurrentPage`).

Every control shows a setting the job will use; a job never carries a setting the bar did not
show. Defaults, identical for every new window:

| Control | Default |
|---|---|
| Printer | the system default printer |
| Sides | the printer's default |
| Scale | 100% |
| Pages | All |
| Copies | 1 |
| Paper, Type, Tray, Colour | the printer's defaults |

- The second row is built from the selected printer's own options. A control whose option the
  printer lacks stays in place, disabled, with a tooltip naming why ("This printer can't print
  double-sided").
- Double binds on the long edge: `two-sided-long-edge` when the first page is portrait,
  `two-sided-short-edge` when it is landscape; mixed documents follow the first page. Short-edge
  is not a separate choice.
- The bar's state lives with its window: it keeps what was chosen until the window closes, and a
  new window starts from the defaults. Changing printer resets Paper, Type, Tray and Colour to
  the new printer's defaults and keeps Sides, Scale, Pages and Copies where the new printer
  supports them. Nothing is persisted across windows, documents or launches.
- Fit shrinks or grows each page to the printable area. Current is the page shown in the view,
  named in its segment ("Current (4)").
- File → Print and the Print button send the job immediately with the bar's settings; neither
  has a shortcut. ⌘P opens "Print with System Dialog…", which covers anything the bar does not.
- After sending, the right end of the bar shows the job's state from CUPS (`JobState.text`:
  "Sent · 3 pages", "Sent · page 4", "Printing", "Done", "Didn't print: …", "Couldn't find the
  job (…)") until the next print.

## Print path

The bytes the window shows go to CUPS (from a scratch copy, deleted once `lp` returns),
equivalent to `lp -d <printer> -n <copies> -o sides=… -o print-scaling=none|fit
-o page-ranges=… -o PageSize=… -o MediaType=… -o InputSlot=… -o ColorModel=… -t <document name>`,
with no `MediaType` for `JobBuilder.anyMediaType`. Pages are never
re-rendered by the app, so 100% is byte-exact; page ranges go ascending and merged. The printer
list and each printer's options come from CUPS (destinations and the printer's PPD or IPP
attributes); a CUPS query is cut off after `ProcessRunner.timeout`, `lp` after
`PrintSubmitter.timeout`. The app is not
sandboxed.

- Every job carries the bar's options plus explicit neutral values for each layout-changing
  option: `number-up=1`, no fit-to-page at 100%, all sides of `page-set`, no mirror.
- User-saved defaults never apply: the CUPS client runs with `HOME` pointed at an empty
  directory, so `~/.cups/lpoptions` cannot change size or layout. The driver's own quality
  defaults (resolution, toner save) pass through untouched.

## Locked and no-print PDFs

A password-protected PDF prompts for the password to view. Printing sends an unlocked copy,
which stays vector and exact at 100%. A PDF encrypted only for permissions prints from its own
bytes. A PDF whose
permissions forbid printing keeps Print disabled with the tooltip "This PDF doesn't allow
printing".
