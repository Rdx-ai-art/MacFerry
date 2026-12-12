import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// Makes an MTP file draggable out of the app (e.g. into Finder). Because the
/// file lives on the device, it is downloaded to a temporary location on export
/// and that URL is handed to the drag session.
struct MTPDraggableFile: Transferable {
    let entry: MTPEntry

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { item in
            let mtpEntry = item.entry
            let safeName = (mtpEntry.name as NSString).lastPathComponent
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("AndroidFilesDrag-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let tempURL = tempDir.appendingPathComponent(safeName)
            try await MTPService.shared.downloadFile(fileId: mtpEntry.id, to: tempURL.path) { _, _ in }
            return SentTransferredFile(tempURL, allowAccessingOriginalFile: true)
        }
    }
}

/// Main file browser view — shows files/folders in grid or list mode.
struct FileBrowserView: View {
    @Environment(AppModel.self) private var model
    @State private var showDeleteConfirmation = false
    @State private var entryToDelete: MTPEntry?
    
    var body: some View {
        @Bindable var model = model
        
        VStack(spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search files…", text: $model.searchText)
                    .textFieldStyle(.plain)
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)
            .padding(.top, 8)
            
            // Content area
            Group {
                if model.connectedDevice == nil {
                    EmptyStateView()
                } else if model.isLoadingFiles {
                    VStack {
                        Spacer()
                        ProgressView("Loading…")
                            .controlSize(.large)
                        Spacer()
                    }
                } else if model.currentEntries.isEmpty && !model.searchText.isEmpty {
                    ContentUnavailableView.search(text: model.searchText)
                } else if model.currentEntries.isEmpty {
                    ContentUnavailableView(
                        "This folder is empty",
                        systemImage: "folder",
                        description: Text("Drag files here from Finder to upload them to your device.")
                    )
                } else {
                    fileContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, location in
                Task { await model.uploadFiles(urls: urls) }
                return true
            } isTargeted: { targeted in
                model.isDropTargeted = targeted
            }
            .overlay {
                if model.isDropTargeted {
                    DropOverlayView()
                }
            }
            
            // Transfer panel (if active)
            if model.showTransferPanel && !model.transfers.isEmpty {
                TransferPanelView()
            }
        }
        .confirmationDialog(
            "Delete \(entryToDelete?.name ?? "")?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let entry = entryToDelete {
                    Task {
                        model.selection = [entry.id]
                        await model.deleteSelected()
                    }
                }
            }
        }
    }
    
    // MARK: - File Content (Grid or List)
    
    @ViewBuilder
    private var fileContent: some View {
        switch model.viewMode {
        case .grid:
            FileGridView(entries: model.currentEntries)
        case .list:
            FileListView(entries: model.currentEntries)
        }
    }
}

// MARK: - File Grid View

struct FileGridView: View {
    let entries: [MTPEntry]
    @Environment(AppModel.self) private var model
    
    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 12)]
    
    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(entries) { entry in
                    if entry.isDirectory {
                        FileGridItem(entry: entry)
                            .onTapGesture(count: 2) {
                                openEntry(entry)
                            }
                            .contextMenu {
                                entryContextMenu(entry)
                            }
                    } else {
                        FileGridItem(entry: entry)
                            .onTapGesture(count: 2) {
                                openEntry(entry)
                            }
                            .contextMenu {
                                entryContextMenu(entry)
                            }
                            .draggable(MTPDraggableFile(entry: entry))
                    }
                }
            }
            .padding()
        }
        .scrollContentBackground(.hidden)
    }
    
    private func openEntry(_ entry: MTPEntry) {
        if entry.isDirectory {
            Task { await model.openFolder(entry) }
        } else {
            Task { await model.downloadEntry(entry) }
        }
    }
    
    @ViewBuilder
    private func entryContextMenu(_ entry: MTPEntry) -> some View {
        if entry.isDirectory {
            Button("Open") { Task { await model.openFolder(entry) } }
        } else {
            Button("Download") { Task { await model.downloadEntry(entry) } }
        }
        Divider()
        Button("Open Downloads Folder") {
            NSWorkspace.shared.open(model.downloadDirectory)
        }
        Divider()
        Button("Delete", role: .destructive) { Task { await model.deleteSelected() } }
    }
}

// MARK: - File Grid Item

struct FileGridItem: View {
    let entry: MTPEntry
    @Environment(AppModel.self) private var model
    @State private var isHovered = false
    
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: entry.iconName)
                .font(.system(size: 40))
                .foregroundStyle(entry.iconColor)
                .frame(height: 50)
                .symbolRenderingMode(.hierarchical)
            
            Text(entry.name)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
            
            if !entry.isDirectory {
                Text(entry.sizeFormatted)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovered ? Color.accentColor.opacity(0.1) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel("\(entry.isDirectory ? "Folder" : "File"): \(entry.name)")
        .accessibilityValue(entry.isDirectory ? "" : entry.sizeFormatted)
    }
}

// MARK: - File List View

struct FileListView: View {
    let entries: [MTPEntry]
    @Environment(AppModel.self) private var model
    
    var body: some View {
        Table(entries, selection: Binding(
            get: { Set(model.selection) },
            set: { model.selection = $0 }
        )) {
            TableColumn("Name") { entry in
                HStack(spacing: 6) {
                    Image(systemName: entry.iconName)
                        .foregroundStyle(entry.iconColor)
                        .frame(width: 20)
                    Text(entry.name)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    openEntry(entry)
                }
            }
            .width(min: 150, ideal: 250)
            
            TableColumn("Size") { entry in
                Text(entry.sizeFormatted)
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
            
            TableColumn("Modified") { entry in
                Text(entry.dateFormatted)
                    .foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 160)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: MTPEntry.ID.self) { ids in
            if let id = ids.first, let entry = entries.first(where: { $0.id == id }) {
                if entry.isDirectory {
                    Button("Open") { Task { await model.openFolder(entry) } }
                } else {
                    Button("Download") { Task { await model.downloadEntry(entry) } }
                }
                Divider()
                Button("Open Downloads Folder") {
                    NSWorkspace.shared.open(model.downloadDirectory)
                }
                Divider()
                Button("Delete", role: .destructive) {
                    model.selection = ids
                    Task { await model.deleteSelected() }
                }
            }
        }
    }
    
    private func openEntry(_ entry: MTPEntry) {
        if entry.isDirectory {
            Task { await model.openFolder(entry) }
        } else {
            Task { await model.downloadEntry(entry) }
        }
    }
}

// MARK: - Empty State

struct EmptyStateView: View {
    @Environment(AppModel.self) private var model
    
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cable.coaxial")
                .font(.system(size: 64))
                .foregroundStyle(.quaternary)
            
            Text("No Device Connected")
                .font(.title2)
                .foregroundStyle(.secondary)
            
            Text("Connect your Android device via USB and make sure file transfer (MTP) mode is selected on your phone.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)
            
            Button(action: { Task { await model.scanForDevices() } }) {
                Label("Scan for Devices", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}

// MARK: - Drop Overlay

struct DropOverlayView: View {
    var body: some View {
        ZStack {
            Color.accentColor.opacity(0.08)
            
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 3, dash: [10, 5]))
                .foregroundStyle(Color.accentColor.opacity(0.6))
                .padding(8)
            
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to upload")
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .allowsHitTesting(false)
    }
}