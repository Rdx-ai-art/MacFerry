import SwiftUI
import AppKit

/// Shared brand palette — the deep-navy window tint that shows through
/// translucent content (grid mode, sidebar) for a cohesive look.
enum FerryPalette {
    static let navy = Color(red: 0.04, green: 0.16, blue: 0.32)
    /// Slightly deeper navy for auxiliary surfaces (About / Settings / Help)
    /// so they read as a distinct, calmer layer under the main window tone.
    static let panelDark = Color(red: 0.025, green: 0.11, blue: 0.23)
}

/// Applies the MacFerry window chrome to auxiliary windows (About, Settings):
/// navy background, transparent title bar so it blends with the content, and
/// dark aqua appearance so traffic lights / titles / form outlines match.
enum FerryWindowChrome {
    static func apply(_ w: NSWindow) {
        w.backgroundColor = NSColor(FerryPalette.panelDark)
        w.styleMask.insert(.fullSizeContentView)
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        // Paint the content layer navy too: with a transparent title bar the
        // layer shows through, immune to SwiftUI resetting window.backgroundColor.
        if let cv = w.contentView {
            cv.wantsLayer = true
            cv.layer?.backgroundColor = NSColor(FerryPalette.panelDark).cgColor
        }
    }
}

// MARK: - Spotlight model

enum BadgePos { case left, right, above, below }

/// A highlighted region on a screenshot, normalized (0–1). `badgePos` places the
/// number badge just OUTSIDE the rect so it never covers the UI text.
struct SpotlightShot: Identifiable {
    let id = UUID()
    var rect: CGRect
    var badgePos: BadgePos = .below
}

struct SpotlightSpec {
    var image: String
    var aspect: CGFloat = 1.325
    var spots: [SpotlightShot]
    var altImage: String? = nil   // crossfaded alternates (grid⇄list)
    /// Per-spot screenshot overrides, parallel to `spots` (nil = base image).
    /// Lets a step show a different capture while a given spot is highlighted.
    var spotImages: [String?] = []
    /// Explicit display cycle: each entry shows one screenshot for a fixed
    /// dwell and highlights the referenced spot. Overrides spotImages/spots
    /// cadence when non-empty.
    var cycle: [CycleSeg] = []
}

/// One fixed-duration segment of a step's screenshot cycle.
struct CycleSeg {
    var image: String?   // nil = the spec's base image
    var spot: Int        // which spotlight shot is highlighted during it
}

// MARK: - Step model

struct OnboardingStep {
    let title: String
    let intro: String
    let accent: Color
    var spotlight: SpotlightSpec? = nil
    var panes: [SpotlightSpec]? = nil     // multi-screenshot step
    var sideBySide: String? = nil
    var instructions: [String] = []
}

enum OnboardingContent {
    static let steps: [OnboardingStep] = [
        .init(title: "Step 1 · Board the ferry",
              intro: "Plug your Android in over USB, then click it in the sidebar to open its storage.",
              accent: Color.accentColor,
              spotlight: SpotlightSpec(image: "onboard_root_grid", spots: [
                  .init(rect: CGRect(x: 0.010, y: 0.105, width: 0.170, height: 0.070), badgePos: .right),
                  .init(rect: CGRect(x: 0.012, y: 0.265, width: 0.093, height: 0.035), badgePos: .below),
              ]),
              instructions: ["Your device docks here once connected",
                              "Not showing up? Hit Rescan"]),
        .init(title: "Step 2 · Explore the cargo hold",
              intro: "Browse your phone's storage the way you'd expect — fast and familiar.",
              accent: .teal,
              spotlight: SpotlightSpec(image: "onboard_step2_grid", spots: [
                  .init(rect: CGRect(x: 0.858, y: 0.010, width: 0.036, height: 0.038), badgePos: .left),   // 1 view toggle
                  .init(rect: CGRect(x: 0.205, y: 0.072, width: 0.780, height: 0.030), badgePos: .right), // 2 search
              ], cycle: [
                  CycleSeg(image: nil, spot: 0),                        // grid, toggle highlighted
                  CycleSeg(image: "onboard_root_list", spot: 0),         // list, toggle highlighted
                  CycleSeg(image: "onboard_step2_search", spot: 1),      // search capture, search highlighted
              ]),
              instructions: ["Switch between grid and list view",
                              "Search to find anything instantly in the current directory"]),
        .init(title: "Step 3 · Ship the goods",
              intro: "Move files both directions — Mac ⇄ phone — and watch them land.",
              accent: .green,
              spotlight: SpotlightSpec(image: "onboard_dl_grid", spots: [
                  .init(rect: CGRect(x: 0.207, y: 0.128, width: 0.215, height: 0.274), badgePos: .right),  // 1 tiles + context menu
                  .init(rect: CGRect(x: 0.195, y: 0.740, width: 0.805, height: 0.142), badgePos: .above),  // 2 transfers panel
              ]),
              sideBySide: "onboard_finder",
              instructions: ["Right-click a file and pick Download — or double-click it — to save it to your set folder",
                              "Drag files between the two windows and watch live progress in the Transfers panel"]),
        .init(title: "Step 4 · Tidy the deck",
              intro: "Keep your cargo in order; set your download folder in Settings.",
              accent: .purple,
              panes: [
                  SpotlightSpec(image: "onboard_rename", spots: [
                      .init(rect: CGRect(x: 0.375, y: 0.242, width: 0.155, height: 0.160), badgePos: .right), // 1 context menu
                  ]),
                  SpotlightSpec(image: "onboard_settings", spots: [
                      .init(rect: CGRect(x: 0.345, y: 0.689, width: 0.435, height: 0.100), badgePos: .left),  // 2 download loc
                  ]),
              ],
              instructions: ["Right-click a file to rename or delete (with confirmation)",
                              "Set your download folder in Settings"]),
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
            pager
            footerRow
        }
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .background(oceanBackground)
    }

    private var pager: some View {
        Group {
            if page == 0 { FerryWelcomePage() }
            else if page == pageCount - 1 { FinalePage() }
            else if page >= 1 && page <= OnboardingContent.steps.count {
                FeaturePage(step: OnboardingContent.steps[page - 1])
            } else { FerryWelcomePage() }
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
            Button("Skip") { finish() }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.75))
                .font(.callout)
                .onHover { inside in
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
            Spacer()
            HStack(spacing: 10) {
                if page > 0 {
                    Button("Back") { dir = -1; withAnimation(.easeInOut) { page = max(0, page - 1) } }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.85))
                        .onHover { inside in
                            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                }
                Button(page == pageCount - 1 ? "Cast Off ⚓" : "Next") {
                    if page == pageCount - 1 { finish() }
                    else { dir = 1; withAnimation(.easeInOut) { page = min(pageCount - 1, page + 1) } }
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

// MARK: - Spotlight canvas

struct SpotlightNumbered: View {
    let spec: SpotlightSpec
    let accent: Color
    @State private var start = Date()

    var body: some View {
        SpotlightCanvas(spec: spec, accent: accent, start: start, numberStart: 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }
}

/// Image (+ optional crossfade alternate) with light dim holes, cycling section
/// ring, and number badges placed outside the rect. All anchored in the image's
/// own coordinate space via an overlay so normalized rects land exactly.
struct SpotlightCanvas: View {
    let spec: SpotlightSpec
    let accent: Color
    let start: Date
    var numberStart: Int = 1
    /// Fill the allotted frame (crop edges) instead of letterboxing — used by
    /// multi-pane steps so the screenshots hug the title/instructions tightly.
    var fill: Bool = false

    var body: some View {
        Group {
            if fill {
                Image(spec.image).resizable().scaledToFill()
            } else {
                Image(spec.image).resizable().scaledToFit()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        // Heavier drop shadow + dark outline so the capture reads clearly
        // against the light-blue tutorial background.
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.black.opacity(0.5), lineWidth: 1)
        )
        .overlay(cycleLayer)
        .overlay(SpotlightOverlay(spec: spec, accent: accent, start: start, numberStart: numberStart))
    }

    /// Per-spot screenshot cycle: while spot k is highlighted, show its
    /// override image (crossfading in over the previous capture), otherwise
    /// the base image. Replaces the old two-image altImage crossfade.
    @ViewBuilder private var cycleLayer: some View {
        let segs: [CycleSeg] = spec.cycle.isEmpty
            ? spec.spots.enumerated().map { CycleSeg(image: nil, spot: $0.offset) }
            : spec.cycle
        let n = max(1, segs.count)
        TimelineView(.animation) { tl in
            let period = 4.0 * Double(n)
            let pf = CGFloat(tl.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: period) / period
            let segF = pf * CGFloat(n)
            let k = Int(segF) % n
            let frac = segF - CGFloat(Int(segF))
            let cur = segs[k].image ?? spec.image
            let prev = segs[(k - 1 + n) % n].image ?? spec.image
            ZStack {
                imageLayer(spec.image)
                if prev != spec.image {
                    imageLayer(prev).opacity(frac < 0.15 ? 1 - Double(smooth(Double(frac / 0.15))) : 0)
                }
                if cur != spec.image {
                    imageLayer(cur).opacity(frac < 0.15 ? Double(smooth(Double(frac / 0.15))) : 1)
                }
            }
        }
    }

    @ViewBuilder private func imageLayer(_ name: String) -> some View {
        Group {
            if fill {
                Image(name).resizable().scaledToFill()
            } else {
                Image(name).resizable().scaledToFit()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct SpotlightOverlay: View {
    let spec: SpotlightSpec
    let accent: Color
    let start: Date
    var numberStart: Int = 1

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
                    let segs = spec.cycle.isEmpty
                        ? spec.spots.enumerated().map { CycleSeg(image: nil, spot: $0.offset) }
                        : spec.cycle
                    let n = max(1, segs.count)
                    let activeIdx = Int(t / 4.0) % n
                    let active = segs[activeIdx].spot
                    let glow = 0.5 + 0.5 * sin(2 * .pi * t / 1.1)
                    let shimmer = 0.5 + 0.5 * sin(2 * .pi * t / 2.4)   // slow breathing glow
                    ForEach(Array(spec.spots.enumerated()), id: \.offset) { i, s in
                        let cx = s.rect.midX * W
                        let cy = s.rect.midY * H
                        let hw = s.rect.width * W
                        let hh = s.rect.height * H

                        if i == active {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(accent.opacity(0.10 + 0.10 * shimmer))
                                .frame(width: hw + 12, height: hh + 12)
                                .position(x: cx, y: cy)
                                .blur(radius: 9)
                        }

                        RoundedRectangle(cornerRadius: 10)
                            .stroke(accent.opacity(i == active ? 0.95 : 0.6), lineWidth: i == active ? 2.5 : 1.5)
                            .frame(width: hw, height: hh)
                            .position(x: cx, y: cy)
                            .shadow(color: accent.opacity(i == active ? 0.75 : 0), radius: i == active ? 6 + 8 * glow : 0)

                        NumberBadge(number: numberStart + i, accent: accent)
                            .position(x: badgeX(s, W: W), y: badgeY(s, H: H))
                    }
                }
            }
        }
    }

    private func badgeX(_ s: SpotlightShot, W: CGFloat) -> CGFloat {
        let off: CGFloat = 26
        switch s.badgePos {
        case .left:  return max(14, s.rect.minX * W - off)
        case .right: return min(W - 14, s.rect.maxX * W + off)
        case .above, .below: return min(max(s.rect.midX * W, 14), W - 14)
        }
    }
    private func badgeY(_ s: SpotlightShot, H: CGFloat) -> CGFloat {
        let off: CGFloat = 24
        switch s.badgePos {
        case .above: return max(14, s.rect.minY * H - off)
        case .below: return min(H - 14, s.rect.maxY * H + off)
        case .left, .right: return s.rect.midY * H
        }
    }
}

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
            Text("Welcome aboard").font(.title).foregroundStyle(.white.opacity(0.9))
            MacFerryWordmark(size: 56)
            VoyageRow(start: start).frame(height: 160).padding(.top, 4)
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
                    BoatGlyph(width: 130, x: x, y: -6, flip: flip, showCursor: false)
                }
                .frame(width: W, height: geo.size.height)
            }
        }
    }
}

private struct BoatGlyph: View {
    let width: CGFloat
    let x: CGFloat
    let y: CGFloat
    let flip: CGFloat
    var showCursor: Bool = true

    var body: some View {
        ZStack {
            Image("onboard_boat")
                .resizable().scaledToFit().frame(width: width)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .scaleEffect(x: flip)
                .animation(.easeInOut(duration: 0.45), value: flip)
            if showCursor {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    .offset(x: flip > 0 ? width * 0.42 : -width * 0.42, y: -width * 0.30)
            }
        }
        .offset(x: x, y: y)
    }
}

private struct PortIcon: View {
    let image: String
    let label: String
    var body: some View {
        VStack(spacing: 6) {
            Image(image).resizable().scaledToFit().frame(width: 88, height: 88)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            Text(label).font(.headline).foregroundStyle(.white.opacity(0.9))
        }
    }
}

struct WaveStrip: View {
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
        VStack(spacing: (step.panes != nil || step.sideBySide != nil) ? 20 : 12) {
            Text(step.title).font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
            Text(step.intro).font(.callout).foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center).frame(maxWidth: 560)

            if let panes = step.panes {
                HStack(spacing: 8) {
                    ForEach(Array(panes.enumerated()), id: \.offset) { i, spec in
                        SpotlightCanvas(spec: spec, accent: step.accent, start: Date(),
                                         numberStart: numberOffset(panes, i))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
            } else if let spec = step.spotlight {
                if let side = step.sideBySide {
                    TransferVoyage(spec: spec, sideImage: side, accent: step.accent)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(3.2, contentMode: .fit)
                } else {
                    SpotlightNumbered(spec: spec, accent: step.accent)
                        .frame(maxWidth: .infinity)
                }
            }

            NumberedInstructions(instructions: step.instructions, accent: step.accent)
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func numberOffset(_ panes: [SpotlightSpec], _ i: Int) -> Int {
        panes.prefix(i).reduce(1) { $0 + $1.spots.count }
    }
}

/// Step 3: MacFerry grid beside Finder, ferry + cursor gliding between.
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

                ZStack {
                    HStack(spacing: 10) {
                        SpotlightCanvas(spec: spec, accent: accent, start: start)
                        Image(sideImage).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(Color.black.opacity(0.5), lineWidth: 1)
                            )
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
        VStack(alignment: .leading, spacing: 6) {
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

// MARK: - Finale Page (with sea animation like the welcome page)

private struct FinalePage: View {
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("⚓").font(.system(size: 60))
                .scaleEffect(pulse ? 1.08 : 0.96)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            Text("You're all set — cast off!").font(.system(size: 32, weight: .bold)).foregroundStyle(.white)
            HStack(spacing: 16) {
                Image("onboard_mac").resizable().scaledToFit().frame(width: 46, height: 46)
                Image(systemName: "arrow.left.arrow.right").font(.title2).foregroundStyle(.white.opacity(0.8))
                Image("onboard_android").resizable().scaledToFit().frame(width: 46, height: 46)
            }
            Text("That's the whole voyage. Bon voyage!").font(.title3).foregroundStyle(.white.opacity(0.85))
            WaveStrip().frame(height: 34).padding(.top, 6)
            Spacer()
            Text("You can replay this tour anytime from Settings → Show Tutorial.")
                .font(.footnote).foregroundStyle(.white.opacity(0.65)).padding(.bottom, 8)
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

// MARK: - Hide window chrome during onboarding

/// Makes the title bar transparent + full-size content so the ocean gradient
/// runs to the top while the tour is showing.
struct WindowChromeHider: NSViewRepresentable {
    let active: Bool

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        func attempt(_ tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard let w = nsView.window else {
                    if tries > 0 { attempt(tries - 1) }
                    return
                }
                // Permanent transparent full-size title bar: content (and the
                // onboarding ocean) draws under it; the unified toolbar is left
                // untouched so its layout never gets rearranged.
                w.styleMask.insert(.fullSizeContentView)
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.backgroundColor = NSColor(srgbRed: 0.04, green: 0.16, blue: 0.32, alpha: 1)
                if active {
                    // Drop keyboard focus so the empty-state "Scan for Devices"
                    // button's focus ring doesn't bleed through the tutorial.
                    w.makeFirstResponder(nil)
                }
            }
        }
        attempt(12)
    }
}

struct ToolbarHider: ViewModifier {
    let hide: Bool
    func body(content: Content) -> some View {
        if hide { content.toolbar(.hidden, for: .windowToolbar) } else { content }
    }
}