import SwiftUI

/// Main content view — NavigationSplitView with device sidebar and file browser.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    
    var body: some View {
        @Bindable var model = model
        
        ZStack {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 252, ideal: 266, max: 340)
                .scrollContentBackground(.hidden)
                .background(FerryPalette.navy)
        } detail: {
            FileBrowserView()
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button(action: { Task { await model.goBack() } }) {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(model.navigationHistory.isEmpty)
                .help("Go back (⌘[)")
                
                Button(action: { Task { await model.goForward() } }) {
                    Label("Forward", systemImage: "chevron.right")
                }
                .disabled(model.forwardHistory.isEmpty)
                .help("Go forward (⌘])")
                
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
                .accessibilityLabel(model.viewMode == .grid ? "Switch to list view" : "Switch to grid view")
                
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
                
                Button {
                    model.showTransferPanel.toggle()
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
                .help(model.showTransferPanel ? "Hide transfer panel" : "Show transfer panel")
                .accessibilityLabel("Transfers")
            }
        }
        .navigationTitle("")
        .safeAreaInset(edge: .top, spacing: 0) {
            if let error = model.lastError {
                ErrorBanner(message: error) { model.dismissError() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.lastError)
        .sheet(isPresented: $showNewFolderSheet) {
            NewFolderSheet(name: $newFolderName) {
                Task {
                    await model.createFolder(name: newFolderName)
                    newFolderName = ""
                }
            }
        }

        if !model.hasSeenOnboarding {
            OnboardingView(onFinish: { model.completeOnboarding() })
                .transition(.opacity)
                .zIndex(10)
        }
        }
        .animation(.easeInOut(duration: 0.4), value: model.hasSeenOnboarding)
        .background(WindowChromeHider(active: !model.hasSeenOnboarding))
        // Hairline separating the toolbar band from the content panes.
        .safeAreaInset(edge: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 1)
        }
        // Update changelog sheet lives at the window root so it always presents.
        .sheet(isPresented: Binding(
            get: { model.updateChecker.shouldOpenSheet },
            set: { model.updateChecker.shouldOpenSheet = $0 }
        )) {
            UpdateSheet()
        }
        .onAppear {
            if model.updatesAutoCheck { model.updateChecker.check() }
            // Test hook: force the changelog sheet open on launch.
            if UserDefaults.standard.bool(forKey: "MacFerryForceUpdateSheet") {
                model.updateChecker.shouldOpenSheet = true
            }
        }
    }
}

// MARK: - Breadcrumb

/// Toolbar breadcrumb. Finder-style: the full path when it is short,
/// otherwise the first segment, an ellipsis, and the deepest two. Sizes to
/// its content (never clips) and stays on one line.
struct BreadcrumbView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            if model.path.isEmpty {
                // No device connected — a muted placeholder keeps the pill
                // from collapsing into an empty, squeezed sliver.
                Text("No Device")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if model.path.count <= 4 {
                ForEach(Array(model.path.enumerated()), id: \.element.id) { index, segment in
                    if index > 0 { chevron }
                    segmentButton(segment, isCurrent: index == model.path.count - 1)
                }
            } else {
                segmentButton(model.path[0], isCurrent: false)
                chevron
                Text("⋯")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                ForEach(Array(model.path.suffix(2).enumerated()), id: \.element.id) { offset, segment in
                    chevron
                    segmentButton(segment, isCurrent: offset == 1)
                }
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }

    private func segmentButton(_ segment: PathSegment, isCurrent: Bool) -> some View {
        Button(segment.name) {
            Task { await model.navigateToSegment(segment) }
        }
        .buttonStyle(.plain)
        .font(isCurrent ? .headline : .subheadline)
        .foregroundStyle(isCurrent ? .primary : .secondary)
        .lineLimit(1)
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

// MARK: - Error Banner

/// Non-modal banner surfacing `AppModel.lastError` at the top of the window.
/// Dismissible; updates in place so recurring errors don't stack modal alerts.
struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .lineLimit(2)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.orange.opacity(0.14))
        .overlay(Divider(), alignment: .bottom)
    }
}