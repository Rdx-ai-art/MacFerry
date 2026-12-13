import SwiftUI

/// Sidebar showing connected devices and their storage volumes.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    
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
                
                if model.connectedDevice != nil {
                    Button(role: .destructive, action: { Task { await model.disconnect() } }) {
                        Label("Disconnect", systemImage: "eject.fill")
                    }
                }
            }
            }
            .listStyle(.sidebar)

            // Settings entry pinned to the sidebar's bottom, centered.
            // Icon-only, using the same Liquid Glass button treatment as
            // the toolbar.
            HStack {
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.title3)
                }
                .buttonStyle(.glass)
                .help("Settings (⌘,)")
                Spacer()
            }
            .padding(.top, 10)
            .padding(.bottom, 18)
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