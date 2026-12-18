import SwiftUI
import AppKit

/// Changelog + install sheet for an available MacFerry update. Presented from
/// the window root (ContentView) so it always shows regardless of nesting.
struct UpdateSheet: View {
    @Environment(AppModel.self) private var model
    @State private var installing = false
    @State private var installError: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 560, height: 480)
    }

    private var release: UpdateChecker.Release? {
        if case let .available(r) = model.updateChecker.state { return r }
        return nil
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.app.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Update available").font(.headline)
                if let r = release {
                    Text("\(UpdateChecker.currentVersion) → \(r.version)")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Done") { model.updateChecker.shouldOpenSheet = false }
                .keyboardShortcut(.cancelAction)
        }
        .padding(14)
    }

    @ViewBuilder private var content: some View {
        if let r = release {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !r.body.isEmpty {
                        Text(r.body).textSelection(.enabled).font(.callout)
                    } else {
                        Text("No changelog provided for this release.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        } else {
            VStack(spacing: 8) {
                Text(stateMessage).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        }
    }

    private var stateMessage: String {
        switch model.updateChecker.state {
        case .checking: return "Checking for updates…"
        case .upToDate: return "You're up to date (\(UpdateChecker.currentVersion))."
        case .failed(let m): return m
        case .available, .idle: return ""
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let r = release, !r.htmlURL.isEmpty {
                Link(destination: URL(string: r.htmlURL)!) {
                    Label("Release page", systemImage: "globe")
                }
                .buttonStyle(.link)
            }
            Spacer()
            if let err = installError {
                Text(err).font(.footnote).foregroundStyle(.red).lineLimit(2)
            }
            if let r = release {
                Button(installing ? "Installing…" : "Download & Install") { install(r) }
                    .disabled(installing || r.zipAssetURL == nil)
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Check Again") { model.updateChecker.check(manual: true) }
            }
        }
        .padding(14)
    }

    /// Download the zip, unpack, replace the running bundle in place, then
    /// relaunch through a detached helper that waits for this PID to exit.
    private func install(_ r: UpdateChecker.Release) {
        guard let zipURL = r.zipAssetURL else { return }
        installing = true
        installError = nil
        Task.detached(priority: .utility) {
            do {
                let (tmpZip, resp) = try await URLSession.shared.download(from: zipURL)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw NSError(domain: "update", code: Int((resp as? HTTPURLResponse)?.statusCode ?? 0))
                }
                let fm = FileManager.default
                let work = fm.temporaryDirectory.appendingPathComponent("MacFerryUpdate-\(UUID().uuidString)")
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
                let destZip = work.appendingPathComponent("update.zip")
                try fm.moveItem(at: tmpZip, to: destZip)
                // ditto -x -k unpacks .app bundles correctly.
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-x", "-k", destZip.path, work.path]
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { throw NSError(domain: "update", code: 1) }
                guard let newApp = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                        .first(where: { $0.pathExtension == "app" }) else {
                    throw NSError(domain: "update", code: 2)
                }
                let current = Bundle.main.bundleURL
                try fm.removeItem(at: current)
                try fm.copyItem(at: newApp, to: current)
                let pid = ProcessInfo.processInfo.processIdentifier
                let helper = """
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; \
                open "\(current.path)"
                """
                let sh = Process()
                sh.executableURL = URL(fileURLWithPath: "/bin/sh")
                sh.arguments = ["-c", helper]
                try sh.run()
                await MainActor.run { NSApp.terminate(nil) }
            } catch {
                await MainActor.run {
                    installing = false
                    installError = "Install failed: \(error.localizedDescription)"
                }
            }
        }
    }
}