import Cocoa

enum PositionLogSettings {
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: AppConstants.positionLogEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: AppConstants.positionLogEnabledKey) }
    }
}

enum SnapSettings {
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: AppConstants.snapEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: AppConstants.snapEnabledKey) }
    }
}

enum GhostModeSettings {
    static var globalAlpha: CGFloat {
        get {
            guard UserDefaults.standard.object(forKey: AppConstants.ghostModeAlphaKey) != nil else {
                return AppConstants.ghostModeAlphaDefault
            }
            let value = UserDefaults.standard.double(forKey: AppConstants.ghostModeAlphaKey)
            guard value.isFinite else { return AppConstants.ghostModeAlphaDefault }
            return CGFloat(
                max(AppConstants.ghostModeAlphaMin, min(AppConstants.ghostModeAlphaMax, value))
            )
        }
        set {
            guard newValue.isFinite else { return }
            let clamped = max(
                AppConstants.ghostModeAlphaMin,
                min(AppConstants.ghostModeAlphaMax, newValue)
            )
            UserDefaults.standard.set(Double(clamped), forKey: AppConstants.ghostModeAlphaKey)
        }
    }
}

extension NSAppearance {
    /// 現在の外観がダークモードかどうかを判定
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

enum AppTheme: String, CaseIterable, Sendable {
    case system
    case light
    case dark

    var displayName: String {
        switch self {
        case .system: return L("theme.system")
        case .light: return L("theme.light")
        case .dark: return L("theme.dark")
        }
    }

    var iconName: String {
        switch self {
        case .system: return AppConstants.themeSystemSymbol
        case .light: return AppConstants.themeLightSymbol
        case .dark: return AppConstants.themeDarkSymbol
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
enum AppThemeSettings {
    static var currentTheme: AppTheme {
        get {
            guard let raw = UserDefaults.standard.string(forKey: AppConstants.appThemeKey),
                  let theme = AppTheme(rawValue: raw) else {
                return .system
            }
            return theme
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: AppConstants.appThemeKey)
            } else {
                UserDefaults.standard.set(newValue.rawValue, forKey: AppConstants.appThemeKey)
            }
            NSApp.appearance = newValue.nsAppearance
        }
    }
}
