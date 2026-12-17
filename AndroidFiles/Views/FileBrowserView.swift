import SwiftUI
import UniformTypeIdentifiers
import AppKit

// MARK: - Drag-out support (AppKit file promises)
//
// Why not SwiftUI's `.draggable`/Transferable: on current macOS a
// FileRepresentation export drops into Finder named after the content type
// ("data", no extension) — suggestedFilename and ProxyRepresentation
// workarounds do not survive a real drop — and the export closure downloads
// the whole remote file during the drag, so pickup lag scales with file size
// (and with two representations declared, it materialized twice).
//
// NSFilePromiseProvider is the documented lazy-export mechanism: Finder asks
// the delegate for the filename (fileNameForType:) and only triggers the
// download when the destination writes the file at drop time
// (writePromiseTo:). Promises cannot ride on NSItemProvider, so the dragging
// session is started from a local NSEvent monitor: rows report their hovered
// file, and a press-and-move past a small threshold on a file row begins a
// promise drag. Clicks, double-clicks and context menus pass through untouched.

/// Disables AppKit focus rings window-wide.
///
/// The file list auto-focuses on every navigation, so its focus ring would
/// animate in each time the user enters or leaves a folder. SwiftUI does
/// not expose `focusRingType`, so set it directly on the view tree.
private func suppressFocusRings() {
    guard let window = NSApp.keyWindow ?? NSApp.windows.first,
          let contentView = window.contentView else { return }
    func walk(_ view: NSView) {
        view.focusRingType = .none
        for sub in view.subviews { walk(sub) }
    }
    walk(contentView)
}

// MARK: - Window affinity probe

/// Boxes the window callback so it can cross the @Sendable async hop.
private final class WindowProbeBridge: @unchecked Sendable {
    var onWindow: (@MainActor (NSWindow) -> Void)?
}

/// Boxes an NSView for capture in the @Sendable async hop.
private final class ViewBox: @unchecked Sendable {
    let view: NSView
    init(_ view: NSView) { self.view = view }
}

/// Reports the NSWindow hosting FileBrowserView to the drag controller, so
/// the registry fallback only resolves events for the window that actually
/// received them. More than one controller instance can exist (a restored
/// duplicate window runs its own monitor), and row frames live in a
/// window-anchored space — without this gate one window's registry could
/// resolve another window's press, or two sessions could compete.
private struct WindowProbe: NSViewRepresentable {
    let bridge: WindowProbeBridge

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        let box = ViewBox(v)
        DispatchQueue.main.async {
            guard let onWindow = bridge.onWindow, let w = box.view.window else { return }
            MainActor.assumeIsolated { onWindow(w) }
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Keeps the drag controller's row-frame registry current.
///
/// Rows report their .global frame on appear, on every geometry change
/// (scroll/resize/re-render) and unregister on disappearance. mouseDown
/// hit-tests these frames when hover state is stale, so a press-drag on
/// a visible file always resolves — no dependence on onHover timing.
private struct RowTracker: ViewModifier {
    let entry: MTPEntry
    let dragController: FileDragController

    func body(content: Content) -> some View {
        content.background(
            GeometryReader { geo in
                RowRegisterView(
                    entry: entry,
                    box: ControllerBox(controller: dragController),
                    frame: geo.frame(in: .global)
                )
                .onDisappear {
                    dragController.unregisterRow(entry)
                }
            }
        )
    }
}

/// Registers a row's frame with the drag controller.
///
/// `.task(id: frame)` re-runs whenever the geometry changes — including the
/// zero-to-real settle after first layout, which onChange alone misses (a
/// row whose frame is already correct when tracking starts never "changes").
/// The controller crosses into the @Sendable task via the Sendable box.
private struct RowRegisterView: View {
    let entry: MTPEntry
    let box: ControllerBox
    let frame: CGRect

    var body: some View {
        Color.clear
            .task(id: frame) {
                box.controller.registerRow(entry, frame: frame)
            }
    }
}

/// Per-drag promise delegate: supplies the real filename and downloads the
/// remote file only when the drop destination asks for it.
final class MTPFilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    let entry: MTPEntry
    /// Shared model — lets the drop-time write register as a tracked transfer
    /// so drag-to-Finder exports show up in the transfer panel like downloads.
    weak var model: AppModel?
    /// True once the write (or its failure) has been reported back to AppKit.
    /// Benign to race: it only gates pruning of finished delegates.
    private(set) var isDone = false

    init(entry: MTPEntry, model: AppModel?) {
        self.entry = entry
        self.model = model
    }

    func filePromiseProvider(_ sender: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (entry.name as NSString).lastPathComponent
    }

    func filePromiseProvider(_ sender: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        // AppKit's completion handler is contractually safe to call from any
        // thread; box it so capturing it in the @Sendable Task satisfies
        // Swift 6 region isolation.
        let completion = SendableCompletion(completionHandler)
        let entry = self.entry
        let model = self.model
        Task {
            do {
                if let model {
                    // Route through the model so the export is tracked in the
                    // transfer panel (progress + completion), like a download.
                    try await model.exportEntry(entry, to: url)
                } else if entry.isDirectory {
                    // Fallback (no model): download directly, untracked.
                    try await MTPService.shared.downloadFolder(
                        folderId: entry.id,
                        storageId: entry.storageId,
                        to: url.path
                    ) { _ in }
                } else {
                    try await MTPService.shared.downloadFile(fileId: entry.id, to: url.path) { _, _ in }
                }
                isDone = true
                completion.call(nil)
            } catch {
                isDone = true
                completion.call(error)
            }
        }
    }
}

/// Box for AppKit completion handlers that are thread-safe by contract but not
/// marked @Sendable.
private final class SendableCompletion: @unchecked Sendable {
    private let handler: (Error?) -> Void
    init(_ handler: @escaping (Error?) -> Void) { self.handler = handler }
    func call(_ error: Error?) { handler(error) }
}

/// Starts file-promise dragging sessions for MTP files.
///
/// All state is main-thread only: the NSEvent monitor and SwiftUI hover
/// callbacks both deliver on the main thread. Kept a plain (non-isolated)
/// class so the monitor closure and view code can use it without hops.
final class FileDragController: NSObject, NSDraggingSource {
    /// File row currently under the mouse, set by row `.onHover`.
    var hoveredEntry: MTPEntry?

    /// The window this controller's view lives in — set by WindowProbe.
    weak var ownedWindow: NSWindow?

    /// Shared model — lets a drag carry the whole current selection
    /// (Finder behavior) when the pressed file is part of a multi-selection.
    weak var appModel: AppModel?

    /// The grid's scroll viewport in the .global (window-anchored,
    /// top-left) space — bounds the marquee and the registry hit-test.
    var contentViewport: CGRect?

    // MARK: Marquee (rubber-band) selection

    /// Published marquee rect in viewport-local coordinates (nil = hidden).
    /// The grid view draws it as an overlay. Main-thread only, like the
    /// rest of this class.
    var onMarqueeChanged: ((CGRect?) -> Void)?
    private var marqueeActive = false
    private var marqueeStart: NSPoint?
    /// Selection at marquee start — the base an ⇧-additive marquee unions
    /// with (a plain marquee replaces).
    private var marqueeBase: Set<MTPEntry.ID> = []

    private var monitor: Any?
    /// Entry captured at mouse-down, so the drag survives fast movement off-row.
    private var pressEntry: MTPEntry?
    private var pressPoint: NSPoint?
    private var sessionActive = false
    /// NSFilePromiseProvider holds its delegate weakly — retain delegates here
    /// until their write completes.
    private var activeDelegates: [MTPFilePromiseDelegate] = []

    // MARK: Row-frame registry (drag-initiation fallback)
    //
    // Frames of the currently visible rows in the SwiftUI .global space
    // (window-anchored, top-left origin — verified against real hover
    // events). Hover state dies whenever the list re-renders under a
    // stationary cursor, which used to make most press-drags resolve to
    // "click only selects". Rows keep their frames registered; mouseDown
    // hit-tests the registry when hover is stale.
    private var rowRegistry: [(entry: MTPEntry, frame: CGRect)] = []

    func registerRow(_ entry: MTPEntry, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        rowRegistry.removeAll { $0.entry.id == entry.id }
        rowRegistry.append((entry, frame))
    }

    func unregisterRow(_ entry: MTPEntry) {
        rowRegistry.removeAll { $0.entry.id == entry.id }
    }

    /// The entry whose registered row contains the point, if any.
    func resolveRow(atGlobalPoint p: NSPoint) -> MTPEntry? {
        for item in rowRegistry where item.frame.contains(p) {
            return item.entry
        }
        return nil
    }

    // MARK: Lifecycle

    /// Install the event monitor (idempotent). Call from onAppear.
    func attach() {
        guard monitor == nil else { return }
        // AppKit delivers local-monitor callbacks on the main thread;
        // assumeIsolated conveys that guarantee. Region isolation forbids
        // capturing non-Sendable values (self, NSEvent) directly in the
        // @MainActor closure, so they cross inside @unchecked Sendable boxes
        // — safe because the closure runs synchronously on this same thread.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            let controllerBox = ControllerBox(controller: self)
            let eventBox = NSEventBox(event: event)
            let swallow = MainActor.assumeIsolated {
                controllerBox.controller.handleOnMain(eventBox.event)
            }
            return swallow ? nil : event
        }
    }

    /// Remove the event monitor. Call from onDisappear.
    func detach() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        marqueeActive = false
        marqueeStart = nil
        marqueeBase = []
    }

    // MARK: Hover

    func setHover(_ entry: MTPEntry, hovering: Bool) {
        if hovering {
            hoveredEntry = entry
        } else if hoveredEntry == entry {
            hoveredEntry = nil
        }
    }

    // MARK: Event handling

    /// Handles one monitor event on the main thread.
    /// Returns true when the event should be swallowed (a drag session started).
    @MainActor
    private func handleOnMain(_ event: NSEvent) -> Bool {
        // While a dragging session runs, its nested loop owns the mouse;
        // let those events pass through untouched.
        if sessionActive { return false }
        switch event.type {
        case .leftMouseDown:
            pressPoint = NSEvent.mouseLocation
            pressEntry = hoveredEntry
            var pGlobal: NSPoint?
            if let window = event.window {
                // The .global registry space is window-anchored top-left
                // (verified), so convert the cursor from screen coords
                // (bottom-left origin) once, here.
                let wf = window.frame
                pGlobal = NSPoint(
                    x: pressPoint!.x - wf.origin.x,
                    y: wf.origin.y + wf.size.height - pressPoint!.y
                )
                if pressEntry == nil, let p = pGlobal,
                   let resolved = resolveRow(atGlobalPoint: p) {
                    // Hover is stale after re-renders under a stationary
                    // cursor; the registry hit-test covers it.
                    pressEntry = resolved
                }
            }
            // Selection on press: a plain click selects the pressed row
            // (grid parity with the list's native press-selection — and
            // press-drags then start from a selected file). ⌘/⇧ clicks are
            // left to the view's tap handling, which owns the anchor state.
            if let appModel,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
               let pressEntry,
               !appModel.selection.contains(pressEntry.id) {
                // Collapse onto the pressed row — but if it is already part
                // of a multi-selection, keep the selection so a drag carries
                // the whole thing (Finder behavior). The click-collapse
                // without dragging is handled natively (list) and by the
                // tap handler (grid).
                appModel.selection = [pressEntry.id]
            }
            // Marquee (rubber-band) selection: a plain or ⇧ click on empty
            // space inside the content viewport starts a drag-select. The
            // plain start also clears the selection (an empty click with no
            // drag is a deselect); ⇧ keeps the current selection as the
            // additive base.
            if let appModel, let p = pGlobal, let vp = contentViewport,
               pressEntry == nil, vp.contains(p) {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags.isEmpty || flags == .shift {
                    marqueeActive = true
                    marqueeStart = p
                    marqueeBase = flags == .shift ? appModel.selection : []
                    appModel.selection = marqueeBase
                }
            }
            return false // clicks, double-clicks and selection: untouched
        case .leftMouseDragged:
            if marqueeActive, let start = marqueeStart, let window = event.window {
                let wf = window.frame
                let mouse = NSEvent.mouseLocation
                let now = NSPoint(
                    x: mouse.x - wf.origin.x,
                    y: wf.origin.y + wf.size.height - mouse.y
                )
                let rect = NSRect(
                    x: min(start.x, now.x),
                    y: min(start.y, now.y),
                    width: abs(now.x - start.x),
                    height: abs(now.y - start.y)
                )
                if let appModel {
                    var sel = marqueeBase
                    for item in rowRegistry where item.frame.intersects(rect) {
                        sel.insert(item.entry.id)
                    }
                    appModel.selection = sel
                }
                if let vp = contentViewport {
                    onMarqueeChanged?(rect.offsetBy(dx: -vp.origin.x, dy: -vp.origin.y))
                }
                return false
            }
            guard let entry = pressEntry, let start = pressPoint else { return false }
            let now = NSEvent.mouseLocation
            let dx = now.x - start.x
            let dy = now.y - start.y
            guard dx * dx + dy * dy > 25 else { return false } // ~5 pt threshold
            pressEntry = nil
            pressPoint = nil
            startSession(with: entry, event: event)
            return true // the dragging session owns the mouse from here
        case .leftMouseUp:
            if marqueeActive {
                marqueeActive = false
                marqueeStart = nil
                marqueeBase = []
                onMarqueeChanged?(nil)
            }
            pressEntry = nil
            pressPoint = nil
            return false
        default:
            return false
        }
    }

    // MARK: Drag session

    @MainActor
    private func startSession(with entry: MTPEntry, event: NSEvent) {
        guard let window = event.window, let contentView = window.contentView else { return }
        sessionActive = true
        defer { sessionActive = false }

        // Drop delegates whose writes finished long ago.
        activeDelegates.removeAll { $0.isDone }

        // Drag the whole selection when the pressed file is part of a
        // multi-selection (Finder behavior); otherwise just the pressed file.
        var draggedEntries: [MTPEntry] = [entry]
        if let model = appModel, model.selection.contains(entry.id), model.selection.count > 1 {
            // Files AND folders — a multi-selection drag copies everything
            // selected (folders arrive as fully populated directory trees).
            let selected = model.currentEntries.filter { model.selection.contains($0.id) }
            if !selected.isEmpty { draggedEntries = selected }
        }

        // Convert the event's window-base position into content-view
        // coordinates by hand. contentView.convert(_:from: nil) empirically
        // ignores the window's screen position here (it behaves as if the
        // window sat at the origin), which threw the preview icon a full
        // window-width to the right. event.locationInWindow plus the view's
        // own geometry are exact.
        let pWinBase = event.locationInWindow
        let cvFrame = contentView.frame
        let pInView: NSPoint
        if contentView.isFlipped {
            pInView = NSPoint(
                x: pWinBase.x - cvFrame.minX,
                y: contentView.bounds.height - (pWinBase.y - cvFrame.minY)
            )
        } else {
            pInView = NSPoint(
                x: pWinBase.x - cvFrame.minX,
                y: pWinBase.y - cvFrame.minY
            )
        }
        let frameRect = NSRect(x: pInView.x - 32, y: pInView.y - 32, width: 64, height: 64)

        // One file promise + dragging item per file; a single session carries
        // them all and the destination writes each one on drop.
        var items: [NSDraggingItem] = []
        for dragged in draggedEntries {
            let delegate = MTPFilePromiseDelegate(entry: dragged, model: appModel)
            activeDelegates.append(delegate)
            let contentType: UTType
            if dragged.isDirectory {
                contentType = .folder
            } else {
                let fileExtension = (dragged.name as NSString).pathExtension
                contentType = UTType(filenameExtension: fileExtension) ?? .data
            }
            let provider = NSFilePromiseProvider(fileType: contentType.identifier, delegate: delegate)
            let item = NSDraggingItem(pasteboardWriter: provider)
            let icon = NSWorkspace.shared.icon(for: contentType)
            icon.size = NSSize(width: 64, height: 64)
            item.setDraggingFrame(frameRect, contents: icon)
            items.append(item)
        }
        // Runs a nested event loop until the drag ends (drop or cancel).
        _ = contentView.beginDraggingSession(with: items, event: event, source: self)
    }

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

}

/// Crosses a non-Sendable reference into a @MainActor closure under region
/// isolation. The closure runs synchronously on the main thread, so the box
/// never actually escapes that thread.
private struct ControllerBox: @unchecked Sendable {
    let controller: FileDragController
}

/// Boxes a non-Sendable NSEvent for the same synchronous crossing.
private struct NSEventBox: @unchecked Sendable {
    let event: NSEvent
}

/// Main file browser view — shows files/folders in grid or list mode.
struct FileBrowserView: View {
    @Environment(AppModel.self) private var model
    @State private var dragController = FileDragController()
    @State private var windowBridge = WindowProbeBridge()
    
    var body: some View {
        @Bindable var model = model
        
        VStack(spacing: 0) {
            // Search bar — only when a device is connected (otherwise the
            // empty state owns the pane and a stray field leaks text cursors).
            if model.connectedDevice != nil {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search files…", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .onChange(of: model.searchText) {
                        model.applySearchFilter()
                    }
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
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Color.primary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)
            }
            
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
            
            // Transfer panel — toggled from the toolbar; auto-shows when a
            // transfer starts. Openable with no transfers (empty state).
            if model.showTransferPanel {
                TransferPanelView()
            }
        }
        // Delete confirmation — a custom overlay (not confirmationDialog) so
        // the Delete key can confirm: Delete/Return confirm, Escape or a click
        // outside cancels.
        .overlay(alignment: .center) {
            DeleteConfirmOverlay()
        }
        // Surface MTP/IO errors — lastError was never displayed before, so
        // failures looked like "nothing happened".
        .alert("Error", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.dismissError() } }
        )) {
            Button("OK", role: .cancel) { model.dismissError() }
        } message: {
            Text(model.lastError ?? "")
        }
        // Rename sheet — opened from the context menus of both views.
        .sheet(item: $model.entryToRename) { entry in
            RenameSheet(entry: entry) { newName in
                Task { await model.renameEntry(entry, to: newName) }
            }
        }
        .onAppear {
            let controller = dragController
            controller.appModel = model
            windowBridge.onWindow = { w in controller.ownedWindow = w }
            controller.attach()
            suppressFocusRings()
        }
        .background(WindowProbe(bridge: windowBridge))
        .onDisappear { dragController.detach() }
    }
    
    // MARK: - File Content (Grid or List)
    
    @ViewBuilder
    private var fileContent: some View {
        switch model.viewMode {
        case .grid:
            FileGridView(entries: model.currentEntries, dragController: dragController)
        case .list:
            FileListView(entries: model.currentEntries, dragController: dragController)
        }
    }
}

// MARK: - Delete Confirmation Key Watcher

/// Watches for the Delete key while the confirmation overlay is visible.
///
/// A local NSEvent monitor sees keyDown before any responder, so the
/// confirmation works no matter which view holds first responder — the
/// file list kept first responder, and both .keyboardShortcut and
/// .onKeyPress on the overlay proved unreliable for this.
private final class DeleteKeyWatcher: @unchecked Sendable {
    /// Called on the main actor when a bare Delete/Forward-Delete arrives.
    var onFire: (@MainActor () -> Void)?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let fire = self.onFire else { return event }
            // 51 = Delete/Backspace, 117 = Fn+Delete (forward delete).
            let bare = event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
            if bare, event.keyCode == 51 || event.keyCode == 117 {
                MainActor.assumeIsolated { fire() }
                return nil // swallow — the dialog owns the Delete key now
            }
            return event
        }
    }

    func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

// MARK: - Delete Confirmation Overlay

/// Alert-style delete confirmation with full keyboard support:
/// Delete or Return confirms, Escape or clicking outside cancels.
struct DeleteConfirmOverlay: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool
    @State private var watcher = DeleteKeyWatcher()

    private var title: String {
        if model.pendingDeletion.count == 1, let name = model.pendingDeletion.first?.name {
            return "Delete \u{201C}\(name)\u{201D}?"
        }
        return "Delete \(model.pendingDeletion.count) items?"
    }

    private func confirm() {
        let entries = model.dequeueDeletion()
        guard !entries.isEmpty else { return }
        Task { await model.performDeletion(entries) }
    }

    private func cancel() {
        model.cancelDeletion()
    }

    var body: some View {
        if model.pendingDeletion.isEmpty {
            EmptyView()
        } else {
            ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { cancel() }

            VStack(spacing: 12) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("The items are deleted from the device. This cannot be undone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Cancel", role: .cancel) { cancel() }
                        .keyboardShortcut(.cancelAction)
                    Button("Delete", role: .destructive) { confirm() }
                        .keyboardShortcut(.defaultAction)
                        // Claim the Delete key at window level while the
                        // dialog is up — focus-independent confirmation.
                        .keyboardShortcut(.delete, modifiers: [])
                }
                .padding(.top, 6)
            }
            .padding(24)
            .frame(width: 380)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
            .focusable()
            .focused($isFocused)
            .onKeyPress { press in
                switch press.key {
                case .delete, .return:
                    confirm()
                    return .handled
                case .escape:
                    cancel()
                    return .handled
                default:
                    return .ignored
                }
            }
            .onAppear {
                watcher.onFire = { confirm() }
                watcher.install()
                DispatchQueue.main.async { isFocused = true }
            }
            .onDisappear {
                watcher.remove()
            }
            }
        }
    }
}

// MARK: - File Grid View

struct FileGridView: View {
    let entries: [MTPEntry]
    let dragController: FileDragController
    @Environment(AppModel.self) private var model
    @FocusState private var isGridFocused: Bool
    @State private var gridWidth: CGFloat = 0
    /// Anchor + cursor of the Shift multi-selection (mouse range-clicks and
    /// Shift+arrows), mirroring the list view's model.
    @State private var selectionAnchor: MTPEntry.ID?
    @State private var selectionCursor: MTPEntry.ID?
    /// Live rubber-band rect (viewport-local) drawn during a marquee drag.
    @State private var marqueeRect: CGRect?

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 12)]

    /// Column count of the adaptive grid, derived from its rendered width,
    /// so ↑/↓ can move the selection by whole rows.
    private var columnCount: Int {
        guard gridWidth > 0 else { return 1 }
        return max(1, Int((gridWidth + 12) / 112))
    }
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(entries) { entry in
                        FileGridItem(entry: entry)
                            .id(entry.id)
                            .onTapGesture(count: 2) {
                                openEntry(entry)
                            }
                            .simultaneousGesture(
                                TapGesture(count: 1).onEnded {
                                    handleGridTap(entry)
                                }
                            )
                            .onHover { hovering in
                                dragController.setHover(entry, hovering: hovering)
                            }
                            .modifier(RowTracker(entry: entry, dragController: dragController))
                            .contextMenu {
                                entryContextMenu(entry)
                            }
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { gridWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, width in
                                gridWidth = width
                            }
                    }
                )
                .padding()
            }
            .scrollContentBackground(.hidden)
            .focusable()
            .focused($isGridFocused)
            .background(
                // Reports the viewport rect (same .global space as the row
                // registry) so the drag controller can tell empty-space
                // clicks inside the grid from clicks outside it.
                GeometryReader { geo in
                    Color.clear.task(id: geo.frame(in: .global)) {
                        let box = ControllerBox(controller: dragController)
                        box.controller.contentViewport = geo.frame(in: .global)
                    }
                }
            )
            .overlay(alignment: .topLeading) {
                // Rubber-band marquee rect (viewport-local coordinates,
                // published by the drag controller during the drag).
                if let m = marqueeRect {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.15))
                        .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 1))
                        .frame(width: max(0, m.width), height: max(0, m.height))
                        .offset(x: m.minX, y: m.minY)
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                dragController.onMarqueeChanged = { rect in marqueeRect = rect }
                // Auto-focus so arrow keys work without clicking first, and
                // focus is restored after navigation reloads the grid.
                DispatchQueue.main.async {
                    isGridFocused = true
                    suppressFocusRings()
                }
            }
            .onDisappear {
                dragController.onMarqueeChanged = nil
            }
            .onKeyPress { press in
                handleKeyPress(press, proxy: proxy)
            }
            .onChange(of: model.selection) { _, newSel in
                // A plain click selects one item — rebase the Shift range
                // on it; an empty selection (empty-space click) forgets the
                // anchor entirely.
                if newSel.count == 1, let id = newSel.first {
                    selectionAnchor = id
                    selectionCursor = id
                } else if newSel.isEmpty {
                    selectionAnchor = nil
                    selectionCursor = nil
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
    
    // MARK: Mouse multi-selection

    /// Single click on a cell: plain = select only this; ⌘ = toggle within
    /// the selection; ⇧ = contiguous range from the anchor to here.
    private func handleGridTap(_ entry: MTPEntry) {
        let ids = entries.map(\.id)
        guard !ids.isEmpty, let targetIdx = ids.firstIndex(of: entry.id) else { return }
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            var sel = model.selection
            if sel.contains(entry.id) { sel.remove(entry.id) } else { sel.insert(entry.id) }
            model.selection = sel
            selectionAnchor = entry.id
            selectionCursor = entry.id
        } else if flags.contains(.shift) {
            let anchorIdx: Int
            if let saved = selectionAnchor, let i = ids.firstIndex(of: saved) {
                anchorIdx = i
            } else if let first = model.selection.compactMap({ ids.firstIndex(of: $0) }).min() {
                anchorIdx = first
            } else {
                anchorIdx = targetIdx
            }
            model.selection = Set(ids[min(anchorIdx, targetIdx)...max(anchorIdx, targetIdx)])
            selectionAnchor = ids[anchorIdx]
            selectionCursor = entry.id
        } else {
            model.selection = [entry.id]
            selectionAnchor = entry.id
            selectionCursor = entry.id
        }
    }

    // MARK: Keyboard navigation (arrows + Enter)

    private func handleKeyPress(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        // ⌘[ / ⌘] navigation — handled here so it also works while the grid
        // has focus, as a backstop to the Go-menu command.
        if press.modifiers.contains(.command) {
            if press.characters == "[" {
                Task { await model.goBack() }
                return .handled
            }
            if press.characters == "]" {
                Task { await model.goForward() }
                return .handled
            }
        }
        switch press.key {
        case .upArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: -columnCount, proxy: proxy)
            } else {
                moveSelection(by: -columnCount, proxy: proxy)
            }
            return .handled
        case .downArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: columnCount, proxy: proxy)
            } else {
                moveSelection(by: columnCount, proxy: proxy)
            }
            return .handled
        case .leftArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: -1, proxy: proxy)
            } else {
                moveSelection(by: -1, proxy: proxy)
            }
            return .handled
        case .rightArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: 1, proxy: proxy)
            } else {
                moveSelection(by: 1, proxy: proxy)
            }
            return .handled
        case .return:
            openSelected()
            return .handled
        case .escape:
            model.selection = []
            selectionAnchor = nil
            selectionCursor = nil
            return .handled
        default:
            return .ignored
        }
    }

    /// Shift+arrow: grow or shrink the contiguous range between the anchor
    /// and the cursor (Finder-style). Delta is in entry-index steps —
    /// ±1 left/right, ±columnCount up/down.
    private func extendSelection(by delta: Int, proxy: ScrollViewProxy) {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        let selIdx = model.selection.compactMap { ids.firstIndex(of: $0) }.sorted()

        // First Shift press with nothing selected: take the boundary item.
        guard !selIdx.isEmpty else {
            let anchorIdx = delta >= 0 ? 0 : ids.count - 1
            selectionAnchor = ids[anchorIdx]
            selectionCursor = ids[anchorIdx]
            model.selection = [ids[anchorIdx]]
            proxy.scrollTo(ids[anchorIdx], anchor: .center)
            return
        }

        let anchorIdx: Int
        if let saved = selectionAnchor, let i = ids.firstIndex(of: saved) {
            anchorIdx = i
        } else {
            anchorIdx = selIdx.first!
        }

        let cursorIdx: Int
        if let saved = selectionCursor, let i = ids.firstIndex(of: saved) {
            cursorIdx = i
        } else if delta > 0 {
            cursorIdx = selIdx.last!
        } else {
            cursorIdx = selIdx.first!
        }

        let newCursor = min(max(cursorIdx + delta, 0), ids.count - 1)
        selectionAnchor = ids[anchorIdx]
        selectionCursor = ids[newCursor]
        model.selection = Set(ids[min(anchorIdx, newCursor)...max(anchorIdx, newCursor)])
        proxy.scrollTo(ids[newCursor], anchor: .center)
    }

    private func moveSelection(by delta: Int, proxy: ScrollViewProxy) {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        // After a multi-selection, a plain arrow moves from the cursor
        // (not an arbitrary Set member).
        let currentId: MTPEntry.ID?
        if let saved = selectionCursor, ids.contains(saved) {
            currentId = saved
        } else {
            currentId = model.selection.first
        }
        guard let currentId, let idx = ids.firstIndex(of: currentId) else {
            // Nothing selected yet: the first arrow press selects an end item.
            let fallback = delta >= 0 ? ids[0] : ids[ids.count - 1]
            model.selection = [fallback]
            selectionAnchor = fallback
            selectionCursor = fallback
            proxy.scrollTo(fallback, anchor: .center)
            return
        }
        let newIdx = min(max(idx + delta, 0), ids.count - 1)
        let newId = ids[newIdx]
        model.selection = [newId]
        selectionAnchor = newId
        selectionCursor = newId
        proxy.scrollTo(newId, anchor: .center)
    }

    /// Enter opens folders only — files are never downloaded implicitly.
    /// Downloading stays explicit: double-click or the context menu.
    private func openSelected() {
        guard let id = model.selection.first,
              let entry = entries.first(where: { $0.id == id }),
              entry.isDirectory else { return }
        Task { await model.openFolder(entry) }
    }

    /// Right-clicking a member of a multi-selection acts on the whole
    /// selection (Finder behavior); otherwise on this entry alone.
    private func contextMenuTargets(for entry: MTPEntry) -> [MTPEntry] {
        if model.selection.contains(entry.id), model.selection.count > 1 {
            return model.currentEntries.filter { model.selection.contains($0.id) }
        }
        return [entry]
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: MTPEntry) -> some View {
        if contextMenuTargets(for: entry).count > 1 {
            Button("Download \(contextMenuTargets(for: entry).count) items") {
                let targets = contextMenuTargets(for: entry)
                Task {
                    for item in targets { await model.downloadEntry(item) }
                }
            }
            Divider()
            Button("Open Downloads Folder") {
                NSWorkspace.shared.open(model.downloadDirectory)
            }
            Divider()
            Button("Delete", role: .destructive) {
                model.requestDelete(contextMenuTargets(for: entry))
            }
        } else if entry.isDirectory {
            Button("Open") { Task { await model.openFolder(entry) } }
            Button("Download") { Task { await model.downloadEntry(entry) } }
            Button("Rename…") { model.entryToRename = entry }
            Divider()
            Button("Open Downloads Folder") {
                NSWorkspace.shared.open(model.downloadDirectory)
            }
            Divider()
            Button("Delete", role: .destructive) {
                model.requestDelete([entry])
            }
        } else {
            Button("Download") { Task { await model.downloadEntry(entry) } }
            Button("Rename…") { model.entryToRename = entry }
            Divider()
            Button("Open Downloads Folder") {
                NSWorkspace.shared.open(model.downloadDirectory)
            }
            Divider()
            Button("Delete", role: .destructive) {
                model.requestDelete([entry])
            }
        }
    }
}

// MARK: - File Grid Item

struct FileGridItem: View {
    let entry: MTPEntry
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    private var isSelected: Bool {
        model.selection.contains(entry.id)
    }
    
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
                .fill(isSelected
                      ? Color.accentColor.opacity(0.25)
                      : (isHovered ? Color.accentColor.opacity(0.1) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.accentColor, lineWidth: isSelected ? 2 : 0)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel("\(entry.isDirectory ? "Folder" : "File"): \(entry.name)")
        .accessibilityValue(entry.isDirectory ? "" : entry.sizeFormatted)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - File List View

struct FileListView: View {
    let entries: [MTPEntry]
    let dragController: FileDragController
    @Environment(AppModel.self) private var model
    @FocusState private var isListFocused: Bool
    /// Anchor + cursor of the Shift+arrow range selection (Finder-style).
    @State private var selectionAnchor: MTPEntry.ID?
    @State private var selectionCursor: MTPEntry.ID?

    var body: some View {
        VStack(spacing: 0) {
            // Finder-style sortable column header, fixed above the list.
            ListSortHeader()
            List(selection: Binding(
                get: { model.selection },
                set: { model.selection = $0 }
            )) {
                ForEach(entries) { entry in
                    row(for: entry)
                        .tag(entry.id)
                }
            }
            .scrollContentBackground(.hidden)
            .focusable()
        .focused($isListFocused)
        .onChange(of: model.selection) { _, newSel in
            // A plain click selects one row — rebase the Shift range on it;
            // an empty selection (empty-space click) forgets the anchor.
            if newSel.count == 1, let id = newSel.first {
                selectionAnchor = id
                selectionCursor = id
            } else if newSel.isEmpty {
                selectionAnchor = nil
                selectionCursor = nil
            }
        }
        .onAppear {
            // Auto-focus so arrow keys work without clicking first, and
            // focus is restored after navigation reloads the list.
            DispatchQueue.main.async {
                isListFocused = true
                suppressFocusRings()
            }
        }
        .onKeyPress { press in
            handleKeyPress(press)
        }
            .contextMenu(forSelectionType: MTPEntry.ID.self) { ids in
                if ids.count > 1 {
                    Button("Download \(ids.count) items") {
                        Task {
                            for id in ids {
                                if let item = entries.first(where: { $0.id == id }) {
                                    await model.downloadEntry(item)
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Open Downloads Folder") {
                        NSWorkspace.shared.open(model.downloadDirectory)
                }
                    Divider()
                    Button("Delete", role: .destructive) {
                        model.selection = ids
                        model.requestDelete(entries.filter { ids.contains($0.id) })
                    }
                } else if let id = ids.first, let entry = entries.first(where: { $0.id == id }) {
                    if entry.isDirectory {
                        Button("Open") { Task { await model.openFolder(entry) } }
                    }
                    Button("Download") { Task { await model.downloadEntry(entry) } }
                    Button("Rename…") { model.entryToRename = entry }
                    Divider()
                    Button("Open Downloads Folder") {
                        NSWorkspace.shared.open(model.downloadDirectory)
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        model.selection = ids
                        model.requestDelete(entries.filter { ids.contains($0.id) })
                    }
                }
            }
        }
    }

    // MARK: - Rows

    private func row(for entry: MTPEntry) -> some View {
        FileListRow(entry: entry)
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
            .onTapGesture(count: 2) {
                openEntry(entry)
            }
            .onHover { hovering in
                dragController.setHover(entry, hovering: hovering)
            }
            .modifier(RowTracker(entry: entry, dragController: dragController))
    }

    // MARK: - Keyboard navigation (arrow keys + Enter)

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        // ⌘[ / ⌘] navigation — handled here so it also works while the list
        // has focus, as a backstop to the Go-menu command.
        if press.modifiers.contains(.command) {
            if press.characters == "[" {
                Task { await model.goBack() }
                return .handled
            }
            if press.characters == "]" {
                Task { await model.goForward() }
                return .handled
            }
        }
        switch press.key {
        case .upArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: -1)
            } else {
                moveSelection(by: -1)
            }
            return .handled
        case .downArrow:
            if press.modifiers.contains(.shift) {
                extendSelection(by: 1)
            } else {
                moveSelection(by: 1)
            }
            return .handled
        case .return:
            openSelected()
            return .handled
        case .escape:
            model.selection = []
            selectionAnchor = nil
            selectionCursor = nil
            return .handled
        default:
            return .ignored
        }
    }

    private func moveSelection(by delta: Int) {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        guard let currentId = model.selection.first,
              let idx = ids.firstIndex(of: currentId) else {
            model.selection = [ids[0]]
            selectionAnchor = ids[0]
            selectionCursor = ids[0]
            return
        }
        let newIdx = min(max(idx + delta, 0), ids.count - 1)
        model.selection = [ids[newIdx]]
        selectionAnchor = ids[newIdx]
        selectionCursor = ids[newIdx]
    }

    /// Shift+arrow: grow or shrink the contiguous range between the anchor
    /// and the cursor (Finder-style — shrinking walks back toward the
    /// anchor before extending past it).
    private func extendSelection(by delta: Int) {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        let selIdx = model.selection.compactMap { ids.firstIndex(of: $0) }.sorted()

        // First Shift press with nothing selected: take the boundary item.
        guard !selIdx.isEmpty else {
            let anchorIdx = delta >= 0 ? 0 : ids.count - 1
            selectionAnchor = ids[anchorIdx]
            selectionCursor = ids[anchorIdx]
            model.selection = [ids[anchorIdx]]
            return
        }

        let anchorIdx: Int
        if let saved = selectionAnchor, let i = ids.firstIndex(of: saved) {
            anchorIdx = i
        } else {
            anchorIdx = selIdx.first!
        }

        let cursorIdx: Int
        if let saved = selectionCursor, let i = ids.firstIndex(of: saved) {
            cursorIdx = i
        } else if delta > 0 {
            cursorIdx = selIdx.last!
        } else {
            cursorIdx = selIdx.first!
        }

        let newCursor = min(max(cursorIdx + delta, 0), ids.count - 1)
        selectionAnchor = ids[anchorIdx]
        selectionCursor = ids[newCursor]
        model.selection = Set(ids[min(anchorIdx, newCursor)...max(anchorIdx, newCursor)])
    }

    /// Enter opens folders only — files are never downloaded implicitly.
    /// Downloading stays explicit: double-click or the context menu.
    private func openSelected() {
        guard let id = model.selection.first,
              let entry = entries.first(where: { $0.id == id }),
              entry.isDirectory else { return }
        Task { await model.openFolder(entry) }
    }

    private func openEntry(_ entry: MTPEntry) {
        if entry.isDirectory {
            Task { await model.openFolder(entry) }
        } else {
            Task { await model.downloadEntry(entry) }
        }
    }
}

/// List-view column geometry — shared by the sort header and the rows so
/// the columns line up exactly.
private let listColumnDateWidth: CGFloat = 155
private let listColumnSizeWidth: CGFloat = 70
private let listColumnKindWidth: CGFloat = 90
private let listColumnIconIndent: CGFloat = 26 // icon (20) + gap (6)

/// A single row in the list view: icon + name, then date, size and kind —
/// the same column geometry as ListSortHeader.
struct FileListRow: View {
    let entry: MTPEntry

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: entry.iconName)
                .foregroundStyle(entry.iconColor)
                .frame(width: 20)
            Text(entry.name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
            Text(entry.dateFormatted)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: listColumnDateWidth, alignment: .leading)
            Text(entry.sizeFormatted)
                .foregroundStyle(.secondary)
                .frame(width: listColumnSizeWidth, alignment: .trailing)
            Text(entry.kindDescription)
                .foregroundStyle(.secondary)
                .frame(width: listColumnKindWidth, alignment: .leading)
                .padding(.leading, 10)
        }
        .padding(.vertical, 3)
    }
}

/// Finder-style sortable column header for the list view: click a column
/// title to sort by it, click again to flip the direction. The active
/// column shows a caret.
private struct ListSortHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            sortButton("Name", column: .name)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, listColumnIconIndent)
            sortButton("Date Modified", column: .date)
                .frame(width: listColumnDateWidth, alignment: .leading)
            sortButton("Size", column: .size)
                .frame(width: listColumnSizeWidth, alignment: .trailing)
            sortButton("Kind", column: .kind)
                .frame(width: listColumnKindWidth, alignment: .leading)
                .padding(.leading, 10)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05))
        .overlay(Divider(), alignment: .bottom)
    }

    private func sortButton(_ title: String, column: AppModel.SortColumn) -> some View {
        Button {
            model.toggleSort(column)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .foregroundStyle(model.sortColumn == column ? .primary : .secondary)
                if model.sortColumn == column {
                    Image(systemName: model.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title)")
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

// MARK: - Rename Sheet

/// Sheet for renaming a file or folder (opened from the context menus of
/// both views). Pre-filled with the current name; empty or unchanged names
/// are rejected. MTP failures surface through the global error alert.
struct RenameSheet: View {
    let entry: MTPEntry
    let onRename: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Text(entry.isDirectory ? "Rename Folder" : "Rename File")
                .font(.headline)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
                .focused($fieldFocused)
                .onSubmit(commit)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("Rename") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty || trimmedName == entry.name)
            }
        }
        .padding(24)
        .frame(minWidth: 300)
        .onAppear {
            name = entry.name
            DispatchQueue.main.async { fieldFocused = true }
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commit() {
        let finalName = trimmedName
        guard !finalName.isEmpty, finalName != entry.name else {
            dismiss()
            return
        }
        onRename(finalName)
        dismiss()
    }
}