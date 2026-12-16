import AppKit
import Foundation
import Testing
@testable import Sobani

@Suite @MainActor struct AppThemeTests {
    @Test(arguments: ["light", "dark", "system"])
    func settingsAndManagementFollowSystemAppearance(legacyValue: String) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(legacyValue, forKey: "AppTheme")
        let delegate = AppDelegate()
        delegate.preferences = AppPreferences(languageManager: LanguageManager(defaults: defaults, updatesSharedBundle: false))
        let controller = ManagementPanelController(appDelegate: delegate)
        let initialAppearance = NSApp.appearance
        controller.show()
        delegate.showSettings()
        defer {
            controller.close()
            delegate.settingsPanel.close()
        }
        let management = try #require(NSApp.windows.first { $0.delegate === controller })
        for panel in [management, delegate.settingsPanel] {
            #expect(panel.appearance == nil)
            #expect(panel.effectiveAppearance.name == NSApp.effectiveAppearance.name)
        }
        #expect(NSApp.appearance === initialAppearance)
        #expect(defaults.string(forKey: "AppTheme") == legacyValue)
    }

    @Test func menuChangesApplyOnceAndUseTheSamePreferencesWhenReopened() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let language = LanguageManager(defaults: defaults, updatesSharedBundle: false)
        let delegate = AppDelegate(loginManager: LaunchAtLoginManager(service: MockLoginItemService(mockStatus: .notRegistered)))
        delegate.preferences = AppPreferences(languageManager: language)
        let menu = NSMenu()
        delegate.updateSettingsMenu(menu, language: language.currentLanguage)
        let settings = menu.items.flatMap { $0.submenu?.items ?? [] }
        let english = try #require(settings.first { $0.representedObject as? String == Language.english.rawValue })
        for _ in 0..<2 {
            delegate.changeLanguage(english)
        }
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
        #expect(selected.compactMap { $0.representedObject as? String } == ["en"])
        let refreshed = try #require(menu.item(withTag: MenuItemTag.ghostModeAlphaSlider.rawValue)?.view)
        let restored = try #require(refreshed.descendants(of: NSSlider.self).first)
        #expect(abs(restored.doubleValue - 0.72) < 0.001)
    }
}
