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
            // Replace the system About panel with the custom MacFerry-branded
            // one (wordmark + tagline, which the standard panel can't render).
            CommandGroup(replacing: .appInfo) {
                Button("About MacFerry") {
                    AboutWindowPresenter.show()
                }
            }
            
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
                    model.requestDeleteSelected()
                }
                .keyboardShortcut(.delete, modifiers: [])
                // Disabled while the confirmation is up so the Delete key
                // belongs to the dialog's own Delete button (no re-queue race).
                .disabled(model.selection.isEmpty || !model.pendingDeletion.isEmpty)
            }

            // Go menu — navigation with the Finder-standard shortcuts.
            CommandMenu("Go") {
                Button("Back") {
                    Task { await model.goBack() }
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(model.navigationHistory.isEmpty)

                Button("Forward") {
                    Task { await model.goForward() }
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(model.forwardHistory.isEmpty)
            }
            // Preferences as a hand-rolled window so its chrome matches the
            // main app (navy body, transparent title bar) exactly.
            CommandGroup(after: .appInfo) {
                Button("Settings…") {
                    SettingsWindowPresenter.show(model: model)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

/// Cached, chrome-matched preferences window (Cmd+, / sidebar gear).
@MainActor
enum SettingsWindowPresenter {
    private static var window: NSWindow?

    static func show(model: AppModel) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environment(model))
            let w = NSWindow(contentViewController: hosting)
            w.styleMask = [.titled, .closable]
            w.title = "MacFerry Settings"
            FerryWindowChrome.apply(w)
            w.isReleasedWhenClosed = false
            w.setContentSize(hosting.view.fittingSize)
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Settings

/// Preferences window (Cmd+,) — currently the download location.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    
    var body: some View {
        Form {
            Section {
                Button("Show Tutorial…") {
                    model.restartOnboarding()
                    // Close the Settings window so it doesn't overlap the tour.
                    for w in NSApp.windows where w.title.localizedCaseInsensitiveContains("Settings") {
                        w.close()
                    }
                    // Surface the tour on the main window and bring it forward.
                    if let main = NSApp.windows.first(where: { $0.title == "MacFerry" && $0.isVisible }) {
                        main.makeKeyAndOrderFront(nil)
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
            } header: {
                Text("Getting Started")
            } footer: {
                Text("Replay the welcome tour whenever you like.")
            }
            
            Section {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { model.updatesAutoCheck },
                    set: { model.updatesAutoCheck = $0 }
                ))
                HStack {
                    Button("Check for Updates Now") { model.updateChecker.check(manual: true) }
                    Text(updateStatusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("MacFerry checks GitHub Releases for newer builds.")
            }
            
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
        .scrollContentBackground(.hidden)
        .background(FerryPalette.panelDark)
        .preferredColorScheme(.dark)
        .ignoresSafeArea(edges: .top)
        .frame(width: 520)
        .padding(.top, 34)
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
    
    private var updateStatusText: String {
        switch model.updateChecker.state {
        case .idle, .checking: return "Checking…"
        case .upToDate: return "Up to date."
        case .available(let r): return "v\(r.version) available."
        case .failed(let m): return m
        }
    }
}