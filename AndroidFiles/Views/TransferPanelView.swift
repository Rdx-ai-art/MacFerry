import SwiftUI
import AppKit

/// Bottom panel showing active file transfers with progress.
struct TransferPanelView: View {
    @Environment(AppModel.self) private var model
    
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            
            // Header
            HStack {
                Label("Transfers", systemImage: "arrow.up.arrow.down.circle.fill")
                    .font(.headline)
                
                Spacer()
                
                Text("Save to: \(model.downloadDirectory.path)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                
                Text("\(activeCount) active")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                Button("Clear") {
                    model.clearCompletedTransfers()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            
            // Transfer list
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.transfers.reversed()) { transfer in
                        TransferRow(transfer: transfer)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: 180)
        }
        .background(.ultraThinMaterial)
    }
    
    private var activeCount: Int {
        model.transfers.filter { $0.state == .transferring || $0.state == .queued }.count
    }
}

// MARK: - Transfer Row

struct TransferRow: View {
    let transfer: TransferItem
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                // Direction icon
                Image(systemName: transfer.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(transfer.direction == .upload ? .green : .blue)
                
                Text(transfer.name)
                    .font(.subheadline)
                    .lineLimit(1)
                
                Spacer()
                
                // Status
                Text(transfer.statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                
                // Size
                Text(transfer.sizeText)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                
                // Reveal completed downloads in Finder
                if transfer.state == .completed, transfer.direction == .download {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: transfer.destinationPath)])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Show in Finder")
                }
            }
            
            // Progress bar
            if transfer.state == .transferring || transfer.state == .queued {
                ProgressView(value: transfer.progress)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
            }
            
            // Error message
            if case .failed(let message) = transfer.state {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.05))
        )
    }
    
    private var statusColor: Color {
        switch transfer.state {
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .orange
        default: return .secondary
        }
    }
}

// MARK: - TransferItem Size Text Extension

extension TransferItem {
    var sizeText: String {
        let transferred = ByteCountFormatter.string(fromByteCount: Int64(transferredBytes), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
        return "\(transferred) / \(total)"
    }
}