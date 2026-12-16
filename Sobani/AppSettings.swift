import Cocoa

/// メニューと管理パネルで保存先と、設定変更時の再描画・通知の条件をそろえる。
@MainActor
struct AppPreferences {
    static let shared = Self(languageManager: .shared)

    let languageManager: LanguageManager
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
