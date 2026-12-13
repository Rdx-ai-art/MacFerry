import SwiftUI

/// Sidebar showing connected devices and their storage volumes.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var showHelp = false
    
    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { model.selectedStorageId },
                set: { newValue in
                    if let storageId = newValue as? UInt32 {
                        Task { await model.selectStorage(storageId) }
                    }
                }
            )) {
            Section("Devices") {
                if let device = model.connectedDevice {
                    ConnectedDeviceRow(device: device)
                    
                    // Storage volumes
                    ForEach(device.storages) { storage in
                        StorageRow(storage: storage, isSelected: storage.id == model.selectedStorageId)
                            .tag(storage.id)
                    }
                } else if model.isScanning {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning…")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else if model.discoveredDevices.isEmpty {
                    Text("No device found")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.discoveredDevices) { device in
                        Button {
                            Task { await model.connectToDevice(device) }
                        } label: {
                            Label(device.displayName, systemImage: "app.connected.to.app.baseline.fill")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            Section {
                Button(action: { Task { await model.scanForDevices() } }) {
                    Label("Rescan", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(model.isScanning || model.connectedDevice != nil)
            }
            }
            .listStyle(.sidebar)

            // Settings + Help, pinned to the sidebar's bottom, centered.
            // Icon-only, using the same Liquid Glass button treatment as
            // the toolbar.
            HStack(spacing: 14) {
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.title3)
                }
                .buttonStyle(.glass)
                .help("Settings (⌘,)")
                
                Button {
                    showHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                }
                .buttonStyle(.glass)
                .help("Help & Keyboard Shortcuts")
                Spacer()
            }
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $showHelp) {
            HelpSheet()
        }
        .onAppear {
            model.startMonitoring()
        }
        .onDisappear {
            model.stopMonitoring()
        }
    }
}

// MARK: - Connected Device Row

struct ConnectedDeviceRow: View {
    let device: ConnectedDevice
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "iphone.gen3")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.friendlyName)
                        .font(.headline)
                    Text(device.manufacturer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            // Battery indicator (if available)
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                Text(device.model)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Storage Row

struct StorageRow: View {
    let storage: StorageInfo
    let isSelected: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: storageIcon)
                    .font(.body)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                
                Text(storage.description)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            
            // Storage usage bar
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.2))
                        .frame(height: 4)
                    
                    RoundedRectangle(cornerRadius: 2)
                        .fill(usageColor)
                        .frame(width: geometry.size.width * usageFraction, height: 4)
                }
            }
            .frame(height: 4)
            
            Text("\(storage.freeSpaceFormatted) free of \(storage.maxCapacityFormatted)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
    
    private var storageIcon: String {
        switch storage.storageType {
        case 0x0001: return "internalmemory"       // Fixed ROM
        case 0x0002: return "removable"             // Removable
        default:
            if storage.description.lowercased().contains("sd") {
                return "memorycard"
            }
            return "internalmemory"
        }
    }
    
    private var usageFraction: Double {
        guard storage.maxCapacity > 0 else { return 0 }
        return Double(storage.usedSpace) / Double(storage.maxCapacity)
    }
    
    private var usageColor: Color {
        let fraction = usageFraction
        if fraction > 0.9 { return .red }
        if fraction > 0.75 { return .orange }
        return Color.accentColor
    }
}

// MARK: - Help Sheet

/// Help sheet: keyboard shortcuts + a quick guide to every feature.
/// Opened from the help button at the bottom of the sidebar.
struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Label("Help", systemImage: "questionmark.circle")
                    .font(.title2.bold())
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    sectionHeader("Keyboard Shortcuts")
                    VStack(alignment: .leading, spacing: 8) {
                        shortcut("⌘ [", "Go back")
                        shortcut("⌘ ]", "Go forward")
                        shortcut("⌘ R", "Refresh the current folder")
                        shortcut("⌘ ⇧ R", "Rescan for devices")
                        shortcut("⌘ ⇧ N", "New folder")
                        shortcut("⌘ ,", "Settings")
                        shortcut("Delete", "Delete the selection (asks first)")
                        shortcut("↑ ↓ ← →", "Move the selection")
                        shortcut("⇧ + arrows", "Extend the selection")
                        shortcut("Return", "Open the selected folder")
                        shortcut("Esc", "Clear the selection")
                        shortcut("⌘ + click", "Add or remove one item")
                        shortcut("⇧ + click", "Select a range")
                        shortcut("Drag on empty space", "Rubber-band select (grid view)")
                        shortcut("Double-click", "Open a folder / download a file")
                    }

                    Divider()

                    sectionHeader("Features")
                    VStack(alignment: .leading, spacing: 12) {
                        feature("Connect", "Plug your Android phone in over USB and choose File transfer (MTP) mode on it. It shows up in the sidebar and connects automatically.")
                        feature("Browse", "Double-click a folder to open it. Use the breadcrumb, the back/forward buttons, or Home to move around.")
                        feature("Views & sorting", "Switch between grid and list with the toolbar toggle. In list view, click a column header (Name, Date Modified, Size, Kind) to sort; click again to reverse.")
                        feature("Selecting", "⌘-click to add or remove items, ⇧-click for a range, Shift+arrows to grow the selection, or drag a rubber-band box in grid view.")
                        feature("Copy to your Mac", "Drag files or folders onto Finder to copy them out. Folders are copied as complete trees, and a multi-selection drags everything selected.")
                        feature("Upload to your phone", "Drag files from Finder into the app to upload them into the current folder.")
                        feature("Right-click", "Open, download, rename, or delete any item. Deleting always asks for confirmation.")
                        feature("Search", "The search field filters the current folder as you type.")
                        feature("Download location", "Downloaded files are saved to the folder you pick in Settings.")
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 480, height: 560)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.secondary)
    }

    private func shortcut(_ keys: String, _ description: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(keys)
                .font(.system(.callout, design: .rounded).weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: 160, alignment: .leading)
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func feature(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}