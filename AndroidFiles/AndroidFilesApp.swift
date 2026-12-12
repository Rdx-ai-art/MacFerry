import SwiftUI
import AppKit

@main
struct AndroidFilesApp: App {
    @State private var model = AppModel()
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .frame(minWidth: 700, minHeight: 450)
        }
        .defaultSize(width: 960, height: 640)
        .windowToolbarStyle(.unified)
        .commands {
            // File menu
            CommandGroup(replacing: .newItem) {
                Button("New Folder…") {
                    // Handled via toolbar button
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.connectedDevice == nil)
            }
            
            CommandGroup(after: .sidebar) {
                Button("Refresh") {
                    Task { await model.refresh() }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(model.connectedDevice == nil)
                
                Divider()
                
                Button("Scan for Devices") {
                    Task { await model.scanForDevices() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            
            // View menu
            CommandGroup(replacing: .toolbar) {
                Picker("View Mode", selection: $model.viewMode) {
                    Label("Grid", systemImage: "square.grid.2x2")
                    Label("List", systemImage: "list.bullet")
                }
                .pickerStyle(.inline)
            }
            
            // Edit menu additions
            CommandGroup(after: .pasteboard) {
                Button("Delete Selected") {
                    Task { await model.deleteSelected() }
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(model.selection.isEmpty)
            }
        }
        
        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

// MARK: - Settings

/// Preferences window (Cmd+,) — currently the download location.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    
    var body: some View {
        Form {
            Section {
                LabeledContent("Save downloads to") {
                    Text(model.downloadDirectory.path)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Choose…") { chooseFolder() }
                    Button("Open in Finder") { NSWorkspace.shared.open(model.downloadDirectory) }
                    Button("Reset to Downloads") { resetToDownloads() }
                }
            } header: {
                Text("Download Location")
            } footer: {
                Text("Files you download from your device are saved to this folder.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding()
    }
    
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where downloaded files will be saved"
        if panel.runModal() == .OK, let url = panel.url {
            model.setDownloadDirectory(url)
        }
    }
    
    private func resetToDownloads() {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        model.setDownloadDirectory(downloads)
    }
}