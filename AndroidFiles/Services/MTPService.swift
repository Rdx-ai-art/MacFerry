import Foundation
import CLIBMTP

// MARK: - Type Aliases

/// Shorthand for the libmtp device pointer type.
private typealias MTPDevicePtr = UnsafeMutablePointer<LIBMTP_mtpdevice_struct>
/// Shorthand for the raw-device array pointer returned by Detect_Raw_Devices.
private typealias MTPRawDevicePtr = UnsafeMutablePointer<LIBMTP_raw_device_struct>

// MARK: - Progress Callback Bridge

/// Thread-safe context passed through the C progress callback.
private final class ProgressBridge: @unchecked Sendable {
    let onProgress: @Sendable (UInt64, UInt64) -> Void
    private let lock = NSLock()
    private var _cancelled = false

    init(onProgress: @Sendable @escaping (UInt64, UInt64) -> Void) {
        self.onProgress = onProgress
    }

    var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    func cancel() {
        lock.lock(); _cancelled = true; lock.unlock()
    }

    func fire(sent: UInt64, total: UInt64) {
        onProgress(sent, total)
    }
}

/// C-compatible progress callback. Matches libmtp's
/// `int (*)(uint64_t sent, uint64_t total, void const *data)`.
/// Returning non-zero cancels the transfer.
private func libmtpProgressCallback(
    sent: UInt64,
    total: UInt64,
    data: UnsafeRawPointer?
) -> Int32 {
    guard let data else { return 0 }
    let bridge = Unmanaged<ProgressBridge>.fromOpaque(data).takeUnretainedValue()
    if bridge.cancelled { return 1 }
    bridge.fire(sent: sent, total: total)
    return 0
}

// MARK: - MTP Service

/// Wraps libmtp with a Swift-friendly async API.
///
/// Uses the **raw-device + uncached** interface (`LIBMTP_Detect_Raw_Devices` →
/// `LIBMTP_Open_Raw_Device_Uncached`), which is required for reliable bulk file
/// operations on macOS. The legacy cached `LIBMTP_Get_Connected_Devices` path
/// does not support file transfer here.
///
/// All libmtp calls are serialized on a dedicated queue (libmtp is not thread-safe).
final class MTPService: @unchecked Sendable {

    static let shared = MTPService()

    private init() {}

    /// Serial queue for all libmtp operations.
    private let queue = DispatchQueue(label: "com.hermes.androidfiles.mtp", qos: .userInitiated)

    /// Currently connected device handle (only one at a time).
    private var deviceHandle: MTPDevicePtr?
    /// Raw-device array from the last Detect_Raw_Devices; kept alive until disconnect.
    private var rawDevices: MTPRawDevicePtr?
    private var deviceLock = NSLock()

    // MARK: Transfer cancellation

    // Active progress bridges keyed by transfer id so the UI can cancel an
    // in-flight transfer. The libmtp progress callback checks `cancelled` and
    // aborts the call. Lock-guarded: bridges register/unregister on the MTP
    // queue; cancelTransfer is called from the main thread.
    private let transferLock = NSLock()
    private var activeBridges: [UUID: ProgressBridge] = [:]

    /// Cancel the in-flight transfer with this id (no-op if it already ended).
    func cancelTransfer(_ id: UUID) {
        transferLock.lock()
        let bridge = activeBridges[id]
        transferLock.unlock()
        bridge?.cancel()
    }

    private func registerBridge(_ bridge: ProgressBridge, for id: UUID) {
        transferLock.lock(); activeBridges[id] = bridge; transferLock.unlock()
    }

    private func unregisterBridge(_ bridge: ProgressBridge, for id: UUID) {
        transferLock.lock()
        if activeBridges[id] === bridge { activeBridges[id] = nil }
        transferLock.unlock()
    }

    // MARK: - Device Discovery

    /// Scan for connected MTP devices via raw USB enumeration. No device is opened,
    /// so this is cheap and safe to call repeatedly. Returns an empty list (not an
    /// error) when no MTP device is attached.
    func scanDevices() async throws -> [DeviceInfo] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                LIBMTP_Init()

                var rawPtr: MTPRawDevicePtr?
                var count: Int32 = 0
                _ = LIBMTP_Detect_Raw_Devices(&rawPtr, &count)

                guard let rawPtr, count > 0 else {
                    // No MTP device attached — a normal empty state.
                    continuation.resume(returning: [])
                    return
                }

                var devices: [DeviceInfo] = []
                for i in 0..<Int(count) {
                    let entry = rawPtr[i].device_entry
                    let vendor = entry.vendor.map { String(cString: $0) } ?? ""
                    let product = entry.product.map { String(cString: $0) } ?? ""
                    // bus_location uniquely identifies the device on the bus.
                    let id = String(rawPtr[i].bus_location)
                    devices.append(DeviceInfo(
                        id: id,
                        vendor: vendor,
                        product: product.isEmpty ? "Android Device" : product,
                        serialNumber: nil
                    ))
                }

                free(rawPtr)
                continuation.resume(returning: devices)
            }
        }
    }

    /// Check whether the device with this id (bus_location) is still attached.
    /// Pure USB enumeration — it never opens or touches the live handle, so it
    /// is safe to run periodically while connected. Mirrors `scanDevices`: the
    /// device counts as present only when the enumeration actually lists it.
    /// (The status code can't be used as a success signal — the normal
    /// unplugged case returns LIBMTP_ERROR_NO_DEVICE_ATTACHED, not NONE.)
    func isDevicePresent(deviceId: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            queue.async {
                LIBMTP_Init()
                var rawPtr: MTPRawDevicePtr?
                var count: Int32 = 0
                _ = LIBMTP_Detect_Raw_Devices(&rawPtr, &count)
                var present = false
                if count > 0, let rawPtr {
                    for i in 0..<Int(count) where String(rawPtr[i].bus_location) == deviceId {
                        present = true
                        break
                    }
                    free(rawPtr)
                }
                continuation.resume(returning: present)
            }
        }
    }

    // MARK: - Connection

    /// Connect to a device (matched by the bus_location encoded in `deviceId`) and
    /// enumerate its storages using the uncached raw-device interface.
    func connect(deviceId: String) async throws -> ConnectedDevice {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                LIBMTP_Init()

                var rawPtr: MTPRawDevicePtr?
                var count: Int32 = 0
                guard LIBMTP_Detect_Raw_Devices(&rawPtr, &count) == LIBMTP_ERROR_NONE,
                      count > 0, let rawPtr else {
                    continuation.resume(throwing: MTPError.deviceNotFound)
                    return
                }

                // Locate the requested device by bus_location; fall back to the only
                // device when the id cannot be resolved.
                var targetIdx = -1
                for i in 0..<Int(count) {
                    if String(rawPtr[i].bus_location) == deviceId {
                        targetIdx = i
                        break
                    }
                }
                if targetIdx < 0 {
                    if count == 1 {
                        targetIdx = 0
                    } else {
                        free(rawPtr)
                        continuation.resume(throwing: MTPError.deviceNotFound)
                        return
                    }
                }

                guard let dev = LIBMTP_Open_Raw_Device_Uncached(rawPtr.advanced(by: targetIdx)) else {
                    free(rawPtr)
                    continuation.resume(throwing: MTPError.connectionFailed)
                    return
                }

                // Keep the raw-device array alive until disconnect.
                self.deviceLock.lock()
                self.rawDevices = rawPtr
                self.deviceHandle = dev
                self.deviceLock.unlock()

                let friendlyName = self.ownedString(LIBMTP_Get_Friendlyname(dev))
                let manufacturer = self.ownedString(LIBMTP_Get_Manufacturername(dev))
                let model = self.ownedString(LIBMTP_Get_Modelname(dev))
                let serial = self.ownedString(LIBMTP_Get_Serialnumber(dev))

                let storageResult = LIBMTP_Get_Storage(dev, Int32(LIBMTP_STORAGE_SORTBY_NOTSORTED))
                var storages: [StorageInfo] = []
                if storageResult == 0 {
                    var storage = dev.pointee.storage
                    while let s = storage {
                        storages.append(StorageInfo(
                            id: s.pointee.id,
                            // StorageDescription is owned by the device storage list — copy, don't free.
                            description: self.copiedString(s.pointee.StorageDescription),
                            storageType: s.pointee.StorageType,
                            filesystemType: s.pointee.FilesystemType,
                            maxCapacity: s.pointee.MaxCapacity,
                            freeSpace: s.pointee.FreeSpaceInBytes
                        ))
                        storage = s.pointee.next
                    }
                }

                let connected = ConnectedDevice(
                    id: deviceId,
                    friendlyName: friendlyName.isEmpty ? model : friendlyName,
                    manufacturer: manufacturer,
                    model: model,
                    serialNumber: serial,
                    storages: storages
                )
                continuation.resume(returning: connected)
            }
        }
    }

    /// Disconnect the current device and free the raw-device array.
    func disconnect() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.deviceLock.lock()
                if let dev = self.deviceHandle {
                    LIBMTP_Release_Device(dev)
                    self.deviceHandle = nil
                }
                if let raw = self.rawDevices {
                    free(raw)
                    self.rawDevices = nil
                }
                self.deviceLock.unlock()
                continuation.resume()
            }
        }
    }

    // MARK: - File Listing

    /// List files and folders in a given parent folder of a storage.
    func listFiles(parentId: UInt32, storageId: UInt32) async throws -> [MTPEntry] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                var entries: [MTPEntry] = []
                // IMPORTANT: argument order is (device, storage, parent) — NOT (device, parent, storage).
                // Reversing these makes the device return InvalidObjectHandle and an empty list.
                var node = LIBMTP_Get_Files_And_Folders(device, storageId, parentId)
                while let file = node {
                    let name = self.copiedString(file.pointee.filename)
                    let isDirectory = (file.pointee.filetype.rawValue == 0) // LIBMTP_FILETYPE_FOLDER

                    let modDate: Date?
                    if file.pointee.modificationdate > 0 {
                        modDate = Date(timeIntervalSince1970: TimeInterval(file.pointee.modificationdate))
                    } else {
                        modDate = nil
                    }

                    entries.append(MTPEntry(
                        id: file.pointee.item_id,
                        name: name,
                        size: file.pointee.filesize,
                        modificationDate: modDate,
                        isDirectory: isDirectory,
                        parentId: file.pointee.parent_id,
                        storageId: file.pointee.storage_id,
                        mimeType: nil
                    ))

                    node = file.pointee.next
                    LIBMTP_destroy_file_t(file) // frees filename + node; safe because `next` was saved
                }

                // Sort: directories first, then alphabetically
                entries.sort { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }

                continuation.resume(returning: entries)
            }
        }
    }

    // MARK: - File Operations

    /// Download a file from the device to a local path.
    func downloadFile(
        fileId: UInt32,
        to localPath: String,
        transferId: UUID? = nil,
        onProgress: @escaping @Sendable (UInt64, UInt64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                let bridge = ProgressBridge(onProgress: onProgress)
                if let transferId { self.registerBridge(bridge, for: transferId) }
                let context = Unmanaged.passUnretained(bridge).toOpaque()

                let result = localPath.withCString { pathPtr in
                    LIBMTP_Get_File_To_File(
                        device,
                        fileId,
                        pathPtr,
                        libmtpProgressCallback,
                        context
                    )
                }

                if let transferId { self.unregisterBridge(bridge, for: transferId) }
                if result == 0 {
                    continuation.resume(returning: ())
                } else {
                    let error = self.errorDescription()
                    continuation.resume(throwing: MTPError.transferFailed(error))
                }
            }
        }
    }

    /// Sum the sizes of every file inside a folder (recursively) — used to
    /// give folder downloads real progress in the transfer panel.
    func measureFolder(folderId: UInt32, storageId: UInt32) async throws -> UInt64 {
        var total: UInt64 = 0
        let children = try await listFiles(parentId: folderId, storageId: storageId)
        for child in children {
            if child.isDirectory {
                total += try await measureFolder(folderId: child.id, storageId: storageId)
            } else {
                total += child.size
            }
        }
        return total
    }

    /// Recursively download a folder and everything inside it into a local
    /// directory (created if missing). Reports cumulative bytes downloaded
    /// after each item; returns the total.
    @discardableResult
    func downloadFolder(
        folderId: UInt32,
        storageId: UInt32,
        to localDir: String,
        transferId: UUID? = nil,
        onProgress: @escaping @Sendable (UInt64) -> Void
    ) async throws -> UInt64 {
        try FileManager.default.createDirectory(atPath: localDir, withIntermediateDirectories: true)
        let children = try await listFiles(parentId: folderId, storageId: storageId)
        var total: UInt64 = 0
        for child in children {
            let target = URL(fileURLWithPath: localDir).appendingPathComponent(child.name).path
            if child.isDirectory {
                total += try await downloadFolder(
                    folderId: child.id,
                    storageId: storageId,
                    to: target,
                    transferId: transferId,
                    onProgress: onProgress
                )
            } else {
                // Report continuous progress within the file (bytes-before-this-
                // file + bytes-so-far), not just a jump when it completes.
                let base = total
                try await downloadFile(fileId: child.id, to: target, transferId: transferId) { sent, _ in
                    onProgress(base + sent)
                }
                total += child.size
            }
            onProgress(total)
        }
        return total
    }

    /// Upload a file from a local path into a device folder.
    func uploadFile(
        from localPath: String,
        toParentId parentId: UInt32,
        storageId: UInt32,
        transferId: UUID? = nil,
        onProgress: @escaping @Sendable (UInt64, UInt64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                // Get file size
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: localPath),
                      let fileSize = attrs[.size] as? UInt64 else {
                    continuation.resume(throwing: MTPError.transferFailed("Cannot read local file"))
                    return
                }

                // Build the file template. The filename is strdup'd into heap memory
                // that libmtp owns and frees via LIBMTP_destroy_file_t below.
                let fileName = (localPath as NSString).lastPathComponent
                let fileTemplate = LIBMTP_new_file_t()
                fileTemplate?.pointee.filename = strdup(fileName)
                fileTemplate?.pointee.filesize = fileSize
                fileTemplate?.pointee.parent_id = parentId
                fileTemplate?.pointee.storage_id = storageId
                fileTemplate?.pointee.filetype = self.libmtpFileType(for: fileName)

                let bridge = ProgressBridge(onProgress: onProgress)
                if let transferId { self.registerBridge(bridge, for: transferId) }
                let context = Unmanaged.passUnretained(bridge).toOpaque()

                let result = localPath.withCString { pathPtr in
                    LIBMTP_Send_File_From_File(
                        device,
                        pathPtr,
                        fileTemplate,
                        libmtpProgressCallback,
                        context
                    )
                }

                if let transferId { self.unregisterBridge(bridge, for: transferId) }

                // Clean up template. LIBMTP_destroy_file_t frees both the filename
                // and the node — do NOT free the filename separately (double-free).
                if let ft = fileTemplate {
                    LIBMTP_destroy_file_t(ft)
                }

                if result == 0 {
                    continuation.resume(returning: ())
                } else {
                    let error = self.errorDescription()
                    continuation.resume(throwing: MTPError.transferFailed(error))
                }
            }
        }
    }

    /// Create a folder on the device. Returns the new folder's id.
    func createFolder(name: String, parentId: UInt32, storageId: UInt32) async throws -> UInt32 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                let folderId = name.withCString { cName in
                    LIBMTP_Create_Folder(device, UnsafeMutablePointer(mutating: cName), parentId, storageId)
                }

                if folderId > 0 {
                    continuation.resume(returning: folderId)
                } else {
                    let error = self.errorDescription()
                    continuation.resume(throwing: MTPError.operationFailed(error))
                }
            }
        }
    }

    /// Delete a file or folder from the device.
    func deleteObject(objectId: UInt32) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                let result = LIBMTP_Delete_Object(device, objectId)
                if result == 0 {
                    continuation.resume(returning: ())
                } else {
                    let error = self.errorDescription()
                    continuation.resume(throwing: MTPError.operationFailed(error))
                }
            }
        }
    }

    /// Rename a file or folder on the device.
    func renameObject(objectId: UInt32, newName: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let device = self.getDevice() else {
                    continuation.resume(throwing: MTPError.notConnected)
                    return
                }

                let result = newName.withCString { cName in
                    LIBMTP_Set_Object_Filename(device, objectId, UnsafeMutablePointer(mutating: cName))
                }

                if result == 0 {
                    continuation.resume(returning: ())
                } else {
                    let error = self.errorDescription()
                    continuation.resume(throwing: MTPError.operationFailed(error))
                }
            }
        }
    }

    // MARK: - Helpers

    private func getDevice() -> MTPDevicePtr? {
        deviceLock.lock()
        defer { deviceLock.unlock() }
        return deviceHandle
    }

    /// Copy a libmtp-owned C string (a struct field) into Swift. Does NOT free —
    /// the string is owned by the owning struct/list and freed with it.
    private func copiedString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        return String(cString: pointer)
    }

    /// Copy a heap-allocated string returned by a libmtp getter (e.g.
    /// LIBMTP_Get_Modelname) into Swift, then free it. libmtp getter strings are
    /// malloc'd, so free() is correct (LIBMTP_FreeMemory is literally free()).
    private func ownedString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    /// Map a filename extension to a libmtp filetype for uploads, so the phone
    /// categorizes the file correctly. Falls back to UNKNOWN (44) = "let device decide".
    private func libmtpFileType(for filename: String) -> LIBMTP_filetype_t {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg":        return LIBMTP_filetype_t(rawValue: 14) // JPEG
        case "png":                return LIBMTP_filetype_t(rawValue: 20) // PNG
        case "gif":                return LIBMTP_filetype_t(rawValue: 18) // GIF
        case "bmp":                return LIBMTP_filetype_t(rawValue: 17) // BMP
        case "tif", "tiff":        return LIBMTP_filetype_t(rawValue: 16) // TIFF
        case "mp4", "m4v":         return LIBMTP_filetype_t(rawValue: 6)  // MP4
        case "avi":                return LIBMTP_filetype_t(rawValue: 9)  // AVI
        case "mov":                return LIBMTP_filetype_t(rawValue: 12) // QT
        case "mkv", "webm":        return LIBMTP_filetype_t(rawValue: 13) // UNDEF_VIDEO
        case "mp3":                return LIBMTP_filetype_t(rawValue: 2)  // MP3
        case "aac":                return LIBMTP_filetype_t(rawValue: 30) // AAC
        case "flac":               return LIBMTP_filetype_t(rawValue: 32) // FLAC
        case "wav":                return LIBMTP_filetype_t(rawValue: 1)  // WAV
        case "m4a":                return LIBMTP_filetype_t(rawValue: 34) // M4A
        case "ogg":                return LIBMTP_filetype_t(rawValue: 4)  // OGG
        case "txt", "text", "md":  return LIBMTP_filetype_t(rawValue: 27) // TEXT
        case "xml", "json":        return LIBMTP_filetype_t(rawValue: 36) // XML
        case "html", "htm":        return LIBMTP_filetype_t(rawValue: 28) // HTML
        case "doc", "docx", "pdf": return LIBMTP_filetype_t(rawValue: 35) // DOC
        case "xls", "xlsx", "csv": return LIBMTP_filetype_t(rawValue: 37) // XLS
        case "ppt", "pptx":        return LIBMTP_filetype_t(rawValue: 38) // PPT
        default:                   return LIBMTP_filetype_t(rawValue: 44) // UNKNOWN
        }
    }

    private func errorDescription() -> String {
        guard let device = getDevice() else { return "Unknown error" }
        var errorStack = LIBMTP_Get_Errorstack(device)
        var messages: [String] = []
        while let err = errorStack {
            if let text = err.pointee.error_text {
                messages.append(String(cString: text))
            }
            errorStack = err.pointee.next
        }
        LIBMTP_Clear_Errorstack(device)
        return messages.isEmpty ? "Unknown MTP error" : messages.joined(separator: "; ")
    }
}