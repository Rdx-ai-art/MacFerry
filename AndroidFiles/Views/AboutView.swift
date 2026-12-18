import SwiftUI
import AppKit

// MARK: - MacFerry Wordmark

/// The MacFerry brand wordmark: "Mac" in the primary text color and "Ferry"
/// in the brand azure, over a wide-tracked tagline. All colors are adaptive,
/// so it reads correctly in both light and dark mode (the logo's charcoal
/// "Mac" would vanish on the dark UI, so it uses Color.primary instead).
struct MacFerryWordmark: View {
    var tagline: String = "ANDROID FILE TRANSFER"
    var size: CGFloat = 46
    var shadowRadius: CGFloat = 6

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text("Mac")
                    .foregroundStyle(Color.primary)
                Text("Ferry")
                    .foregroundStyle(Color.accentColor)
            }
            .font(.system(size: size, weight: .semibold))
            .shadow(color: .black.opacity(shadowRadius > 0 ? 0.12 : 0), radius: shadowRadius, y: shadowRadius / 3)

            if !tagline.isEmpty {
                Text(tagline)
                    .font(.system(size: max(9, size * 0.2), weight: .medium))
                    .tracking(size * 0.16)
                    .foregroundStyle(Color.secondary)
                    .padding(.leading, size * 0.16)  // balance the trailing tracking
            }
        }
    }
}

// MARK: - About Window

/// Custom About view — replaces the system panel so it can carry the MacFerry
/// wordmark and tagline, which the standard About box cannot render. Also
/// surfaces the developer (GitHub profile + repo links) and recent projects.
struct AboutView: View {
    struct RepoLink: Identifiable {
        let id = UUID()
        let name: String
        let url: String
        let desc: String
    }

    static let profileURL = "https://github.com/Rdx-ai-art"
    static let repoURL = "https://github.com/Rdx-ai-art/MacFerry"
    static let developer = "Rdx-ai-art"

    @State private var avatarURL: URL?
    @State private var repos: [RepoLink] = []

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .padding(.top, 32)

            MacFerryWordmark(size: 40)
                .padding(.top, 16)

            VStack(spacing: 4) {
                Text("Version \(shortVersion) (\(buildVersion))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(copyright)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 20)

            Divider().padding(.horizontal, 24).padding(.top, 20)

            // Developer row: GitHub avatar + name + profile link.
            HStack(spacing: 12) {
                AsyncImage(url: avatarURL) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    case .failure, .empty:
                        Circle().fill(Color.secondary.opacity(0.25))
                    @unknown default:
                        Circle().fill(Color.secondary.opacity(0.25))
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Developed by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Self.developer)
                        .font(.headline)
                }
                Spacer()
                Link(destination: URL(string: Self.profileURL)!) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title)
                        .foregroundStyle(Color.accentColor)
                }
                .help("Open GitHub profile")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            HStack(spacing: 18) {
                Link("GitHub Profile", destination: URL(string: Self.profileURL)!)
                Link("MacFerry Repository", destination: URL(string: Self.repoURL)!)
            }
            .font(.callout)
            .padding(.bottom, 16)

            if !repos.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("RECENT PROJECTS")
                        .font(.caption.weight(.semibold))
                        .tracking(1)
                        .foregroundStyle(.secondary)
                    ForEach(repos) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Link(r.name, destination: URL(string: r.url)!)
                                .font(.callout.weight(.medium))
                            if !r.desc.isEmpty {
                                Text(r.desc)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .frame(width: 400)
        .task { await loadGitHub() }
    }

    private func loadGitHub() async {
        let ua = "MacFerry-about"
        // Avatar
        if let av = await fetchJSON("https://api.github.com/users/\(Self.developer)", ua: ua) as? [String: Any],
           let s = av["avatar_url"] as? String {
            avatarURL = URL(string: s)
        }
        // Recent repos, most recently pushed first; the raw upstream port
        // ("splash") is excluded — only the user's own launcher counts.
        if let arr = await fetchJSON("https://api.github.com/users/\(Self.developer)/repos?sort=pushed&per_page=8", ua: ua) as? [[String: Any]] {
            repos = arr.compactMap { r -> RepoLink? in
                guard let name = r["name"] as? String,
                      let url = r["html_url"] as? String,
                      name.lowercased() != "splash" else { return nil }
                return RepoLink(name: name, url: url, desc: (r["description"] as? String) ?? "")
            }.prefix(4).map { $0 }
        }
    }

    private func fetchJSON(_ string: String, ua: String) async -> Any? {
        guard let url = URL(string: string) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    private var buildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
    private var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
            ?? "Copyright © 2026. All rights reserved."
    }
}

/// Presents the custom About window as a cached, non-resizable panel. Kept so
/// repeated opens reuse the same window instead of stacking new ones.
@MainActor
enum AboutWindowPresenter {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: AboutView())
            let w = NSWindow(contentViewController: hosting)
            w.styleMask = [.titled, .closable]
            w.title = "About MacFerry"
            w.isReleasedWhenClosed = false
            w.setContentSize(hosting.view.fittingSize)
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}