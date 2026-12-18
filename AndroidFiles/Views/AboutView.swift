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
        var icon: NSImage?
    }

    static let profileURL = "https://github.com/Rdx-ai-art"
    static let repoURL = "https://github.com/Rdx-ai-art/MacFerry"
    static let developer = "Rdx-ai-art"

    @State private var avatarURL: URL?
    @State private var repos: [RepoLink] = AboutView.defaultRepos
    @State private var online = false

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
                    .foregroundStyle(.secondary)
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
                        // Bundled avatar so the profile pic shows offline too.
                        Image("about_avatar").resizable().scaledToFill()
                    @unknown default:
                        Image("about_avatar").resizable().scaledToFill()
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
                .linkCursor()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            HStack(spacing: 18) {
                Link("GitHub Profile", destination: URL(string: Self.profileURL)!)
                    .linkCursor()
                Link("MacFerry Repository", destination: URL(string: Self.repoURL)!)
                    .linkCursor()
            }
            .font(.callout)
            .padding(.bottom, 16)

            if !repos.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(online ? "RECENT PROJECTS" : "OTHER PROJECTS")
                        .font(.caption.weight(.semibold))
                        .tracking(1)
                        .foregroundStyle(.secondary)
                    ForEach(repos) { r in
                        HStack(alignment: .top, spacing: 10) {
                            Group {
                                if let icon = r.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 26, height: 26)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    Image(systemName: "shippingbox.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 26, height: 26)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Link(r.name, destination: URL(string: r.url)!)
                                    .font(.callout.weight(.medium))
                                    .linkCursor()
                                if !r.desc.isEmpty {
                                    Text(r.desc)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .frame(width: 400)
        .preferredColorScheme(.dark)
        .background(FerryPalette.panelDark)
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
            let live = arr.compactMap { r -> RepoLink? in
                guard let name = r["name"] as? String,
                      let url = r["html_url"] as? String,
                      name.lowercased() != "splash" else { return nil }
                return RepoLink(name: name, url: url, desc: (r["description"] as? String) ?? "",
                                 icon: Self.icon(for: name))
            }.prefix(4).map { $0 }
            if !live.isEmpty {
                repos = live
                online = true
            }
        }
    }

    /// Offline fallback list (shown under "OTHER PROJECTS" until a live fetch
    /// succeeds); icons resolve from local Pinokio/app bundles when present.
    static let defaultRepos: [RepoLink] = [
        RepoLink(name: "SplashM1-launcher", url: "https://github.com/Rdx-ai-art/SplashM1-launcher",
                  desc: "Native macOS app to start, stop and monitor a local Splash-M1 LLM server.",
                  icon: icon(for: "SplashM1-launcher")),
        RepoLink(name: "FlashVSR.plus.MAC-pinokio", url: "https://github.com/Rdx-ai-art/FlashVSR.plus.MAC-pinokio",
                  desc: "MAC ONLY - Metal GPU optimized Pinokio app for FlashVSR+ video upscaling.",
                  icon: icon(for: "FlashVSR.plus.MAC-pinokio")),
        RepoLink(name: "SeedVR2-MLX.pinokio", url: "https://github.com/Rdx-ai-art/SeedVR2-MLX.pinokio",
                  desc: "MAC ONLY - MLX optimized Pinokio app for SeedVR2 upscale models.",
                  icon: icon(for: "SeedVR2-MLX.pinokio")),
        RepoLink(name: "yue2-mlx.pinokio", url: "https://github.com/Rdx-ai-art/yue2-mlx.pinokio",
                  desc: "MAC ONLY - optimized Pinokio app for YuE2-3B music generation models.",
                  icon: icon(for: "yue2-mlx.pinokio")),
    ]

    /// Best-effort logo for a repo: the Splash Launcher app bundle icon, or the
    /// Pinokio app's icon.png; nil falls back to a generic symbol in the UI.
    static func icon(for name: String) -> NSImage? {
        let lower = name.lowercased()
        if lower.contains("splash") || lower.contains("launcher") {
            for p in ["/Applications/Splash Launcher.app",
                      "/Users/R/Documents/soft/AI/Splash-M1/Launcher-M1-src/dist/Splash Launcher.app"] {
                if FileManager.default.fileExists(atPath: p) {
                    return NSWorkspace.shared.icon(forFile: p)
                }
            }
            return nil
        }
        // Pinokio folders may carry suffixes the GitHub name lacks (e.g.
        // "SeedVR2-MLX-github.pinokio.git" vs repo "SeedVR2-MLX.pinokio"),
        // so match by stem containment rather than exact equality.
        let stem = name.lowercased()
            .replacingOccurrences(of: ".pinokio", with: "")
            .replacingOccurrences(of: ".git", with: "")
        if stem.count >= 6,
           let entries = try? FileManager.default.contentsOfDirectory(atPath: "/Users/R/pinokio/api") {
            for e in entries where e.lowercased().contains(stem) {
                for f in ["icon.png", "assets/icon.png"] {
                    let p = "/Users/R/pinokio/api/\(e)/\(f)"
                    if let img = NSImage(contentsOfFile: p) { return img }
                }
            }
        }
        return nil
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

/// Hand cursor on hover for plain SwiftUI links (which don't set one by default).
extension View {
    func linkCursor() -> some View {
        onHover { inside in
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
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