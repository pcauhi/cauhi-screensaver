import Foundation
import ScreenSaver

/// The three places the effect appears on cauhi.com.
enum Look: Int, CaseIterable {
    /// Night page with the violet glow, digits as bright as in the hero.
    case night = 0
    /// Same, with the digits stepped back as they are behind the homepage text.
    case nightSoft = 1
    /// The light page the site opens on.
    case light = 2

    var title: String {
        switch self {
        case .night: return "Night"
        case .nightSoft: return "Night, softer"
        case .light: return "Light"
        }
    }

    /// sRGB background colour.
    var background: SIMD4<Float> {
        switch self {
        case .night, .nightSoft: return SIMD4(0x09, 0x09, 0x0B, 255) / 255 // --color-night #09090b
        case .light: return SIMD4(0xF6, 0xF5, 0xFB, 255) / 255 // bg-[#f6f5fb]
        }
    }

    var glow: Bool { self != .light }

    /// The site's fieldAlpha(depth) * fieldDim for this state of the page.
    var fieldAlpha: Float {
        switch self {
        case .night: return 0.42 + 1 * 0.15 // depth 1, hero
        case .nightSoft: return (0.42 + 0.15) * 0.55 // after the hero (fieldDim 0.55)
        case .light: return 0.42 // depth 0, first view
        }
    }
}

enum Speed: Int, CaseIterable {
    case slower = 0, site = 1, faster = 2
    var title: String {
        switch self {
        case .slower: return "Slower (0.6x)"
        case .site: return "As on the site (1x)"
        case .faster: return "Faster (1.5x)"
        }
    }
    var factor: Double {
        switch self {
        case .slower: return 0.6
        case .site: return 1
        case .faster: return 1.5
        }
    }
}

/// What the Options sheet offers. Automatic follows macOS appearance.
enum LookChoice: Int, CaseIterable {
    case automatic = 0, night = 1, nightSoft = 2, light = 3

    var title: String {
        switch self {
        case .automatic: return "Automatic (follows Light / Dark)"
        case .night: return Look.night.title
        case .nightSoft: return Look.nightSoft.title
        case .light: return Look.light.title
        }
    }

    /// The look to draw now, given whether macOS is in Dark mode.
    func resolve(dark: Bool) -> Look {
        switch self {
        case .automatic: return dark ? .night : .light
        case .night: return .night
        case .nightSoft: return .nightSoft
        case .light: return .light
        }
    }
}

enum SystemAppearance {
    /// Whether macOS is in Dark mode right now, Auto appearance included.
    /// Read from the global AppleInterfaceStyle preference, which macOS keeps
    /// current (also when Auto switches it) and which is readable from the
    /// sandboxed screen saver host, rather than from the host app's own
    /// appearance, which a host may override.
    static func isDark() -> Bool {
        if let forced = ProcessInfo.processInfo.environment["CAUHI_APPEARANCE"] {
            return forced.lowercased() == "dark"
        }
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String
        return style?.caseInsensitiveCompare("Dark") == .orderedSame
    }

    /// Posted by macOS when Light / Dark changes.
    static let changedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")
}

struct Settings {
    static let moduleName = "com.cauhi.screensaver"
    static let changedNotification = Notification.Name(moduleName + ".settingsChanged")

    var look: LookChoice = .automatic
    var speed: Speed = .site

    private static var defaults: UserDefaults? {
        ScreenSaverDefaults(forModuleWithName: moduleName)
    }

    static func load() -> Settings {
        var s = Settings()
        let env = ProcessInfo.processInfo.environment
        // The preview host app can force a look and speed for recordings
        // (CAUHI_LOOK: 0 Night, 1 Night softer, 2 Light, 3 Automatic).
        if let v = env["CAUHI_LOOK"].flatMap(Int.init) {
            s.look = [.night, .nightSoft, .light, .automatic][max(0, min(3, v))]
        } else if let d = defaults, d.object(forKey: "lookChoice") != nil,
                  let l = LookChoice(rawValue: d.integer(forKey: "lookChoice")) {
            // A new key: choices saved by 1.0 and 1.1 ("look") are ignored, so
            // every install starts on Automatic.
            s.look = l
        }
        if let v = env["CAUHI_SPEED"].flatMap(Int.init), let sp = Speed(rawValue: v) {
            s.speed = sp
        } else if let d = defaults, d.object(forKey: "speed") != nil, let sp = Speed(rawValue: d.integer(forKey: "speed")) {
            s.speed = sp
        }
        return s
    }

    func save() {
        guard let d = Settings.defaults else { return }
        d.set(look.rawValue, forKey: "lookChoice")
        d.set(speed.rawValue, forKey: "speed")
        d.synchronize()
    }
}
