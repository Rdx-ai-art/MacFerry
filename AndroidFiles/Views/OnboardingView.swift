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
    var aspect: CGFloat = 1.325
    var spots: [SpotlightShot]
}

// MARK: - Step model

struct OnboardingStep {
    let title: String
    let intro: String
    let accent: Color
    var spotlight: SpotlightSpec? = nil
    var sideBySide: String? = nil
    var instructions: [String] = []
}

enum OnboardingContent {
    static let steps: [OnboardingStep] = [
        .init(title: "Step 1 · Board the ferry",
              intro: "Plug your Android in over USB, then click it in the sidebar to open its storage.",
              accent: Color.accentColor,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.020, y: 0.090, width: 0.190, height: 0.045)),  // 1 device row
                  .init(rect: CGRect(x: 0.020, y: 0.250, width: 0.110, height: 0.045)),  // 2 rescan
              ]),
              instructions: ["Your device docks here once connected",
                              "Not showing up? Hit Rescan"]),
        .init(title: "Step 2 · Explore the cargo hold",
              intro: "Browse your phone's storage the way you'd expect — fast and familiar.",
              accent: .teal,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.230, y: 0.140, width: 0.760, height: 0.330)),  // 1 folder grid
                  .init(rect: CGRect(x: 0.230, y: 0.062, width: 0.760, height: 0.042)),  // 2 search
                  .init(rect: CGRect(x: 0.855, y: 0.012, width: 0.135, height: 0.042)),  // 3 toolbar
              ]),
              instructions: ["Browse folders in grid or list view",
                              "Search to find anything instantly",
                              "Switch view, create folders, refresh here"]),
        .init(title: "Step 3 · Ship the goods",
              intro: "Move files both directions — Mac ⇄ phone — and watch them land.",
              accent: .green,
              spotlight: SpotlightSpec(image: "onboard_dl_grid", spots: [
                  .init(rect: CGRect(x: 0.265, y: 0.140, width: 0.160, height: 0.115)),  // 1 drag files
                  .init(rect: CGRect(x: 0.240, y: 0.735, width: 0.750, height: 0.135)),  // 2 transfers panel
              ]),
              sideBySide: "onboard_finder",
              instructions: ["Drag files between the two windows",
                              "Watch live progress in the Transfers panel"]),
        .init(title: "Step 4 · Tidy the deck",
              intro: "Keep your cargo in order; set your download folder in Settings.",
              accent: .purple,
              spotlight: SpotlightSpec(image: "onboard_dl_list", spots: [
                  .init(rect: CGRect(x: 0.855, y: 0.012, width: 0.135, height: 0.042)),  // 1 toolbar
                  .init(rect: CGRect(x: 0.230, y: 0.110, width: 0.760, height: 0.105)),  // 2 file rows
              ]),
              instructions: ["Create folders & refresh here",
                              "Rename or delete files (with a safety net)"]),
    ]
}

@inline(__always) private func smooth(_ q: CGFloat) -> CGFloat { q * q * (3 - 2 * q) }

// MARK: - Onboarding Carousel

struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var page = UserDefaults.standard.integer(forKey: "MacFerryOnboardBootPage")
    @State private var dir: CGFloat = 1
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
            if page == 0 { FerryWelcomePage() }
            else if page == pageCount - 1 { FinalePage() }
            else { FeaturePage(step: OnboardingContent.steps[page - 1]) }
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

// MARK: - Spotlight canvas (overlays anchored exactly on the rendered image)

struct SpotlightNumbered: View {
    let spec: SpotlightSpec
    let accent: Color
    @State private var start = Date()

    var body: some View {
        SpotlightCanvas(spec: spec, accent: accent, start: start)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }
}

/// Image scaled-to-fit with dim holes, cycling section ring, and static number
/// badges — all positioned in the image's OWN coordinate space via an overlay,
/// so normalized rects land exactly on the features regardless of letterboxing.
struct SpotlightCanvas: View {
    let spec: SpotlightSpec
    let accent: Color
    let start: Date

    var body: some View {
        Image(spec.image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
            .overlay(SpotlightOverlay(spec: spec, accent: accent, start: start))
    }
}

struct SpotlightOverlay: View {
    let spec: SpotlightSpec
    let accent: Color
    let start: Date

    var body: some View {
        GeometryReader { ig in
            let W = ig.size.width
            let H = ig.size.height
            ZStack {
                Rectangle()
                    .fill(.black.opacity(0.15))
                    .mask(
                        ZStack {
                            Rectangle().fill(.white)
                            ForEach(spec.spots) { s in
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(.black)
                                    .frame(width: s.rect.width * W, height: s.rect.height * H)
                                    .position(x: s.rect.midX * W, y: s.rect.midY * H)
                            }
                        }
                    )

                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSince(start)
                    let n = max(1, spec.spots.count)
                    let active = Int(t / 2.6) % n
                    let glow = 0.5 + 0.5 * sin(2 * .pi * t / 1.1)
                    ForEach(Array(spec.spots.enumerated()), id: \.offset) { i, s in
                        let cx = s.rect.midX * W
                        let cy = s.rect.midY * H
                        let hw = s.rect.width * W
                        let hh = s.rect.height * H

                        RoundedRectangle(cornerRadius: 10)
                            .stroke(accent.opacity(i == active ? 0.95 : 0.35), lineWidth: i == active ? 3 : 1.5)
                            .frame(width: hw, height: hh)
                            .position(x: cx, y: cy)
                            .shadow(color: accent.opacity(i == active ? 0.75 : 0), radius: i == active ? 6 + 8 * glow : 0)

                        NumberBadge(number: i + 1, accent: accent)
                            .position(x: cx, y: cy)
                    }
                }
            }
        }
    }
}

/// Small static number badge (the section ring does the highlighting now).
struct NumberBadge: View {
    let number: Int
    let accent: Color

    var body: some View {
        ZStack {
            Circle().fill(accent).frame(width: 22, height: 22)
            Circle().stroke(.white.opacity(0.85), lineWidth: 1.5).frame(width: 22, height: 22)
            Text("\(number)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
    }
}

// MARK: - Welcome Page

private struct FerryWelcomePage: View {
    @State private var start = Date()

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("Welcome aboard")
                .font(.title)
                .foregroundStyle(.white.opacity(0.9))
            MacFerryWordmark(size: 56)

            VoyageRow(start: start)
                .frame(height: 160)
                .padding(.top, 4)

            WaveStrip().frame(height: 36)
            Spacer()
        }
        .padding(.horizontal, 40)
    }
}

private struct VoyageRow: View {
    let start: Date

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let xL = -W * 0.30
            let xR = W * 0.30
            // cycle 7.2s: dwell-L 1.0 · sail-R 2.6 · dwell-R 1.0 · sail-L 2.6
            TimelineView(.animation) { tl in
                let p = CGFloat(tl.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 7.2)
                let seg = p < 1.0 ? 0 : (p < 3.6 ? 1 : (p < 4.6 ? 2 : 3))
                let x = seg == 0 ? xL
                      : seg == 1 ? xL + (xR - xL) * smooth((p - 1.0) / 2.6)
                      : seg == 2 ? xR
                      : xR + (xL - xR) * smooth((p - 4.6) / 2.6)
                let flip: CGFloat = seg >= 2 ? -1 : 1

                ZStack {
                    Capsule().fill(.white.opacity(0.16)).frame(width: W * 0.66, height: 3)
                    HStack {
                        PortIcon(image: "onboard_mac", label: "Mac")
                        Spacer()
                        PortIcon(image: "onboard_android", label: "Android")
                    }
                    .frame(width: W * 0.72)
                    BoatGlyph(width: 130, x: x, y: -6, flip: flip)
                }
                .frame(width: W, height: geo.size.height)
            }
        }
    }
}

/// Ferry glyph with a smoothed directional flip + trailing mouse cursor.
private struct BoatGlyph: View {
    let width: CGFloat
    let x: CGFloat
    let y: CGFloat
    let flip: CGFloat

    var body: some View {
        ZStack {
            Image("onboard_boat")
                .resizable()
                .scaledToFit()
                .frame(width: width)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .scaleEffect(x: flip)
                .animation(.easeInOut(duration: 0.45), value: flip)
            Image(systemName: "cursorarrow")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                .offset(x: flip > 0 ? width * 0.42 : -width * 0.42, y: -width * 0.30)
        }
        .offset(x: x, y: y)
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
                .frame(width: 88, height: 88)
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

/// Step 3: MacFerry (grid⇄list crossfade) beside Finder, ferry + cursor gliding between.
private struct TransferVoyage: View {
    let spec: SpotlightSpec
    let sideImage: String
    let accent: Color
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSince(start)
                let p = CGFloat(t).truncatingRemainder(dividingBy: 7.0)
                let xL = -W * 0.24
                let xR = W * 0.24
                let seg = p < 0.9 ? 0 : (p < 3.5 ? 1 : (p < 4.4 ? 2 : 3))
                let bx = seg == 0 ? xL
                       : seg == 1 ? xL + (xR - xL) * smooth((p - 0.9) / 2.6)
                       : seg == 2 ? xR
                       : xR + (xL - xR) * smooth((p - 4.4) / 2.6)
                let flip: CGFloat = seg >= 2 ? -1 : 1
                let vc = CGFloat(t).truncatingRemainder(dividingBy: 6.0)
                let listOp: Double = vc < 2.6 ? 0 : (vc < 3.2 ? Double((vc - 2.6) / 0.6) : (vc < 5.6 ? 1 : 1 - Double((vc - 5.6) / 0.4)))

                ZStack {
                    HStack(spacing: 16) {
                        // MacFerry pane: grid base + list crossfade + anchored overlay
                        Image("onboard_dl_grid")
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
                            .overlay(Image("onboard_dl_list")
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .opacity(listOp))
                            .overlay(SpotlightOverlay(spec: spec, accent: accent, start: start))

                        Image(sideImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
                    }
                    .frame(width: W, height: H)

                    BoatGlyph(width: 96, x: bx, y: -H * 0.14, flip: flip)
                }
            }
        }
    }
}

private struct NumberedInstructions: View {
    let instructions: [String]
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(instructions.enumerated()), id: \.offset) { i, text in
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(accent).frame(width: 18, height: 18)
                        Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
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
        VStack(spacing: 16) {
            Spacer()
            Text("⚓").font(.system(size: 64))
                .scaleEffect(pulse ? 1.08 : 0.96)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            Text("You're all set — cast off!")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
            HStack(spacing: 16) {
                Image("onboard_mac").resizable().scaledToFit().frame(width: 46, height: 46)
                Image(systemName: "arrow.left.arrow.right").font(.title2).foregroundStyle(.white.opacity(0.8))
                Image("onboard_android").resizable().scaledToFit().frame(width: 46, height: 46)
            }
            Text("That's the whole voyage. Bon voyage!")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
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