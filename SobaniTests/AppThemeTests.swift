import AppKit
import Foundation
import Testing
@testable import Sobani

/// AppTheme enum と AppThemeSettings の動作を検証するテスト
@Suite @MainActor struct AppThemeTests {

    private let themeKey = AppConstants.appThemeKey

    private func withThemeDefaults(_ body: (UserDefaults) -> Void) throws {
        let suiteName = "AppThemeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }

    // MARK: - AppTheme enum テスト

    @Test func applyingAnAppearanceChangesOnlyTheCurrentApplication() {
        let original = NSApp.appearance
        defer { NSApp.appearance = original }
        let preferences = AppPreferences.shared
        let saved = preferences.theme
        preferences.applyAppearance(AppTheme.dark.nsAppearance)
        #expect(NSApp.appearance?.name == .darkAqua)
        preferences.applyAppearance(AppTheme.system.nsAppearance)
        #expect(NSApp.appearance == nil)
        #expect(preferences.theme == saved)
    }

    /// AppThemeが3ケースあることを検証
    @Test func testAllCasesCount() {
        #expect(AppTheme.allCases.count == 3)
    }

    /// 各ケースのrawValueが正しいことを検証
    @Test func testRawValues() {
        #expect(AppTheme.system.rawValue == "system")
        #expect(AppTheme.light.rawValue == "light")
        #expect(AppTheme.dark.rawValue == "dark")
    }

    /// 各ケースのiconNameが正しいことを検証
    @Test func testIconNames() {
        #expect(AppTheme.system.iconName == AppConstants.themeSystemSymbol)
        #expect(AppTheme.light.iconName == AppConstants.themeLightSymbol)
        #expect(AppTheme.dark.iconName == AppConstants.themeDarkSymbol)
    }

    /// systemテーマのnsAppearanceがnilであることを検証
    @Test func testNsAppearanceSystem() {
        #expect(AppTheme.system.nsAppearance == nil)
    }

    /// lightテーマのnsAppearanceが.aquaであることを検証
    @Test func testNsAppearanceLight() {
        let appearance = AppTheme.light.nsAppearance
        #expect(appearance?.name == NSAppearance.Name.aqua)
    }

    /// darkテーマのnsAppearanceが.darkAquaであることを検証
    @Test func testNsAppearanceDark() {
        let appearance = AppTheme.dark.nsAppearance
        #expect(appearance?.name == NSAppearance.Name.darkAqua)
    }

    // MARK: - AppThemeSettings テスト

    @Test func menuChangesApplyOnceAndUseTheSamePreferencesWhenReopened() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let language = LanguageManager(defaults: defaults, updatesSharedBundle: false)
        var applied: [NSAppearance.Name?] = []
        let delegate = AppDelegate(loginManager: LaunchAtLoginManager(service: MockLoginItemService(mockStatus: .notRegistered)))
        delegate.preferences = AppPreferences(languageManager: language) { applied.append($0?.name) }
        let menu = NSMenu()
        delegate.updateSettingsMenu(menu, language: language.currentLanguage)
        let settings = menu.items.flatMap { $0.submenu?.items ?? [] }
        let dark = try #require(settings.first { $0.representedObject as? String == AppTheme.dark.rawValue })
        let english = try #require(settings.first { $0.representedObject as? String == Language.english.rawValue })
        for _ in 0..<2 {
            delegate.changeTheme(dark)
            delegate.changeLanguage(english)
        }
        #expect(applied == [.darkAqua])
        #expect(AppThemeSettings.loadTheme(from: defaults) == .dark)
        #expect(language.currentLanguage == .english)
        #expect(defaults.stringArray(forKey: AppConstants.appleLanguagesKey) == ["en"])

        let snap = try #require(menu.items.first { $0.action == #selector(AppDelegate.toggleWindowSnap(_:)) })
        delegate.toggleWindowSnap(snap)
        #expect(defaults.bool(forKey: AppConstants.snapEnabledKey))
        let control = try #require(menu.item(withTag: MenuItemTag.ghostModeAlphaSlider.rawValue)?.view)
        let slider = try #require(control.descendants(of: NSSlider.self).first)
        slider.doubleValue = 0.72
        try #require(slider.sendAction(slider.action, to: slider.target))
        #expect(abs(GhostModeSettings.loadAlpha(from: defaults) - 0.72) < 0.001)

        delegate.updateSettingsMenu(menu, language: language.currentLanguage)
        let selected = menu.items.flatMap { $0.submenu?.items ?? [] }.filter { $0.state == .on }
        #expect(Set(selected.compactMap { $0.representedObject as? String }) == ["dark", "en"])
        let refreshed = try #require(menu.item(withTag: MenuItemTag.ghostModeAlphaSlider.rawValue)?.view)
        let restored = try #require(refreshed.descendants(of: NSSlider.self).first)
        #expect(abs(restored.doubleValue - 0.72) < 0.001)
    }

    /// UserDefaultsにキーがない場合はデフォルトで.systemが返されることを検証
    @Test func testDefaultThemeIsSystem() throws {
        try withThemeDefaults { defaults in
            #expect(AppThemeSettings.loadTheme(from: defaults) == .system)
            defaults.set("unknown theme", forKey: themeKey)
            #expect(AppThemeSettings.loadTheme(from: defaults) == .system)
        }
    }

    /// .darkを設定して読み取れることを検証
    @Test func testSetAndGetTheme() throws {
        try withThemeDefaults { defaults in
            var applied: [NSAppearance.Name?] = []
            AppThemeSettings.setTheme(.dark, in: defaults) { applied.append($0?.name) }
            #expect(AppThemeSettings.loadTheme(from: defaults) == .dark)
            #expect(defaults.string(forKey: themeKey) == "dark")
            #expect(applied == [.darkAqua])
        }
    }

    /// .systemを設定するとUserDefaultsからキーが削除されることを検証
    @Test func testSetSystemRemovesKey() throws {
        try withThemeDefaults { defaults in
            defaults.set(AppTheme.dark.rawValue, forKey: themeKey)
            var applied: [NSAppearance.Name?] = []
            AppThemeSettings.setTheme(.system, in: defaults) { applied.append($0?.name) }
            #expect(defaults.object(forKey: themeKey) == nil)
            #expect(AppThemeSettings.loadTheme(from: defaults) == .system)
            #expect(applied == [nil])
        }
    }
}
