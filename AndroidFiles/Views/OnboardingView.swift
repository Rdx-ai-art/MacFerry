import SwiftUI
import AppKit

// MARK: - Spotlight model

/// A highlighted region on a screenshot, in normalized (0–1) coordinates.
/// Order in the array == the number shown on the screenshot (1, 2, 3…).
struct SpotlightShot: Identifiable {
    let id = UUID()
    var rect: CGRect
}

struct SpotlightSpec {
    var image: String
    var aspect: CGFloat = 1.325   // app screenshots are ~2176×1642
    var spots: [SpotlightShot]
}

// MARK: - Step model

struct OnboardingStep {
    let title: String
    let intro: String
    let accent: Color
    var spotlight: SpotlightSpec? = nil
    var sideBySide: String? = nil        // extra screenshot shown beside the spotlight
    var instructions: [String] = []      // numbered, matches spotlight.spots order
}

enum OnboardingContent {
    static let steps: [OnboardingStep] = [
        .init(title: "Step 1 · Board the ferry",
              intro: "Plug your Android in over USB, then click it in the sidebar to open its storage.",
              accent: Color.accentColor,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.020, y: 0.085, width: 0.200, height: 0.050)),  // 1 device row
                  .init(rect: CGRect(x: 0.020, y: 0.240, width: 0.120, height: 0.050)),  // 2 rescan
              ]),
              instructions: ["Your device docks here once connected",
                              "Not showing up? Hit Rescan"]),
        .init(title: "Step 2 · Explore the cargo hold",
              intro: "Browse your phone's storage the way you'd expect — fast and familiar.",
              accent: .teal,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.240, y: 0.120, width: 0.740, height: 0.440)),  // 1 folder grid
                  .init(rect: CGRect(x: 0.240, y: 0.060, width: 0.740, height: 0.045)),  // 2 search
                  .init(rect: CGRect(x: 0.850, y: 0.012, width: 0.140, height: 0.045)),  // 3 toolbar
              ]),
              instructions: ["Browse folders in grid or list view",
                              "Search to find anything instantly",
                              "Switch view, create folders, refresh here"]),
        .init(title: "Step 3 · Ship the goods",
              intro: "Move files both directions — Mac ⇄ phone — and watch them land.",
              accent: .green,
              spotlight: SpotlightSpec(image: "onboard_dl_grid", spots: [
                  .init(rect: CGRect(x: 0.260, y: 0.140, width: 0.260, height: 0.110)),  // 1 drag files
                  .init(rect: CGRect(x: 0.230, y: 0.730, width: 0.760, height: 0.170)),  // 2 transfers panel
              ]),
              sideBySide: "onboard_finder",
              instructions: ["Drag files between the two windows",
                              "Watch live progress in the Transfers panel"]),
        .init(title: "Step 4 · Tidy the deck",
              intro: "Keep your cargo in order; set your download folder in Settings.",
              accent: .purple,
              spotlight: SpotlightSpec(image: "onboard_dl_list", spots: [
                  .init(rect: CGRect(x: 0.850, y: 0.012, width: 0.140, height: 0.045)),  // 1 toolbar
                  .init(rect: CGRect(x: 0.250, y: 0.130, width: 0.710, height: 0.090)),  // 2 file rows
              ]),
              instructions: ["Create folders & refresh here",
                              "Rename or delete files (with a safety net)"]),
    ]
}

// MARK: - Easing helper

@inline(__always) private func smooth(_ q: CGFloat) -> CGFloat { q * q * (3 - 2 * q) }

// MARK: - Onboarding Carousel

struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var page = UserDefaults.standard.integer(forKey: "MacFerryOnboardBootPage")
    @State private var dir: CGFloat = 1   // +1 forward, −1 back (drives transition direction)
    private let pageCount = OnboardingContent.steps.count + 2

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
            insertion: .move(edge: dir > 0 ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: dir > 0 ? .leading : .trailing).combined(with: .opacity)))
        .animation(.easeInOut(duration: 0.35), value: page)
    }

    private var footerRow: some View {
        HStack {
            ProgressDots(total: pageCount, current: page)
            Spacer()
            HStack(spacing: 10) {
                if page > 0 {
                    Button("Back") { dir = -1; withAnimation(.easeInOut) { page -= 1 } }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Button(page == pageCount - 1 ? "Cast Off ⚓" : "Next") {
                    if page == pageCount - 1 { finish() }
                    else { dir = 1; withAnimation(.easeInOut) { page += 1 } }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    private func finish() { onFinish() }

    private var oceanBackground: some View {
        LinearGradient(
            colors: [Color(red: 0.04, green: 0.16, blue: 0.32),
                     Color(red: 0.08, green: 0.34, blue: 0.52),
                     Color(red: 0.10, green: 0.48, blue: 0.60)],
            startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Numbered spotlight screenshot (fills the scene)

/// Screenshot maximized to the available space, dimmed except punched highlight
/// holes, with numbered badges that light up one at a time (no text labels).
struct SpotlightNumbered: View {
    let spec: SpotlightSpec
    let accent: Color
    @State private var start = Date()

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

                Rectangle()
                    .fill(.black.opacity(0.55))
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

                TimelineView(.animation) { tl in
                    let n = max(1, spec.spots.count)
                    let active = Int(tl.date.timeIntervalSince(start) / 1.4) % n
                    ForEach(Array(spec.spots.enumerated()), id: \.offset) { i, s in
                        NumberBadge(number: i + 1, active: i == active, accent: accent)
                            .position(x: s.rect.midX * fitW, y: s.rect.midY * fitH)
                    }
                }
            }
            .frame(width: fitW, height: fitH)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Circular number badge; the active one glows and pulses.
struct NumberBadge: View {
    let number: Int
    let active: Bool
    let accent: Color
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(active ? accent : Color.black.opacity(0.55))
                .frame(width: 30, height: 30)
            Circle()
                .stroke(accent.opacity(active ? 0.9 : 0.45), lineWidth: 2)
                .frame(width: 30, height: 30)
            Text("\(number)")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
        .shadow(color: accent.opacity(active ? 0.9 : 0), radius: pulse && active ? 14 : 0)
        .scaleEffect(active && pulse ? 1.12 : 1.0)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Welcome Page (animated ferry with extracted icons)

private struct FerryWelcomePage: View {
    @State private var start = Date()

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Welcome aboard")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
            MacFerryWordmark(size: 44)          // "MacFerry" + ANDROID FILE TRANSFER tagline

            VoyageRow(start: start)
                .frame(height: 150)
                .padding(.top, 6)

            WaveStrip().frame(height: 36)
            Spacer()
        }
        .padding(.horizontal, 40)
    }
}

/// Mac (left) ⇄ boat ⇄ Android (right). The boat dwells at each port, sails
/// across, flips to face its return direction, and loops.
private struct VoyageRow: View {
    let start: Date

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let xL = -W * 0.30
            let xR = W * 0.30
            // cycle: dwell-L 0.9 · sail-R 2.3 · dwell-R 0.9 · sail-L 2.3  = 6.4s
            TimelineView(.animation) { tl in
                let p = CGFloat(tl.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 6.4)
                let seg = p < 0.9 ? 0 : (p < 3.2 ? 1 : (p < 4.1 ? 2 : 3))
                let x = seg == 0 ? xL
                      : seg == 1 ? xL + (xR - xL) * smooth((p - 0.9) / 2.3)
                      : seg == 2 ? xR
                      : xR + (xL - xR) * smooth((p - 4.1) / 2.3)
                let flip: CGFloat = seg >= 2 ? -1 : 1

                ZStack {
                    Capsule().fill(.white.opacity(0.16)).frame(width: W * 0.66, height: 3)

                    HStack {
                        PortIcon(image: "onboard_mac", label: "Mac")
                        Spacer()
                        PortIcon(image: "onboard_android", label: "Android")
                    }
                    .frame(width: W * 0.72)

                    Image("onboard_boat")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 130)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                        .offset(x: x, y: -6)
                        .scaleEffect(x: flip)
                }
                .frame(width: W, height: geo.size.height)
            }
        }
    }
}

private struct PortIcon: View {
    let image: String
    let label: String
    var body: some View {
        VStack(spacing: 6) {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            Text(label)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}

private struct WaveStrip: View {
    @State private var shift = false
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { _ in WaveCrest().frame(width: geo.size.width / 6) }
            }
            .offset(x: shift ? -geo.size.width / 6 : 0)
        }
        .clipped()
        .onAppear {
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { shift = true }
        }
    }
}

private struct WaveCrest: View {
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 18))
            p.addCurve(to: CGPoint(x: 60, y: 18), control1: CGPoint(x: 15, y: 6), control2: CGPoint(x: 45, y: 6))
            p.addCurve(to: CGPoint(x: 120, y: 18), control1: CGPoint(x: 75, y: 30), control2: CGPoint(x: 105, y: 30))
        }
        .stroke(.white.opacity(0.22), lineWidth: 3)
    }
}

// MARK: - Feature Page

private struct FeaturePage: View {
    let step: OnboardingStep

    var body: some View {
        VStack(spacing: 10) {
            Text(step.title)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
            Text(step.intro)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)

            if let spec = step.spotlight {
                if let side = step.sideBySide {
                    TransferVoyage(spec: spec, sideImage: side, accent: step.accent)
                } else {
                    SpotlightNumbered(spec: spec, accent: step.accent)
                }
            }

            NumberedInstructions(instructions: step.instructions, accent: step.accent)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 4)
    }
}

/// Step 3: MacFerry + Finder side by side, with the file-laden ferry gliding
/// between them (dwelling + flipping like the welcome voyage).
private struct TransferVoyage: View {
    let spec: SpotlightSpec
    let sideImage: String
    let accent: Color
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            TimelineView(.animation) { tl in
                let p = CGFloat(tl.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 6.0)
                let xL = -W * 0.24
                let xR = W * 0.24
                let seg = p < 0.8 ? 0 : (p < 2.8 ? 1 : (p < 3.6 ? 2 : 3))
                let x = seg == 0 ? xL
                      : seg == 1 ? xL + (xR - xL) * smooth((p - 0.8) / 2.0)
                      : seg == 2 ? xR
                      : xR + (xL - xR) * smooth((p - 3.6) / 2.0)
                let flip: CGFloat = seg >= 2 ? -1 : 1

                ZStack {
                    HStack(spacing: 16) {
                        SpotlightNumbered(spec: spec, accent: accent)
                        Image(sideImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                    }
                    .frame(width: W, height: geo.size.height)

                    Image("onboard_boat")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 96)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                        .offset(x: x, y: geo.size.height * 0.18)
                        .scaleEffect(x: flip)
                }
            }
        }
    }
}

/// Numbered instruction list mirroring the on-screenshot badge numbers.
private struct NumberedInstructions: View {
    let instructions: [String]
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(instructions.enumerated()), id: \.offset) { i, text in
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(accent).frame(width: 22, height: 22)
                        Text("\(i + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    }
                    Text(text).font(.callout).foregroundStyle(.white.opacity(0.92))
                }
            }
        }
        .padding(.horizontal, 48)
        .padding(.top, 2)
    }
}

// MARK: - Finale Page

private struct FinalePage: View {
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("⚓").font(.system(size: 68))
                .scaleEffect(pulse ? 1.08 : 0.96)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            Text("You're all set — cast off!")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
            Text("That's the whole voyage. Bon voyage with MacFerry. 🍎 ⇄ 🤖")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            Spacer()
            Text("You can replay this tour anytime from Settings → Show Tutorial.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.65))
                .padding(.bottom, 8)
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