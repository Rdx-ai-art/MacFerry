<h1 align="center"><span style="color:currentColor">Mac</span><span style="color:#1070F0">Ferry</span> ⛴️</h1>

<div align="center">

<img src="screenshots/logo.png" width="120" alt="MacFerry logo" />

**Android File Transfer for macOS — over USB, at native speed.**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-lightgrey)
![Arch](https://img.shields.io/badge/arch-arm64-orange)

</div>

> **All aboard MacFerry—the easiest way to shuttle files between your Mac and Android with a simple drag and drop. Just plug in your device and glide your photos, music, and documents right across the dock!**
> 
![Main grid view with connected device](screenshots/main-grid.png)

A native SwiftUI app that browses and moves files between your Mac and any
Android phone over **USB MTP** — grid or list view, two-way drag & drop, live
transfer progress, rename/delete with confirmation, an in-app guided tour, and
automatic update checks against GitHub Releases. No cables-of-doom drivers, no
phone software beyond enabling MTP mode.

> **Built on vendored libmtp** (statically linked) — the app bundle is
> self-contained; no Homebrew, no kernel extensions, no companion daemon.

## Features

- **Auto-detects devices** — polls USB every 5 s; the phone shows up in the
  sidebar the moment you plug it in and pick *File transfer (MTP)* mode.
  Disconnects are detected proactively, not on the next failed operation.
- **Browse storage volumes** — internal storage and SD card side by side, with
  free-space bars per volume.
- **Grid & list views** — icon grid or a Finder-style sortable table (Name /
  Date Modified / Size / Kind); click a column header to sort, again to reverse.
- **Selection the Mac way** — ⌘-click to add/remove, ⇧-click for ranges,
  Shift+arrows to grow, rubber-band marquee select in grid view.
- **Two-way drag & drop** — drag Finder files into the app to upload into the
  current folder; drag app items onto Finder to copy them out (folders travel
  as complete trees).
- **Downloads with a live panel** — double-click or right-click → *Download*
  saves into your chosen folder; the Transfers panel shows per-file progress,
  speed and completion state.
- **Tidy-up tools** — create folders, rename, delete (always with a
  confirmation dialog), breadcrumb navigation, back/forward history, home.
- **Search** — filters the current folder as you type (scoped by design).
- **Guided onboarding** — a "Board the ferry" tour on first launch (replayable
  from Settings) with spotlight callouts over real captures of the app.
- **In-app updates** — checks GitHub Releases on launch (toggleable in
  Settings); a sidebar banner appears when a newer build exists, opening a
  changelog sheet with one-click download & install.
- **Keyboard Shortcuts** - check the help(?) pane for all the shortcuts in app.

## Requirements

| Component | Minimum | Notes |
|-----------|---------|-------|
| **Chip** | Apple Silicon (M1+) | Binary is arm64-thin; Intel Macs unsupported |
| **OS** | macOS 26+ | Built against the 26 SDK |
| **Phone** | Any Android with MTP | Select *File transfer* mode when prompted |
| **Cable** | Data-capable USB | Charge-only cables won't enumerate |

## Installation

### From a release (recommended)

1. Download `MacFerry.zip` from [GitHub Releases](../../releases).
2. Unzip and drag **MacFerry.app** into `/Applications`.
3. First launch: the app is ad-hoc signed (not notarized), so right-click →
   **Open** the first time if Gatekeeper complains or open System Settings → Privacy & Security and click Open Anyway( if app is shown as damaged).

### Build from source

```bash
git clone https://github.com/Rdx-ai-art/MacFerry.git
cd MacFerry
xcodegen generate
xcodebuild -project AndroidFiles.xcodeproj -scheme AndroidFiles \
  -configuration Release -derivedDataPath ./build build
open ./build/Build/Products/Release/MacFerry.app
```

libmtp ships prebuilt as a static library under `libmtp/` — nothing else to
install.

## How to use

1. Plug your phone in over USB and choose **File transfer / MTP** on the phone.
2. MacFerry detects it; click the device in the sidebar, then its storage volume.
3. Browse in grid or list view; ⌘/⇧-click or marquee-select files.
4. **Download:** double-click a file, or right-click → *Download*.
   **Upload:** drag Finder files onto the pane. **Export:** drag app items onto Finder.
5. Watch progress in the Transfers panel; open the destination folder anytime
   from its context menu or Settings.
6. New here? The tour walks through all of this on first launch — replay it
   from **Settings → Show Tutorial…** anytime.

## 📸 Screenshots

![Main grid view with connected device](screenshots/main-grid.png)

![List view with sortable columns](screenshots/list-view.png)

![Context menu download + live Transfers panel](screenshots/transfers-context-menu.png)

![Settings — download location](screenshots/settings-download-location.png)

## Project structure

```
MacFerry/
├── project.yml                      # XcodeGen spec (product name MacFerry)
├── AndroidFiles.xcodeproj/          # Generated project
├── AndroidFiles/
│   ├── AndroidFilesApp.swift        # App entry, menu commands, Settings window
│   ├── Models/Models.swift          # DeviceInfo / ConnectedDevice / MTPEntry / Transfer
│   ├── Services/
│   │   ├── MTPService.swift         # libmtp C wrapper, serialized queue, progress bridge
│   │   ├── AppModel.swift           # @Observable state: devices, browsing, transfers, updates
│   │   └── UpdateChecker.swift      # GitHub Releases poller + semver compare
│   ├── Views/
│   │   ├── ContentView.swift        # Split view, toolbar hairline, update sheet host
│   │   ├── SidebarView.swift        # Devices list, update banner, branding lockup
│   │   ├── FileBrowserView.swift    # Grid/list, search, drag-drop, context menus
│   │   ├── OnboardingView.swift     # "Board the ferry" tour + spotlight overlays
│   │   ├── UpdateSheet.swift        # Changelog + download/install sheet
│   │   ├── AboutView.swift          # Branded about panel w/ GitHub data
│   │   └── ErrorBanner.swift        # Non-modal error surface
│   └── Resources/Assets.xcassets/   # App icon, accent color, tour captures, avatar
├── libmtp/                          # Vendored headers + static libmtp.a
├── screenshots/                     # README imagery
└── LICENSE                          # MIT
```

## Architecture notes

- **MTPService** serializes every libmtp call on a dedicated queue (libmtp is
  not thread-safe) and bridges C progress callbacks into Swift via an
  `@unchecked Sendable` context. Mid-transfer cancels are deliberately absent:
  aborting an MTP stream wedges the device's USB stack until a physical replug.
- **AppModel** owns all UI state (`@Observable @MainActor`); views stay pure
  SwiftUI (`NavigationSplitView`, `LazyVGrid`, `Table`, `.dropDestination`).
- **Updates** compare the latest GitHub release tag against
  `CFBundleShortVersionString`; installs replace the running bundle in place and
  relaunch through a detached helper that waits for the old PID to exit.

## Known limitations

- Folder-tree upload copies contents file-by-file; deeply nested trees are slow.
- Search is scoped to the current folder only (by design).
- Ad-hoc signed, not notarized — expect a Gatekeeper prompt on first run.
- arm64-only binary; Intel Macs need a local rebuild.

## License

MacFerry is released under the [MIT License](LICENSE).
Bundled **libmtp** remains LGPL-2.1 (vendored static library, unmodified).

## Developer

Built by **[Rdx-ai-art](https://github.com/Rdx-ai-art)** — see the in-app
About panel for links to this repo and recent projects.