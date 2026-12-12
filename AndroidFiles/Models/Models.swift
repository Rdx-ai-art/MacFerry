import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Device Models

/// Information about a discovered (not yet connected) MTP device.
struct DeviceInfo: Identifiable, Hashable, Sendable {
    let id: String
    let vendor: String
    let product: String
    let serialNumber: String?
    
    var displayName: String {
        if let name = serialNumber, !name.isEmpty { return product }
        return product.isEmpty ? "Android Device" : product
    }
}

/// A storage volume on the connected device.
struct StorageInfo: Identifiable, Hashable, Sendable {
    let id: UInt32
    let description: String
    let storageType: UInt16
    let filesystemType: UInt16
    let maxCapacity: UInt64
    let freeSpace: UInt64
    
    var usedSpace: UInt64 { max(0, maxCapacity - freeSpace) }
    
    var freeSpaceFormatted: String {
        ByteCountFormatter.string(fromByteCount: Int64(freeSpace), countStyle: .file)
    }
    
    var maxCapacityFormatted: String {
        ByteCountFormatter.string(fromByteCount: Int64(maxCapacity), countStyle: .file)
    }
}

/// A connected MTP device with its storages.
struct ConnectedDevice: Identifiable, Hashable, Sendable {
    let id: String
    let friendlyName: String
    let manufacturer: String
    let model: String
    let serialNumber: String
    let storages: [StorageInfo]
    
    static let rootFolderId: UInt32 = 0xFFFFFFFF
}

// MARK: - File/Folder Entry

/// A file or folder on the MTP device.
struct MTPEntry: Identifiable, Hashable, Sendable {
    let id: UInt32
    let name: String
    let size: UInt64
    let modificationDate: Date?
    let isDirectory: Bool
    let parentId: UInt32
    let storageId: UInt32
    let mimeType: String?
    
    var sizeFormatted: String {
        if isDirectory { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
    
    var dateFormatted: String {
        guard let date = modificationDate else { return "—" }
        return date.formatted(.dateTime.month().day().year().hour().minute())
    }
    
    var iconName: String {
        if isDirectory { return "folder.fill" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tiff":
            return "photo.fill"
        case "mp4", "mov", "avi", "mkv", "wmv", "flv", "webm", "3gp":
            return "film.fill"
        case "mp3", "aac", "flac", "ogg", "wav", "m4a", "wma", "opus":
            return "music.note"
        case "pdf":
            return "doc.fill"
        case "doc", "docx", "txt", "rtf", "pages":
            return "doc.text.fill"
        case "xls", "xlsx", "csv", "numbers":
            return "tablecells.fill"
        case "ppt", "pptx", "key":
            return "rectangle.on.rectangle.fill"
        case "zip", "rar", "7z", "tar", "gz", "bz2":
            return "archivebox.fill"
        case "apk":
            return "app.fill"
        case "json", "xml", "html", "css", "js", "swift", "py", "java":
            return "chevron.left.forwardslash.chevron.right"
        default:
            return "doc.fill"
        }
    }
    
    var iconColor: Color {
        if isDirectory { return .accentColor }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp":
            return .purple
        case "mp4", "mov", "avi", "mkv", "wmv":
            return .blue
        case "mp3", "aac", "flac", "ogg", "wav", "m4a":
            return .pink
        case "pdf":
            return .red
        case "zip", "rar", "7z":
            return .orange
        case "apk":
            return .green
        default:
            return .secondary
        }
    }
}

// MARK: - Transfer Models

/// Direction of a file transfer.
enum TransferDirection: Sendable {
    case upload    // Mac → Phone
    case download  // Phone → Mac
}

/// State of a transfer.
enum TransferState: Equatable, Sendable {
    case queued
    case transferring
    case completed
    case failed(String)
    case cancelled
}

/// Represents a single file transfer.
struct TransferItem: Identifiable, Sendable {
    let id: UUID
    let name: String
    let direction: TransferDirection
    let sourcePath: String
    let destinationPath: String
    let totalBytes: UInt64
    
    var transferredBytes: UInt64 = 0
    var state: TransferState = .queued
    var startTime: Date?
    var endTime: Date?
    
    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(transferredBytes) / Double(totalBytes)
    }
    
    var progressFormatted: String {
        "\(Int(progress * 100))%"
    }
    
    var speedFormatted: String {
        guard let start = startTime, transferredBytes > 0 else { return "" }
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed > 0 else { return "" }
        let bytesPerSec = Double(transferredBytes) / elapsed
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .file) + "/s"
    }
    
    var etaFormatted: String {
        guard let start = startTime, transferredBytes > 0, totalBytes > transferredBytes else { return "" }
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed > 0 else { return "" }
        let bytesPerSec = Double(transferredBytes) / elapsed
        guard bytesPerSec > 0 else { return "" }
        let remaining = Double(totalBytes - transferredBytes) / bytesPerSec
        let seconds = Int(remaining)
        if seconds < 60 { return "\(seconds)s left" }
        let minutes = seconds / 60
        let secs = seconds % 60
        return "\(minutes)m \(secs)s left"
    }
    
    var statusText: String {
        switch state {
        case .queued: return "Queued"
        case .transferring: return speedFormatted.isEmpty ? "Transferring…" : speedFormatted
        case .completed: return "Complete"
        case .failed(let error): return "Failed: \(error)"
        case .cancelled: return "Cancelled"
        }
    }
}

// MARK: - Navigation

/// A breadcrumb path segment.
struct PathSegment: Identifiable, Hashable {
    let id: UInt32
    let name: String
}

// MARK: - View Mode

enum ViewMode: String, CaseIterable {
    case grid
    case list
}

// MARK: - Errors

enum MTPError: LocalizedError {
    case deviceNotFound
    case connectionFailed
    case transferFailed(String)
    case operationFailed(String)
    case notConnected
    case noStorage
    
    var errorDescription: String? {
        switch self {
        case .deviceNotFound: return "Device not found"
        case .connectionFailed: return "Failed to connect to device"
        case .transferFailed(let msg): return "Transfer failed: \(msg)"
        case .operationFailed(let msg): return "Operation failed: \(msg)"
        case .notConnected: return "No device connected"
        case .noStorage: return "No storage available on device"
        }
    }
}