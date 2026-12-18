import Foundation

/// Checks GitHub Releases for a newer MacFerry build. Mirrors the Splash
/// Launcher updater: compare the latest release tag against the embedded
/// CFBundleShortVersionString; surface changelog + install from the sheet.
@Observable
@MainActor
final class UpdateChecker {

    struct Release: Equatable {
        let tag: String
        let version: String
        let body: String
        let zipAssetURL: URL?
        let htmlURL: String
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case failed(String)
    }

    private(set) var state: State = .idle

    /// Set by any trigger (sidebar banner, Settings button) to open the sheet.
    var shouldOpenSheet = false

    var isUpdateAvailable: Bool {
        if case .available = state { return true }
        return false
    }

    /// Repo whose releases are polled. Overridable via UserDefaults so the
    /// flow can be exercised against any repo before MacFerry's own exists.
    static var repoSlug: String {
        UserDefaults.standard.string(forKey: "MacFerryUpdateRepo") ?? "Rdx-ai-art/MacFerry"
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    func check(manual: Bool = false) {
        state = .checking
        let slug = Self.repoSlug
        guard let url = URL(string: "https://api.github.com/repos/\(slug)/releases/latest") else {
            state = .failed("Invalid repository slug \(slug)")
            return
        }
        var req = URLRequest(url: url)
        req.setValue("MacFerry-updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            DispatchQueue.main.async {
                if let err {
                    self.state = .failed(err.localizedDescription)
                    return
                }
                guard let http = resp as? HTTPURLResponse else {
                    self.state = .failed("No response from GitHub")
                    return
                }
                // No releases published yet — silent on auto-check, explicit on manual.
                if http.statusCode == 404 {
                    self.state = manual ? .failed("No releases published yet.") : .upToDate
                    return
                }
                guard (200..<300).contains(http.statusCode) else {
                    self.state = .failed("GitHub returned \(http.statusCode)")
                    return
                }
                guard let data,
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                else {
                    self.state = .failed("Unreadable release payload")
                    return
                }
                let tag = json["tag_name"] as? String ?? ""
                let body = json["body"] as? String ?? ""
                let html = json["html_url"] as? String ?? ""
                let assets = (json["assets"] as? [[String: Any]]) ?? []
                let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
                let zipURL = (zip?["browser_download_url"] as? String).flatMap(URL.init(string:))
                let remote = Self.stripV(tag)
                if Self.isNewer(remote, than: Self.currentVersion) {
                    self.state = .available(Release(tag: tag, version: remote, body: body,
                                                    zipAssetURL: zipURL, htmlURL: html))
                } else {
                    self.state = .upToDate
                }
            }
        }.resume()
    }

    static func stripV(_ s: String) -> String {
        s.hasPrefix("v") || s.hasPrefix("V") ? String(s.dropFirst()) : s
    }

    /// Lexicographic semver compare on dot-separated integer components.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}