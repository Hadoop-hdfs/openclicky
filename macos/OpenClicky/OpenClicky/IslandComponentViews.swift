//
//  IslandComponentViews.swift
//  OpenClicky
//
//  How the island is drawn: the surface (black around the camera melting into glass below) and,
//  later in this file, the components that fill its slot and the capsule that flips them.
//

import AppKit
import SwiftUI

// MARK: - Glass

/// The glass under the open island: the system's Liquid Glass on macOS 26 (clear for the liquid
/// glass style, frosted for blend), a frosted material before it. Kept "active" by hand, because
/// the island is a non-key panel of a background app and the system would otherwise grey it out.
struct IslandGlassBackground: NSViewRepresentable {
    var isClear = false

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 0
            glass.style = isClear ? .clear : .regular
            return glass
        }
        let frosted = NSVisualEffectView()
        frosted.material = .hudWindow
        frosted.blendingMode = .behindWindow
        frosted.state = .active
        return frosted
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Only a real change: assigning the style again asks the system to rebuild its glass pass,
        // which re-filters the backdrop the material samples (the island redraws often).
        guard #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView else { return }
        let style: NSGlassEffectView.Style = isClear ? .clear : .regular
        if glass.style != style { glass.style = style }
    }
}

// MARK: - Outline

/// The island's outline in one concrete shape: the notch's own flare and round bottom, or a drawer
/// whose corners on the screen side are square. A `Shape` of its own, so nothing is type-erased and
/// the corners keep animating with the island's reshape.
struct IslandOutlineShape: Shape {
    /// A drawer hangs from a screen edge (the notch's top flare is not drawn).
    var isSideDrawer: Bool
    /// That edge is the left one, so the square corners are the leading ones.
    var isLeftDrawer: Bool
    var bottomCornerRadius: CGFloat
    var topCornerFlare: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomCornerRadius, topCornerFlare) }
        set { bottomCornerRadius = newValue.first; topCornerFlare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        guard isSideDrawer else {
            return NotchIslandShape(bottomCornerRadius: bottomCornerRadius, topCornerFlare: topCornerFlare).path(in: rect)
        }
        return UnevenRoundedRectangle(
            topLeadingRadius: isLeftDrawer ? 0 : bottomCornerRadius,
            bottomLeadingRadius: isLeftDrawer ? 0 : bottomCornerRadius,
            bottomTrailingRadius: isLeftDrawer ? bottomCornerRadius : 0,
            topTrailingRadius: isLeftDrawer ? bottomCornerRadius : 0,
            style: .continuous
        ).path(in: rect)
    }
}

// MARK: - Surface

/// The island's body for a state, in three layers cut to its outline: the glass (open panel only,
/// any style but black), the style's tint over it (blend's black fading down, or liquid glass's
/// light wash and the shade under the menu bar), and the notch's solid black, which fades out as
/// the panel opens in a glass style. Collapsed, peek, compact and the cards stay solid black:
/// the notch itself, and cards of dim text that must read on any wallpaper.
struct IslandSurface: View {
    let expansion: NotchHUDExpansion
    let width: CGFloat
    let height: CGFloat
    let look: IslandLook
    let isSideDrawer: Bool
    /// Which edge a drawer hangs from (ignored under the notch).
    var drawerSide: HUDPlacement = .notch
    /// The light inside the bottom corners while something is going on (see IslandGlow); nil for none.
    var glow: IslandGlowTone? = nil
    var reduceMotion: Bool = false

    private var isOpen: Bool {
        switch expansion {
        case .full, .connect, .permission, .tour, .plate, .notice, .reply, .settings, .composer: return true
        case .collapsed, .peek, .compact: return false
        }
    }

    /// True when a material view is in the hierarchy at all: only the open panel shows glass.
    var hasGlassLayer: Bool { expansion == .full && look.hasGlass }

    private var bottomRadius: CGFloat { IslandCorners.bottomRadius(for: expansion, width: width) }
    private var topFlare: CGFloat { IslandCorners.topFlare(for: expansion, isSideDrawer: isSideDrawer) }

    var body: some View {
        ZStack(alignment: .top) {
            if hasGlassLayer {
                glass.transition(.opacity)
                tint.transition(.opacity)
            }
            DS.HUD.island.opacity(hasGlassLayer ? 0 : 1)
            if let glow {
                IslandGlowView(tone: glow, reduceMotion: reduceMotion)
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(Motion.swap))
                    .accessibilityHidden(true)
            }
        }
        .clipShape(outline)
        // One shadow pass, not two: the island's silhouette animates every frame, and each pass is
        // another offscreen render of the whole surface, the glass material included. The blur must
        // fade out well inside the window's 16 pt margin: at 14 pt it ran to the window's edge and
        // was cut off hard there, which read as a translucent box around the open island on a light
        // page (measured 11–19 % black at the margin, 2026-11-04).
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: 2)
    }

    /// The open panel casts a wider, lighter shadow; the notch's own black surfaces a tighter one.
    private var shadowOpacity: Double {
        guard expansion != .collapsed else { return 0 }
        return isOpen ? look.shadowOpacity(isOpen: true) : 0.35
    }

    private var shadowRadius: CGFloat { isOpen ? 5 : 2 }

    /// The glass, cut to the island's outline. On macOS 26 SwiftUI's own Liquid Glass takes the
    /// outline as its shape: the system composites glass outside any SwiftUI clip, so an
    /// `NSGlassEffectView` under `clipShape` showed as a faint rectangle around the island
    /// (2026-11-04). Before 26 the frosted material view is clipped like any other view; nothing
    /// here blurs, scales or re-styles it while the island reshapes, so its backdrop is sampled
    /// once per size and not re-filtered with every frame of the animation.
    @ViewBuilder private var glass: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(look == .glass ? .clear : .regular, in: outline)
        } else {
            IslandGlassBackground(isClear: look == .glass)
        }
    }

    @ViewBuilder private var tint: some View {
        switch look {
        case .blend:
            LinearGradient(stops: IslandLook.blendStops, startPoint: .top, endPoint: .bottom)
        case .glass:
            ZStack(alignment: .top) {
                Color.black.opacity(IslandLook.glassTint)
                LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: IslandLook.glassTopShadeHeight)
            }
        case .black:
            EmptyView()
        }
    }

    /// The notch outline, or a drawer whose screen-side corners are square.
    private var outline: IslandOutlineShape {
        IslandOutlineShape(
            isSideDrawer: isSideDrawer,
            isLeftDrawer: drawerSide == .left,
            bottomCornerRadius: bottomRadius,
            topCornerFlare: topFlare)
    }
}

// MARK: - Components

/// The take's words so far: the engine's name on the left, the words on the right, dim while
/// the take is still live and white once it has landed.
struct TranscriptIslandView: View {
    @ObservedObject var model: NotchHUDModel
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var orb: OrbModel
    @ObservedObject var settings: DictationSettings

    /// The context carries the words (the HUD manager copies them from the orb); the orb itself
    /// is the fallback so a word never lags the orb.
    private var words: String {
        let live = model.context.liveTranscript.isEmpty ? orb.liveTranscript : model.context.liveTranscript
        if model.context.isTakeLive { return live.isEmpty ? L.t("listening…") : live }
        // Landed: the take's own words as pasted (the orb clears its live buffer on landing).
        return model.context.landedTranscript.isEmpty ? live : model.context.landedTranscript
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(settings.engine.listenerName)
                .font(.system(size: 11))
                .foregroundColor(DS.HUD.text3)
                .lineLimit(1)
                .fixedSize()
                .padding(.top, 2)
            Text(words)
                .font(.system(size: 13))
                .foregroundColor(model.context.isTakeLive ? DS.HUD.text2 : DS.HUD.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The working agent's latest line over a thin progress bar while it runs, and a "follow up"
/// pill that opens the text composer on its thread once a result card is up.
struct AgentIslandView: View {
    @ObservedObject var model: NotchHUDModel
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var result: AgentResultPanelState

    private var activity: String? { model.context.agentActivityText ?? companionManager.agentActivityText }
    private var isRunning: Bool { activity != nil }
    private var line: String { activity ?? (result.title.isEmpty ? L.t("agent") : result.title) }

    /// The follow-up pill: only while a result card is up and no agent is running. A typed
    /// follow-up interrupts whatever agent is working, and the card's thread is the only one the
    /// island knows, so mid-run there is nothing safe to offer.
    static func showsFollowUp(isRunning: Bool, isResultCardUp: Bool) -> Bool {
        isResultCardUp && !isRunning
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(line)
                    .font(.system(size: 13))
                    .foregroundColor(DS.HUD.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isRunning {
                    IslandIndeterminateBar()
                        .frame(height: 2)
                } else if !result.status.isEmpty {
                    Text(result.localizedStatus())
                        .font(.system(size: 11))
                        .foregroundColor(DS.HUD.text3)
                        .lineLimit(1)
                }
            }
            if Self.showsFollowUp(isRunning: isRunning, isResultCardUp: result.isVisible || model.context.isResultCardUp), !result.threadId.isEmpty {
                Button(action: {
                    let threadId = result.threadId
                    model.close()
                    companionManager.notchHUDManager.openTextComposer(threadId: threadId.isEmpty ? nil : threadId)
                }) {
                    Text(L.t("follow up"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DS.HUD.text)
                        .padding(.horizontal, 12)
                        .frame(height: DS.HUD.pillHeight)
                        .background(Capsule().fill(model.look.hasGlass ? DS.HUD.glassTile : DS.HUD.bandControl))
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .help(L.t("type a follow-up for this agent"))
            }
        }
    }
}

/// A 2 pt bar whose highlight slides back and forth while an agent works.
struct IslandIndeterminateBar: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(DS.HUD.pointer)
                    .frame(width: proxy.size.width * 0.3)
                    .offset(x: phase * proxy.size.width * 0.7)
                    // Only the highlight's travel animates. A repeat-forever `withAnimation` also
                    // animated the bar's own layout as the island sprang open, so the highlight
                    // overshot the row's left edge (2026-11-04).
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: phase)
            }
            // Whatever the layout does mid-spring, nothing draws outside the bar.
            .clipShape(Capsule())
        }
        .onAppear { phase = 1 }
    }
}

// MARK: - Capsule

/// One round button per component the slot can show right now, the active one on a lighter
/// disc. A click shows that component until the moment changes. Lives in the band's left side
/// (`inBand`), on the band's control grey; the free-standing form is the darker capsule.
struct IslandNavigationCapsule: View {
    @ObservedObject var model: NotchHUDModel
    var inBand = false

    /// The tools have their own buttons in the band's toolbar, so the capsule leaves them out.
    private var components: [any IslandComponent] {
        model.capsuleIDs.compactMap { id in model.registry.first { $0.id == id } }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(components, id: \.id) { component in
                let isActive = component.id == model.selection.active
                Button(action: { model.selectComponentFromClick(component.id) }) {
                    Image(systemName: component.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(isActive ? DS.HUD.text : DS.HUD.text2)
                        .frame(width: inBand ? 20 : 24, height: inBand ? 20 : 24)
                        .background(Circle().fill(isActive ? DS.HUD.capsuleActive : Color.clear))
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .help(component.title)
                .accessibilityLabel(component.title)
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(.horizontal, inBand ? 3 : 4)
        .frame(height: inBand ? DS.HUD.pillHeight : 28)
        .background(Capsule().fill(inBand ? DS.HUD.bandControl : DS.HUD.capsule))
    }
}
