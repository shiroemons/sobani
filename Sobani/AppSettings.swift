import Cocoa

/// メニューと管理パネルで保存先と、設定変更時の再描画・通知の条件をそろえる。
@MainActor
struct AppPreferences {
    static let shared = Self(languageManager: .shared) { NSApp.appearance = $0 }

    let languageManager: LanguageManager
    let applyAppearance: (NSAppearance?) -> Void
    var defaults: UserDefaults { languageManager.defaults }
    var ghostAlpha: CGFloat { GhostModeSettings.loadAlpha(from: defaults) }

    var isSnapEnabled: Bool {
        get { defaults.bool(forKey: AppConstants.snapEnabledKey) }
        nonmutating set {
            if newValue != isSnapEnabled { defaults.set(newValue, forKey: AppConstants.snapEnabledKey) }
        }
    }

    var language: Language {
        get { languageManager.currentLanguage }
        nonmutating set {
            if newValue != language { languageManager.currentLanguage = newValue }
        }
    }

    var theme: AppTheme {
        get { AppThemeSettings.loadTheme(from: defaults) }
        nonmutating set {
            if newValue != theme {
                AppThemeSettings.setTheme(newValue, in: defaults, applyAppearance: applyAppearance)
            }
        }
    }
}

enum GhostModeSettings {
    static var globalAlpha: CGFloat { loadAlpha(from: .standard) }

    static func loadAlpha(from defaults: UserDefaults) -> CGFloat {
        let key = AppConstants.ghostModeAlphaKey
        guard defaults.object(forKey: key) != nil else { return AppConstants.ghostModeAlphaDefault }
        let value = defaults.double(forKey: key)
        guard value.isFinite else { return AppConstants.ghostModeAlphaDefault }
        return GeometryUtils.clampedGhostAlpha(CGFloat(value))
    }

    @discardableResult
    static func saveAlpha(_ value: CGFloat, to defaults: UserDefaults) -> CGFloat? {
        guard value.isFinite else { return nil }
        let clamped = GeometryUtils.clampedGhostAlpha(value)
        guard defaults.double(forKey: AppConstants.ghostModeAlphaKey) != Double(clamped) else { return nil }
        defaults.set(Double(clamped), forKey: AppConstants.ghostModeAlphaKey)
        return clamped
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
    static func loadTheme(from defaults: UserDefaults) -> AppTheme {
        guard let rawValue = defaults.string(forKey: AppConstants.appThemeKey),
              let theme = AppTheme(rawValue: rawValue) else { return .system }
        return theme
    }

    static func setTheme(_ theme: AppTheme, in defaults: UserDefaults, applyAppearance: (NSAppearance?) -> Void) {
        let key = AppConstants.appThemeKey
        if theme == .system {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(theme.rawValue, forKey: key)
        }
        applyAppearance(theme.nsAppearance)
    }
}
