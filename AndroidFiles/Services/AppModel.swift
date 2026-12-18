import Foundation
import SwiftUI
import Observation

/// Central application state. Manages device connection, file browsing, and transfers.
@Observable
@MainActor
final class AppModel {
    
    // MARK: - Device State
    
    /// Devices discovered by the last scan.
    private(set) var discoveredDevices: [DeviceInfo] = []
    
    /// Currently connected device (nil if disconnected).
    private(set) var connectedDevice: ConnectedDevice?
    
    /// Whether a scan is in progress.
    private(set) var isScanning = false
    
    /// Error message from the last failed operation.
    private(set) var lastError: String?
    
    // MARK: - Onboarding
    
    /// Whether the first-launch intro has been seen (completed or skipped).
    /// Persisted in UserDefaults so it shows once; re-openable from Settings.
    var hasSeenOnboarding: Bool = UserDefaults.standard.bool(forKey: "MacFerryHasSeenOnboarding") {
        didSet { UserDefaults.standard.set(hasSeenOnboarding, forKey: "MacFerryHasSeenOnboarding") }
    }
    
    /// Marks the intro as seen.
    func completeOnboarding() { hasSeenOnboarding = true }
    
    /// Re-opens the welcome tour on demand (Settings → Show Tutorial).
    func restartOnboarding() { hasSeenOnboarding = false }
    
    // MARK: - Updates
    
    /// GitHub-release updater shared by the sidebar banner and Settings sheet.
    let updateChecker = UpdateChecker()
    
    /// Auto-check on launch, ON by default.
    var updatesAutoCheck: Bool {
        get { UserDefaults.standard.object(forKey: "MacFerryUpdatesAutoCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "MacFerryUpdatesAutoCheck") }
    }
    
    // MARK: - File Browser State
    
    /// Currently selected storage ID.
    private(set) var selectedStorageId: UInt32 = 0
    
    /// Files/folders in the current directory (filtered + sorted for display).
    private(set) var currentEntries: [MTPEntry] = []
    
    /// Raw (unfiltered) entries from the device, kept so the search field can re-filter live.
    private var allEntries: [MTPEntry] = []
    
    /// Navigation breadcrumb path.
    private(set) var path: [PathSegment] = []
    
    /// A snapshot of navigation state, stored for back/forward history.
    struct NavState {
        let folderId: UInt32
        let storageId: UInt32
        let path: [PathSegment]
    }

    /// Convenience: snapshot of the current navigation state.
    private var currentState: NavState {
        NavState(folderId: currentFolderId, storageId: selectedStorageId, path: path)
    }

    /// Back-navigation stack.
    private(set) var navigationHistory: [NavState] = []
    /// Forward-navigation stack.
    private(set) var forwardHistory: [NavState] = []
    
    /// Currently selected entries (for multi-select).
    var selection: Set<MTPEntry.ID> = []
    
    /// Current folder ID being viewed.
    private(set) var currentFolderId: UInt32 = ConnectedDevice.rootFolderId
    
    /// Whether files are loading.
    private(set) var isLoadingFiles = false
    
    /// Guards against overlapping post-cancel connection recoveries.
    private var isRecoveringConnection = false
    
    /// View mode (grid or list).
    var viewMode: ViewMode = .grid
    
    /// Search/filter text.
    var searchText: String = ""
    
    /// Entry awaiting a rename — non-nil presents the rename sheet.
    var entryToRename: MTPEntry?
    
    /// Sorted column for list view.
    var sortColumn: SortColumn = .name
    var sortAscending: Bool = true
    
    enum SortColumn: String, CaseIterable {
        case name, size, date, kind
    }
    
    // MARK: - Transfer State
    
    /// Active and recent transfers.
    private(set) var transfers: [TransferItem] = []
    
    /// Whether the transfer panel is visible.
    var showTransferPanel = false
    
    // MARK: - Drop State
    
    /// Whether a drag is hovering over the content area.
    var isDropTargeted = false
    
    // MARK: - Download Settings
    
    private enum DefaultsKeys {
        static let downloadDirectory = "downloadDirectoryPath"
    }
    
    /// Folder where downloaded files are saved. Defaults to ~/Downloads.
    var downloadDirectory: URL = FileManager.default
        .urls(for: .downloadsDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
    
    /// Change the download folder (persisted across launches).
    func setDownloadDirectory(_ url: URL) {
        downloadDirectory = url
        UserDefaults.standard.set(url.path, forKey: DefaultsKeys.downloadDirectory)
    }
    
    // MARK: - Private
    
    private let mtp = MTPService.shared
    private var scanTimer: Timer?
    private var isCancelled = false
    
    // MARK: - Init
    
    init() {
        // Restore the saved download folder, if any.
        if let saved = UserDefaults.standard.string(forKey: DefaultsKeys.downloadDirectory),
           !saved.isEmpty {
            downloadDirectory = URL(fileURLWithPath: saved, isDirectory: true)
        }
        
        // Start with an initial scan
        Task { await scanForDevices() }
    }
    
    // MARK: - Device Discovery
    
    /// Scan for connected MTP devices.
    func scanForDevices() async {
        guard !isScanning else { return }
        // Don't rescan while a device is connected — it can disturb the live MTP session.
        guard connectedDevice == nil else { return }
        isScanning = true
        lastError = nil
        
        do {
            let devices = try await mtp.scanDevices()
            discoveredDevices = devices
            
            // Auto-connect if exactly one device found
            if devices.count == 1, connectedDevice == nil {
                await connectToDevice(devices[0])
            }
        } catch {
            lastError = error.localizedDescription
        }
        
        isScanning = false
    }
    
    /// Start the periodic health check.
    func startMonitoring() {
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.monitorTick()
            }
        }
    }
    
    /// Periodic health check: while connected, verify the device is still on
    /// the bus — when it was unplugged, tear the stale state down instead of
    /// showing files that can no longer be reached. While disconnected, look
    /// for devices and auto-connect.
    private func monitorTick() async {
        if let device = connectedDevice {
            let present = await mtp.isDevicePresent(deviceId: device.id)
            if !present {
                await handleDeviceGone()
            }
        } else {
            await scanForDevices()
        }
    }
    
    /// Stop periodic device scanning.
    func stopMonitoring() {
        scanTimer?.invalidate()
        scanTimer = nil
    }
    
    // MARK: - Connection
    
    /// Connect to a device.
    func connectToDevice(_ device: DeviceInfo) async {
        lastError = nil
        
        do {
            let connected = try await mtp.connect(deviceId: device.id)
            connectedDevice = connected
            
            // Select first storage
            if let firstStorage = connected.storages.first {
                selectedStorageId = firstStorage.id
            }
            
            // Navigate to root
            currentFolderId = ConnectedDevice.rootFolderId
            path = [PathSegment(id: ConnectedDevice.rootFolderId, name: connected.friendlyName)]
            navigationHistory = []
            forwardHistory = []
            
            await loadFiles()
            
        } catch {
            lastError = error.localizedDescription
        }
    }
    
    /// Disconnect the current device.
    func disconnect() async {
        await mtp.disconnect()
        connectedDevice = nil
        currentEntries = []
        allEntries = []
        path = []
        selection = []
        pendingDeletion = []
        discoveredDevices = []
    }
    
    /// The connected device disappeared from the bus (unplugged, or its USB
    /// mode was toggled on the phone) — release the dead handle and clear all
    /// stale state so the UI falls back to the "no device" experience instead
    /// of showing an unreachable file listing.
    func handleDeviceGone() async {
        await mtp.disconnect()
        connectedDevice = nil
        currentEntries = []
        allEntries = []
        path = []
        selection = []
        navigationHistory = []
        forwardHistory = []
        pendingDeletion = []
        discoveredDevices = []
        lastError = nil
    }
    
    /// Select a different storage volume.
    func selectStorage(_ storageId: UInt32) async {
        selectedStorageId = storageId
        currentFolderId = ConnectedDevice.rootFolderId
        path = [PathSegment(id: ConnectedDevice.rootFolderId, name: connectedDevice?.friendlyName ?? "Device")]
        navigationHistory = []
        forwardHistory = []
        await loadFiles()
    }
    
    // MARK: - File Navigation
    
    /// Load files in the current folder.
    func loadFiles() async {
        guard connectedDevice != nil else { return }
        isLoadingFiles = true
        
        do {
            let entries = try await mtp.listFiles(
                parentId: currentFolderId,
                storageId: selectedStorageId
            )
            allEntries = entries
            currentEntries = filterAndSort(entries)
            isLoadingFiles = false
        } catch {
            lastError = error.localizedDescription
            isLoadingFiles = false
        }
    }
    
    /// Navigate into a folder.
    func openFolder(_ entry: MTPEntry) async {
        navigationHistory.append(currentState)
        forwardHistory = []
        
        currentFolderId = entry.id
        path.append(PathSegment(id: entry.id, name: entry.name))
        selection = []
        
        await loadFiles()
    }
    
    /// Navigate back through history (restores the exact breadcrumb path).
    func goBack() async {
        guard let prev = navigationHistory.popLast() else { return }
        forwardHistory.append(currentState)
        
        currentFolderId = prev.folderId
        selectedStorageId = prev.storageId
        path = prev.path
        
        selection = []
        await loadFiles()
    }
    
    /// Navigate forward through history.
    func goForward() async {
        guard let next = forwardHistory.popLast() else { return }
        navigationHistory.append(currentState)
        
        currentFolderId = next.folderId
        selectedStorageId = next.storageId
        path = next.path
        
        selection = []
        await loadFiles()
    }
    
    /// Jump directly to the home (root) directory of the current storage.
    func goHome() async {
        guard connectedDevice != nil else { return }
        navigationHistory.append(currentState)
        forwardHistory = []
        
        currentFolderId = ConnectedDevice.rootFolderId
        path = [PathSegment(id: ConnectedDevice.rootFolderId, name: connectedDevice?.friendlyName ?? "Device")]
        
        selection = []
        await loadFiles()
    }
    
    /// Navigate to a specific breadcrumb segment.
    func navigateToSegment(_ segment: PathSegment) async {
        guard let index = path.firstIndex(where: { $0.id == segment.id }) else { return }
        guard index < path.count - 1 else { return }
        
        navigationHistory.append(currentState)
        forwardHistory = []
        
        // Remove segments after this one
        path = Array(path.prefix(index + 1))
        currentFolderId = segment.id
        selection = []
        
        await loadFiles()
    }
    
    /// Refresh the current folder — after verifying the device is still on
    /// the bus. A dead handle silently returned an empty listing instead of
    /// noticing the unplug, which left the sidebar showing a stale device.
    func refresh() async {
        if let device = connectedDevice {
            let present = await mtp.isDevicePresent(deviceId: device.id)
            if !present {
                await handleDeviceGone()
                return
            }
        }
        await loadFiles()
    }
    
    // MARK: - File Operations
    
    /// Download a file — or an entire folder, recursively — into the user's
    /// Downloads folder.
    func downloadEntry(_ entry: MTPEntry) async {
        let downloadsFolder = downloadDirectory
        
        // Add unique filename if exists
        var finalPath = downloadsFolder.appendingPathComponent(entry.name).path
        var counter = 1
        while FileManager.default.fileExists(atPath: finalPath) {
            let name = (entry.name as NSString).deletingPathExtension
            let ext = (entry.name as NSString).pathExtension
            let uniqueName = ext.isEmpty ? "\(name) (\(counter))" : "\(name) (\(counter)).\(ext)"
            finalPath = downloadsFolder.appendingPathComponent(uniqueName).path
            counter += 1
        }
        
        let transfer = TransferItem(
            id: UUID(),
            name: entry.name,
            direction: .download,
            sourcePath: "mtp://\(entry.id)",
            destinationPath: finalPath,
            totalBytes: entry.isDirectory ? 0 : entry.size
        )
        
        addTransfer(transfer)
        
        do {
            if entry.isDirectory {
                // Folders: measure the tree first so the transfer panel shows
                // real progress, then download everything recursively.
                let total = try await mtp.measureFolder(folderId: entry.id, storageId: entry.storageId)
                setTransferTotal(transfer.id, total)
                try await mtp.downloadFolder(
                    folderId: entry.id,
                    storageId: entry.storageId,
                    to: finalPath,
                    transferId: transfer.id
                ) { [weak self] sent in
                    Task { @MainActor [weak self] in
                        self?.updateTransferProgress(transfer.id, sent: sent, total: total)
                    }
                }
            } else {
                try await mtp.downloadFile(fileId: entry.id, to: finalPath, transferId: transfer.id) { [weak self] sent, total in
                    Task { @MainActor [weak self] in
                        self?.updateTransferProgress(transfer.id, sent: sent, total: total)
                    }
                }
            }
            updateTransferState(transfer.id, .completed)
        } catch {
            reportTransferFailure(transfer.id, error)
        }
    }
    
    /// Export a file or folder to a local URL — the drag-to-Finder path.
    /// Tracked in the transfer panel exactly like a download so drops show
    /// progress. Rethrows on failure so the file-promise delegate can report
    /// the failed drop back to Finder.
    func exportEntry(_ entry: MTPEntry, to url: URL) async throws {
        let transfer = TransferItem(
            id: UUID(),
            name: entry.name,
            direction: .download,
            sourcePath: "mtp://\(entry.id)",
            destinationPath: url.path,
            totalBytes: entry.isDirectory ? 0 : entry.size
        )
        addTransfer(transfer)
        do {
            if entry.isDirectory {
                let total = try await mtp.measureFolder(folderId: entry.id, storageId: entry.storageId)
                setTransferTotal(transfer.id, total)
                try await mtp.downloadFolder(
                    folderId: entry.id,
                    storageId: entry.storageId,
                    to: url.path,
                    transferId: transfer.id
                ) { [weak self] sent in
                    Task { @MainActor [weak self] in
                        self?.updateTransferProgress(transfer.id, sent: sent, total: total)
                    }
                }
            } else {
                try await mtp.downloadFile(fileId: entry.id, to: url.path, transferId: transfer.id) { [weak self] sent, total in
                    Task { @MainActor [weak self] in
                        self?.updateTransferProgress(transfer.id, sent: sent, total: total)
                    }
                }
            }
            updateTransferState(transfer.id, .completed)
        } catch {
            updateTransferState(transfer.id, .failed(error.localizedDescription))
            throw error
        }
    }
    
    /// Set a transfer's total byte count after the fact — folder downloads
    /// learn their size from a measurement pass.
    private func setTransferTotal(_ id: UUID, _ total: UInt64) {
        if let index = transfers.firstIndex(where: { $0.id == id }) {
            transfers[index].totalBytes = total
        }
    }
    
    /// Record a transfer failure — but a user-initiated cancellation is not
    /// an error: no alert, and the state stays .cancelled. An aborted transfer
    /// can also wedge the device session, so rebuild the connection afterwards.
    private func reportTransferFailure(_ id: UUID, _ error: Error) {
        if transfers.first(where: { $0.id == id })?.state == .cancelled {
            Task { await recoverAfterCancel() }
            return
        }
        updateTransferState(id, .failed(error.localizedDescription))
        lastError = error.localizedDescription
    }
    
    /// Re-establish the MTP session after a cancelled transfer and refresh the
    /// current folder. An aborted (cancelled) transfer can leave the device
    /// session wedged, so the next listing would otherwise hang on a corrupted
    /// handle — a "Loading…" that never ends, then an empty folder. Releasing
    /// and re-opening the raw device clears the bad state.
    private func recoverAfterCancel() async {
        guard !isRecoveringConnection, let device = connectedDevice else { return }
        isRecoveringConnection = true
        defer { isRecoveringConnection = false }
        await mtp.disconnect()
        do {
            let reconnected = try await mtp.connect(deviceId: device.id)
            connectedDevice = reconnected
            await loadFiles()
        } catch {
            // Device no longer reachable — fall back to the no-device state.
            await handleDeviceGone()
        }
    }
    
    /// Upload files from local URLs to the current folder.
    func uploadFiles(urls: [URL]) async {
        guard let device = connectedDevice else { return }
        
        for url in urls {
            let filePath = url.path
            let fileName = url.lastPathComponent
            
            // Get file size
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: filePath),
                  let fileSize = attrs[.size] as? UInt64 else { continue }
            
            // Skip directories for now (could be expanded)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: filePath, isDirectory: &isDir)
            if isDir.boolValue { continue }
            
            let transfer = TransferItem(
                id: UUID(),
                name: fileName,
                direction: .upload,
                sourcePath: filePath,
                destinationPath: "mtp://\(currentFolderId)/\(fileName)",
                destinationDisplay: path.map(\.name).joined(separator: " / "),
                totalBytes: fileSize
            )
            
            addTransfer(transfer)
            
            do {
                try await mtp.uploadFile(
                    from: filePath,
                    toParentId: currentFolderId,
                    storageId: selectedStorageId,
                    transferId: transfer.id
                ) { [weak self] sent, total in
                    Task { @MainActor [weak self] in
                        self?.updateTransferProgress(transfer.id, sent: sent, total: total)
                    }
                }
                updateTransferState(transfer.id, .completed)
            } catch {
                reportTransferFailure(transfer.id, error)
            }
        }
        
        // Refresh after uploads
        await loadFiles()
        _ = device // suppress unused warning
    }
    
    // MARK: Deletion (always behind a confirmation)

    /// Entries queued for deletion, awaiting the user's confirmation.
    /// Non-empty makes the confirmation dialog appear.
    private(set) var pendingDeletion: [MTPEntry] = []

    /// Queue entries for deletion behind a confirmation dialog.
    func requestDelete(_ entries: [MTPEntry]) {
        guard connectedDevice != nil, !entries.isEmpty else { return }
        pendingDeletion = entries
    }

    /// Queue the current selection for deletion behind a confirmation dialog.
    func requestDeleteSelected() {
        requestDelete(allEntries.filter { selection.contains($0.id) })
    }

    /// Clear the surfaced error (the error alert's dismiss action).
    func dismissError() {
        lastError = nil
    }

    /// Synchronously dequeue the pending entries — this closes the
    /// confirmation dialog immediately; the async work then proceeds on the
    /// captured list.
    func dequeueDeletion() -> [MTPEntry] {
        let entries = pendingDeletion
        pendingDeletion = []
        return entries
    }

    /// Delete the dequeued entries from the device.
    func performDeletion(_ entries: [MTPEntry]) async {
        guard connectedDevice != nil, !entries.isEmpty else { return }
        for entry in entries {
            do {
                try await mtp.deleteObject(objectId: entry.id)
            } catch {
                lastError = error.localizedDescription
            }
        }
        selection = []
        await loadFiles()
    }

    /// User dismissed the confirmation — forget the queued entries.
    func cancelDeletion() {
        pendingDeletion = []
    }
    
    /// Create a new folder in the current directory.
    func createFolder(name: String) async {
        guard connectedDevice != nil else { return }
        
        do {
            _ = try await mtp.createFolder(
                name: name,
                parentId: currentFolderId,
                storageId: selectedStorageId
            )
            await loadFiles()
        } catch {
            lastError = error.localizedDescription
        }
    }
    
    /// Rename an entry.
    func renameEntry(_ entry: MTPEntry, to newName: String) async {
        guard connectedDevice != nil else { return }
        
        do {
            try await mtp.renameObject(objectId: entry.id, newName: newName)
            await loadFiles()
        } catch {
            lastError = error.localizedDescription
        }
    }
    
    // MARK: - Transfer Management
    
    private func addTransfer(_ transfer: TransferItem) {
        transfers.append(transfer)
        showTransferPanel = true
    }
    
    private func updateTransferProgress(_ id: UUID, sent: UInt64, total: UInt64) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[index].transferredBytes = sent
        // queued → transferring only; never resurrect a cancelled/finished item.
        if transfers[index].state == .queued {
            transfers[index].state = .transferring
            transfers[index].startTime = Date()
        }
    }
    
    private func updateTransferState(_ id: UUID, _ state: TransferState) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        // A user-initiated cancellation wins over a late failure/completion.
        if transfers[index].state == .cancelled { return }
        transfers[index].state = state
        if state == .completed || state == .failed("") || state == .cancelled {
            transfers[index].endTime = Date()
        }
    }
    
    /// Clear completed transfers.
    func clearCompletedTransfers() {
        transfers.removeAll { $0.state == .completed || $0.state == .cancelled }
        if transfers.isEmpty { showTransferPanel = false }
    }
    
    // MARK: - Filtering & Sorting
    
    /// Re-apply search + sort to the raw entries. Called when the search text changes
    /// so typing in the search field filters the list live.
    func applySearchFilter() {
        currentEntries = filterAndSort(allEntries)
    }
    
    private func filterAndSort(_ entries: [MTPEntry]) -> [MTPEntry] {
        var result = entries
        
        // Apply search filter
        if !searchText.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        
        // Sort
        result.sort { a, b in
            // Directories always first
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            
            switch sortColumn {
            case .name:
                return a.name.localizedCaseInsensitiveCompare(b.name) == (sortAscending ? .orderedAscending : .orderedDescending)
            case .size:
                return sortAscending ? a.size < b.size : a.size > b.size
            case .date:
                let dateA = a.modificationDate ?? .distantPast
                let dateB = b.modificationDate ?? .distantPast
                return sortAscending ? dateA < dateB : dateA > dateB
            case .kind:
                return a.kindDescription.localizedCaseInsensitiveCompare(b.kindDescription)
                    == (sortAscending ? .orderedAscending : .orderedDescending)
            }
        }
        
        return result
    }
    
    /// Toggle sort column and immediately re-apply the ordering to the
    /// current listing (the header bar calls this on every click).
    func toggleSort(_ column: SortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
        applySearchFilter()
    }
}