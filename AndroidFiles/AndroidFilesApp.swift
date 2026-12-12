import SwiftUI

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
    }
}