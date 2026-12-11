---
type: architecture
links:
  - rel: covers
    to: Sources
  - rel: see-also
    to: README.md
    note: human-facing counterpart — what roneo is and how to build it
---

# roneo — agent notes

Native macOS PDF viewer with an in-window print bar. Swift package, AppKit, PDFKit, macOS 27+.
Pre-1.0. The repo is public: tracked files carry no hostnames, usernames or machine paths. Read
[docs/architecture.md](docs/architecture.md) before changing the viewer, the print bar or the
print path. Deferred work is in [docs/FOLLOWUPS.md](docs/FOLLOWUPS.md).

## Layout

- `Sources/RoneoCore/` — Foundation only; never AppKit or PDFKit. Every decision the unit tests cover lives here: settings, `Preflight`, `JobBuilder`, `Cups`, `BarChoices`, `BarState`, `FileWatcher`, `FileStamp`, `ReloadGate`, and page editing: `PageOrder`, `ExtractName`, `PageEditing`, `PageDrop`.
- `Sources/RoneoPDF/` — Foundation and PDFKit only; no AppKit views. `PageCopy` holds the page operations (copy, reorder, insert, remove).
- `Sources/Roneo/` — the AppKit executable (Sparkle for updates); no unit tests, so it takes its decisions from the two libraries. `PrintController` owns one window's print bar and takes over the window's `barHeight` placeholder constraint; `PrintBarView` is layout only; `PageSidebar` is the page list and its drag and drop.
- `Tests/RoneoCoreTests/`, `Tests/RoneoPDFTests/` — XCTest, plus Swift Testing property tests
  (`PropertyBased`) in RoneoCoreTests; `swift test` runs both.
- `Support/Info.plist` — bundle template; `just bundle` stamps `VERSION` into it.
- `Support/icon.svg` — icon master; `just icons` renders `AppIcon.icns` and `icon.png`.
- `install.sh` — the curl-pipeable installer (latest release's `roneo.zip`, team ID and
  notarization checked).

## Invariants

- Bundle ID `com.lockyc.roneo`, executable `Roneo`, display name `roneo`; fixed from the first
  release.
- No print setting persists beyond its window: every new window starts from the same fixed
  defaults.
- Unavailable controls are disabled in place with a tooltip saying why; they never move or
  disappear.
- One window per PDF; no tabs.
- Print sends the bytes the window shows to `lp`; `lp` and `lpoptions` run with an empty `HOME`.
  The app never re-renders pages, and every job carries explicit neutral layout options.

## Build, test, verify, branches

- `just test`, `just gate`; `just run` builds and launches `build/roneo.app`.
- Verify UI changes by running the app and looking at it. `just fixtures` (needs `qpdf`) writes the test PDFs to
  `build/fixtures/`. `just perf FILE` prints the median `first-draw-ms` over five launches
  (`RONEO_PERF=1`, see `FirstDrawTimer`).
- **Agents: never bring roneo to the front.** Launch only with `open -g -j -a <app> <file>`, look
  with `winshot`, and never send a print job.
- Every release reads `docs/release-queue.md` first and runs each entry it makes due.
- Branches: `main` + `dev`. Work lands on `dev`; a release fast-forwards `main` from `dev`
  (`git merge --ff-only dev`). Docs-only changes may land on `main` and are forward-merged into
  `dev` immediately.
- Version: the root `VERSION` file is the only source; `just bundle` stamps it into the bundle. A
  release tags `v<VERSION>` and publishes a GitHub release with notes and `roneo.zip`. The release
  interface: `just gate`, `VERSION`, `just bundle` (signs with `APPLE_SIGNING_IDENTITY`, hardened
  runtime, nested Sparkle helpers re-signed; else the keychain's Developer ID, else ad-hoc), the
  `app` and `info_plist` variables, `just sparkle-bin`.
