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
/// wordmark and tagline, which the standard About box cannot render.
struct AboutView: View {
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
            .padding(.bottom, 28)
        }
        .frame(width: 360)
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