# AndroidFiles

A native macOS app for transferring files between your Mac and Android device over USB (MTP protocol). Built with SwiftUI and the Liquid Glass design language.

## Features

- **USB file transfer** — browse, upload, and download files over MTP (Media Transfer Protocol)
- **Drag & drop** — drag files from Finder directly into the app to upload them to your phone
- **Grid & List views** — switch between icon grid and detailed list
- **Multi-storage support** — browse internal storage and SD card separately
- **Transfer progress** — real-time progress bar with speed and ETA
- **Folder navigation** — breadcrumb navigation, create/delete/rename folders
- **Search** — filter files in the current folder
- **Auto-detect** — automatically finds connected Android devices

## Requirements

- macOS 26.0 or later
- An Android device with USB file transfer (MTP) mode enabled
- libusb (installed via Homebrew: `brew install libusb`)

## Building

```bash
cd AndroidFiles
xcodegen generate
xcodebuild -project AndroidFiles.xcodeproj -scheme AndroidFiles -configuration Debug build
```

Or open `AndroidFiles.xcodeproj` in Xcode and hit Cmd+R.

## Usage

1. Connect your Android device via USB
2. On your phone, select **File Transfer / MTP** mode (usually appears as a notification)
3. The app will auto-detect the device and show its storage volumes
4. Browse files, drag files from Finder to upload, double-click files to download

## Project Structure

```
AndroidFiles/
├── project.yml                  # XcodeGen project specification
├── AndroidFiles.xcodeproj/      # Generated Xcode project
├── AndroidFiles/
│   ├── AndroidFilesApp.swift    # App entry point + menu commands
│   ├── Models/
│   │   └── Models.swift         # Data models (Device, Entry, Transfer)
│   ├── Services/
│   │   ├── MTPService.swift     # libmtp C wrapper (async/await)
│   │   └── AppModel.swift       # Central state management (@Observable)
│   ├── Views/
│   │   ├── ContentView.swift    # Main NavigationSplitView + toolbar
│   │   ├── SidebarView.swift    # Device list + storage volumes
│   │   ├── FileBrowserView.swift # File grid/list + drag-drop
│   │   └── TransferPanelView.swift # Transfer progress panel
│   └── Resources/
│       ├── Info.plist
│       └── Assets.xcassets/
└── libmtp/
    ├── include/                 # libmtp headers + module map
    └── lib/libmtp.a            # Pre-built static library
```

## Architecture

- **MTPService** — wraps libmtp's C API with Swift async/await. All libmtp calls are serialized on a dedicated dispatch queue (libmtp is not thread-safe). Progress callbacks bridge C → Swift via an `@unchecked Sendable` context object.
- **AppModel** — `@Observable @MainActor` class that owns all UI state. Calls MTPService and publishes results.
- **Views** — pure SwiftUI, no AppKit bridging needed. Uses `NavigationSplitView`, `Table`, `LazyVGrid`, and `.dropDestination` for the native Mac feel.

## Known Limitations

- Upload of entire folder trees (currently files only; folders are created but contents must be dragged individually)
- Drag-from-app-to-Finder (export) is not yet implemented — use double-click or context menu to download
- No app icon yet (uses default)
- Device disconnection is detected on next operation failure, not proactively

## License

libmtp is LGPL-2.1. This app is provided as-is for personal use.