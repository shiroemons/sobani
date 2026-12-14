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
