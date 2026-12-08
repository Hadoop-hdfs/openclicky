//
//  HUDPlacement.swift
//  OpenClicky
//
//  Where the island lives: hanging from the notch (the default), tucked against the left or right
//  edge of the screen as a drawer, or nowhere at all while idle (shortcuts only: the busy strip,
//  the composer and the permission cards still open under the notch, and the menu bar icon is
//  how the panel opens).
//

import AppKit

enum HUDPlacement: String, CaseIterable, Identifiable {
    case notch, left, right, hidden

    var id: String { rawValue }

    static let defaultsKey = "openclicky.hudPlacement"

    static var stored: HUDPlacement {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(HUDPlacement.init(rawValue:)) ?? .notch
    }

    var title: String {
        switch self {
        case .notch: return "notch"
        case .left: return "left edge"
        case .right: return "right edge"
        case .hidden: return "hidden"
        }
    }

    var detail: String {
        switch self {
        case .notch: return "hangs from the notch; hover it to open."
        case .left: return "a drawer on the left edge of every screen; hover the handle to open."
        case .right: return "a drawer on the right edge of every screen; hover the handle to open."
        case .hidden: return "nothing on screen until you use a shortcut. the menu bar icon opens the panel."
        }
    }

    /// True for the two drawer placements, whose island hangs from a screen edge instead of the top.
    var isSideDrawer: Bool { self == .left || self == .right }
}

// MARK: - Side drawer handle

extension HUDPlacement {
    /// A collapsed drawer shows a narrow vertical handle (`NotchHUDModel.handleStripHeight` wide in
    /// its strip) that is easy to miss when it is only as wide as it is drawn. The pointer target
    /// around it is this wide instead; the drawn capsule stays as slim as it looks.
    static let sideDrawerHandleHitWidth: CGFloat = 18

    /// The pointer target for a collapsed drawer's handle: the island's strip grown to
    /// `sideDrawerHandleHitWidth`, still centred on the handle it belongs to.
    static func sideDrawerHandleHitRect(for islandFrame: CGRect) -> CGRect {
        let extra = max(0, sideDrawerHandleHitWidth - islandFrame.width)
        return islandFrame.insetBy(dx: -extra / 2, dy: 0)
    }
}

// MARK: - Primary display

/// A display without a notch has no band to hide in, so the primary island needs a display that
/// does not move when the pointer or the menu bar does. `NSScreen.main` follows keyboard focus and
/// `NSScreen.screens` is reordered when a monitor is plugged in or out, so the primary display is
/// identified by `CGDirectDisplayID` and remembered across launches.
enum PrimaryDisplayResolver {
    /// Where the chosen display is remembered, next to `openclicky.hudPlacement`.
    static let defaultsKey = "openclicky.primaryDisplayID"

    /// The `CGDirectDisplayID` behind a screen: the same number `NSScreenNumber` carries, which is
    /// what survives a reordered `NSScreen.screens`.
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// True when the display leaves the safe-area insets a notebook's camera housing does: the menu
    /// bar is split around the notch, so both auxiliary areas are there.
    static func hasHardwareNotchArea(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
    }

    /// The display the primary island should hang on, out of `screens`:
    ///   1. a display with a hardware notch (a notebook's built-in display),
    ///   2. any built-in display,
    ///   3. the display chosen last time, while it is still connected,
    ///   4. the display that owns the menu bar (`CGMainDisplayID()`),
    ///   5. the first connected display.
    /// A display that was chosen before is the answer as soon as nothing above it applies, which is
    /// what keeps a monitor hot-plug from moving the island to another screen.
    static func displayID(
        in screens: [NSScreen],
        cached: CGDirectDisplayID?,
        mainDisplayID: CGDirectDisplayID
    ) -> CGDirectDisplayID? {
        guard !screens.isEmpty else { return nil }
        if let notched = screens.first(where: { hasHardwareNotchArea($0) }) {
            return displayID(of: notched)
        }
        if let builtIn = screens.first(where: { CGDisplayIsBuiltin(displayID(of: $0)) != 0 }) {
            return displayID(of: builtIn)
        }
        if let cached, screens.contains(where: { displayID(of: $0) == cached }) {
            return cached
        }
        if screens.contains(where: { displayID(of: $0) == mainDisplayID }) {
            return mainDisplayID
        }
        return displayID(of: screens[0])
    }

    /// Resolves the primary display from the screens attached now and remembers it, so the next
    /// launch starts on the same display even if `NSScreen.screens` comes back in another order.
    static func displayID(
        in screens: [NSScreen] = NSScreen.screens,
        defaults: UserDefaults = .standard,
        mainDisplayID: CGDirectDisplayID = CGMainDisplayID()
    ) -> CGDirectDisplayID? {
        let cached = (defaults.object(forKey: defaultsKey) as? NSNumber)?.uint32Value
        guard let resolved = displayID(in: screens, cached: cached, mainDisplayID: mainDisplayID) else {
            return nil
        }
        if cached != resolved {
            defaults.set(NSNumber(value: resolved), forKey: defaultsKey)
        }
        return resolved
    }

    /// The primary display itself, for the code that lays the island out on it.
    static func screen(
        in screens: [NSScreen] = NSScreen.screens,
        defaults: UserDefaults = .standard,
        mainDisplayID: CGDirectDisplayID = CGMainDisplayID()
    ) -> NSScreen? {
        guard let resolved = displayID(in: screens, defaults: defaults, mainDisplayID: mainDisplayID) else {
            return nil
        }
        return screens.first(where: { displayID(of: $0) == resolved })
    }
}
