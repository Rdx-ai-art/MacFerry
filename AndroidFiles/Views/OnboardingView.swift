import SwiftUI
import AppKit

// MARK: - Spotlight model

/// Where to place a spot's callout label relative to its highlight ring.
enum LabelPos { case auto, above, below, right }

/// A highlighted region on a screenshot, in normalized (0–1) coordinates.
struct SpotlightShot: Identifiable {
    let id = UUID()
    var rect: CGRect      // x, y, width, height as fractions of the image
    var label: String
    var labelPos: LabelPos = .auto
}

/// Which bundled screenshot a step spotlights, plus its highlight regions.
struct SpotlightSpec {
    var image: String
    var aspect: CGFloat = 1.325   // screenshots are ~2176×1642
    var spots: [SpotlightShot]
}

// MARK: - Step model

struct OnboardingStep {
    let symbol: String
    let title: String
    let body: String
    let bullets: [String]
    let accent: Color
    var spotlight: SpotlightSpec? = nil
}

enum OnboardingContent {
    static let steps: [OnboardingStep] = [
        .init(symbol: "cable.connector",
              title: "Step 1 · Board the ferry",
              body: "Plug your Android in over USB — it docks in the sidebar. Click it to open its storage.",
              bullets: ["Your device appears here once connected",
                        "Click the device to browse its storage",
                        "Not docking? Hit Rescan"],
              accent: Color.accentColor,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.020, y: 0.085, width: 0.200, height: 0.050), label: "Your device", labelPos: .right),
                  .init(rect: CGRect(x: 0.020, y: 0.240, width: 0.120, height: 0.050), label: "Rescan", labelPos: .right),
              ])),
        .init(symbol: "square.grid.2x2",
              title: "Step 2 · Explore the cargo hold",
              body: "Browse your phone's storage the way you'd expect — fast and familiar.",
              bullets: ["Grid or list view, whichever suits the cargo",
                        "Breadcrumbs + search to find anything instantly",
                        "Sizes, dates, and types at a glance"],
              accent: .teal,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.240, y: 0.120, width: 0.740, height: 0.440), label: "Browse folders", labelPos: .below),
                  .init(rect: CGRect(x: 0.240, y: 0.060, width: 0.740, height: 0.045), label: "Search", labelPos: .below),
                  .init(rect: CGRect(x: 0.850, y: 0.012, width: 0.140, height: 0.045), label: "View · New · Refresh", labelPos: .above),
              ])),
        .init(symbol: "arrow.up.arrow.down.circle.fill",
              title: "Step 3 · Ship the goods",
              body: "Move files both directions — Mac to phone, phone to Mac — and watch them land.",
              bullets: ["Drag files between Finder and your device",
                        "Downloads land in a folder you choose",
                        "Live progress lives in the Transfers panel"],
              accent: .green,
              spotlight: SpotlightSpec(image: "onboard_dl_grid", spots: [
                  .init(rect: CGRect(x: 0.230, y: 0.730, width: 0.760, height: 0.170), label: "Live transfer progress"),
                  .init(rect: CGRect(x: 0.260, y: 0.140, width: 0.260, height: 0.110), label: "Drag to send"),
              ])),
        .init(symbol: "sparkles",
              title: "Step 4 · Tidy the deck",
              body: "Keep your cargo in order without leaving the harbor.",
              bullets: ["Rename, delete (with a safety net), new folders",
                        "Set your download folder in Settings",
                        "About + Help (⌘/) whenever you need a hand"],
              accent: .purple,
              spotlight: SpotlightSpec(image: "onboard_dl_list", spots: [
                  .init(rect: CGRect(x: 0.850, y: 0.012, width: 0.140, height: 0.045), label: "New folder · Refresh"),
                  .init(rect: CGRect(x: 0.250, y: 0.130, width: 0.710, height: 0.090), label: "Rename · Delete"),
              ])),
    ]
}

// MARK: - Onboarding Carousel

/// Full-window "board the ferry" intro: an animated welcome, spotlight
/// screenshots of the real app per feature, and a finale.
struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var page = 0
    private let pageCount = OnboardingContent.steps.count + 2  // welcome + features + finale

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            pager
            footerRow
        }
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .background(oceanBackground)
    }

    private var headerRow: some View {
        HStack {
            Spacer()
            Button("Skip") { finish() }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.75))
                .font(.callout)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var pager: some View {
        Group {
            if page == 0 {
                FerryWelcomePage()
            } else if page == pageCount - 1 {
                FinalePage()
            } else {
                FeaturePage(step: OnboardingContent.steps[page - 1])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(page)
        .transition(.asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)))
        .animation(.easeInOut(duration: 0.35), value: page)
    }

    private var footerRow: some View {
        HStack {
            ProgressDots(total: pageCount, current: page)
            Spacer()
            HStack(spacing: 10) {
                if page > 0 {
                    Button("Back") { withAnimation(.easeInOut) { page -= 1 } }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Button(page == pageCount - 1 ? "Cast Off ⚓" : "Next") {
                    if page == pageCount - 1 { finish() }
                    else { withAnimation(.easeInOut) { page += 1 } }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    private func finish() {
        onFinish()
    }

    private var oceanBackground: some View {
        LinearGradient(
            colors: [Color(red: 0.04, green: 0.16, blue: 0.32),
                     Color(red: 0.08, green: 0.34, blue: 0.52),
                     Color(red: 0.10, green: 0.48, blue: 0.60)],
            startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Spotlight Screenshot

/// A bundled screenshot with dimmed surroundings, punched highlight holes,
/// pulsing accent rings, and auto-placed callout labels.
struct SpotlightScreenshot: View {
    let spec: SpotlightSpec
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            let fitW = min(geo.size.width, geo.size.height * spec.aspect)
            let fitH = fitW / spec.aspect

            ZStack {
                Image(spec.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: fitW, height: fitH)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)

                // Dim everything except the highlight holes.
                Rectangle()
                    .fill(.black.opacity(0.62))
                    .frame(width: fitW, height: fitH)
                    .mask(
                        ZStack {
                            Rectangle().fill(.white).frame(width: fitW, height: fitH)
                            ForEach(spec.spots) { s in
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(.black)
                                    .frame(width: s.rect.width * fitW, height: s.rect.height * fitH)
                                    .position(x: s.rect.midX * fitW, y: s.rect.midY * fitH)
                            }
                        }
                    )

                // Pulsing ring + label per spot.
                ForEach(spec.spots) { s in
                    let cx = s.rect.midX * fitW
                    let cy = s.rect.midY * fitH
                    let hw = s.rect.width * fitW
                    let hh = s.rect.height * fitH

                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.accentColor, lineWidth: 2.5)
                        .frame(width: hw, height: hh)
                        .position(x: cx, y: cy)
                        .shadow(color: Color.accentColor.opacity(0.9), radius: pulse ? 12 : 4)
                        .scaleEffect(pulse ? 1.015 : 1.0)

                    // Label placement: explicit, or auto (below near the top edge, else above).
                    let pos: LabelPos = s.labelPos == .auto ? (s.rect.minY > 0.10 ? .above : .below) : s.labelPos
                    let lx = pos == .right ? min(fitW - 70, cx + hw / 2 + 74) : min(max(cx, 70), fitW - 70)
                    let ly = pos == .above ? max(16, cy - hh / 2 - 16)
                             : (pos == .below ? min(fitH - 16, cy + hh / 2 + 16) : cy)
                    Text(s.label)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.accentColor.opacity(0.6), lineWidth: 1))
                        .position(x: lx, y: ly)
                }
            }
            .frame(width: fitW, height: fitH)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Welcome Page (animated ferry)

private struct FerryWelcomePage: View {
    @State private var sail = false
    @State private var bob = false
    @State private var waveShift = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("Welcome aboard MacFerry!")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
            Text("Your ferry across the channel between Mac and Android —\nfiles shuttle over without the mounting drama.")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)

            ZStack {
                Capsule().fill(.white.opacity(0.18)).frame(width: 340, height: 3)
                HStack(spacing: 0) {
                    CharacterBadge(emoji: "🍎", label: "Mac")
                    Spacer()
                    CharacterBadge(emoji: "🤖", label: "Android")
                }
                .frame(width: 380)

                Text("⛴️")
                    .font(.system(size: 54))
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    .offset(x: sail ? 160 : -160, y: bob ? -7 : 7)
            }
            .frame(height: 130)
            .padding(.top, 8)

            WaveStrip(shift: waveShift).frame(height: 40)
            Spacer()
        }
        .padding(.horizontal, 40)
        .onAppear {
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { sail = true }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { bob = true }
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { waveShift = true }
        }
    }
}

private struct CharacterBadge: View {
    let emoji: String
    let label: String
    var body: some View {
        VStack(spacing: 6) {
            Text(emoji).font(.system(size: 56))
            Text(label).font(.headline).foregroundStyle(.white.opacity(0.9))
        }
    }
}

private struct WaveStrip: View {
    let shift: Bool
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { _ in WaveCrest().frame(width: geo.size.width / 6) }
            }
            .offset(x: shift ? -geo.size.width / 6 : 0)
        }
        .clipped()
    }
}

private struct WaveCrest: View {
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 20))
            p.addCurve(to: CGPoint(x: 60, y: 20), control1: CGPoint(x: 15, y: 8), control2: CGPoint(x: 45, y: 8))
            p.addCurve(to: CGPoint(x: 120, y: 20), control1: CGPoint(x: 75, y: 32), control2: CGPoint(x: 105, y: 32))
        }
        .stroke(.white.opacity(0.25), lineWidth: 3)
    }
}

// MARK: - Feature Page

private struct FeaturePage: View {
    let step: OnboardingStep

    var body: some View {
        VStack(spacing: 10) {
            if let spec = step.spotlight {
                SpotlightScreenshot(spec: spec)
                    .frame(maxHeight: 320)
                    .padding(.top, 2)
            } else {
                illustrationBadge
            }

            Text(step.title)
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.white)
            Text(step.body)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)

            HStack(alignment: .top, spacing: 24) {
                ForEach(step.bullets, id: \.self) { bullet in
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(step.accent)
                        Text(bullet).font(.callout).foregroundStyle(.white.opacity(0.92))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 32)
    }

    private var illustrationBadge: some View {
        ZStack {
            Circle().fill(step.accent.opacity(0.22)).frame(width: 120, height: 120)
            Circle().stroke(step.accent.opacity(0.5), lineWidth: 2).frame(width: 120, height: 120)
            Image(systemName: step.symbol)
                .font(.system(size: 50, weight: .medium))
                .foregroundStyle(step.accent)
                .symbolRenderingMode(.hierarchical)
        }
        .shadow(color: step.accent.opacity(0.35), radius: 18, y: 6)
        .padding(.top, 20)
    }
}

// MARK: - Finale Page

private struct FinalePage: View {
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Text("⚓").font(.system(size: 72))
                .scaleEffect(pulse ? 1.08 : 0.96)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            Text("You're all set — cast off!")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
            Text("That's the whole voyage.\nBon voyage with MacFerry. 🍎 ⇄ 🤖")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Progress Dots

private struct ProgressDots: View {
    let total: Int
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<total, id: \.self) { i in
                Circle()
                    .fill(.white.opacity(i == current ? 0.95 : 0.35))
                    .frame(width: i == current ? 10 : 7, height: i == current ? 10 : 7)
                    .animation(.spring(duration: 0.3), value: current)
            }
        }
    }
}