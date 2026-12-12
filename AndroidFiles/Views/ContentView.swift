import SwiftUI

/// Main content view — NavigationSplitView with device sidebar and file browser.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    
    var body: some View {
        @Bindable var model = model
        
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            FileBrowserView()
        }
        .navigationTitle(model.connectedDevice?.friendlyName ?? "AndroidFiles")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button(action: { Task { await model.goBack() } }) {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(model.navigationHistory.isEmpty)
                .help("Go back")
                .keyboardShortcut("[", modifiers: .command)
                
                Button(action: { Task { await model.goForward() } }) {
                    Label("Forward", systemImage: "chevron.right")
                }
                .disabled(model.forwardHistory.isEmpty)
                .help("Go forward")
                .keyboardShortcut("]", modifiers: .command)
                
                Button(action: { Task { await model.goHome() } }) {
                    Label("Home", systemImage: "house")
                }
                .disabled(model.connectedDevice == nil)
                .help("Go to home directory")
            }
            
            ToolbarItemGroup(placement: .principal) {
                BreadcrumbView()
            }
            
            ToolbarItemGroup(placement: .primaryAction) {
                // View mode toggle (grid <-> list)
                Button {
                    model.viewMode = (model.viewMode == .grid) ? .list : .grid
                } label: {
                    Image(systemName: model.viewMode == .grid ? "list.bullet" : "square.grid.2x2")
                }
                .help(model.viewMode == .grid ? "Show items as list" : "Show items as grid")
                
                Button(action: { showNewFolderSheet = true }) {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .disabled(model.connectedDevice == nil)
                .help("Create new folder")
                
                Button(action: { Task { await model.refresh() } }) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.connectedDevice == nil)
                .help("Refresh")
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            NewFolderSheet(name: $newFolderName) {
                Task {
                    await model.createFolder(name: newFolderName)
                    newFolderName = ""
                }
            }
        }
    }
}

// MARK: - Breadcrumb

struct BreadcrumbView: View {
    @Environment(AppModel.self) private var model
    
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(model.path.enumerated()), id: \.element.id) { index, segment in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                
                Button(segment.name) {
                    Task { await model.navigateToSegment(segment) }
                }
                .buttonStyle(.plain)
                .font(index == model.path.count - 1 ? .headline : .subheadline)
                .foregroundStyle(index == model.path.count - 1 ? .primary : .secondary)
            }
        }
    }
}

// MARK: - New Folder Sheet

struct NewFolderSheet: View {
    @Binding var name: String
    let onCreate: () -> Void
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack(spacing: 16) {
            Text("New Folder")
                .font(.headline)
            
            TextField("Folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
                .onSubmit {
                    if !name.isEmpty {
                        onCreate()
                        dismiss()
                    }
                }
            
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                
                Button("Create") {
                    if !name.isEmpty {
                        onCreate()
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 300)
    }
}