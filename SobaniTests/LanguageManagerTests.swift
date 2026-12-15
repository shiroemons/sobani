import Foundation
import Testing
@testable import Sobani

/// 言語設定の変更・永続化、バンドル切り替え、言語変更通知の発行を検証するテスト
@Suite(.serialized)
@MainActor final class LanguageManagerTests {
    // LanguageManager 内部の UserDefaults キーと同一値。
    // LanguageManager 側のキーが変更された場合にテストが失敗して気づける。
    private static let appLanguageKey = "AppLanguage"
    private static let appleLanguagesKey = "AppleLanguages"

    private let suiteName: String
    private let testDefaults: UserDefaults
    private let manager: LanguageManager

    init() throws {
        let suiteName = "test-language-\(UUID().uuidString)"
        let testDefaults = try #require(UserDefaults(suiteName: suiteName))
        self.suiteName = suiteName
        self.testDefaults = testDefaults
        self.manager = LanguageManager(defaults: testDefaults, updatesSharedBundle: false)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Language Setting

    @Test func systemLanguagePrefersRegionalSettingsAndFallsBackToSupportedLocalizations() {
        let preferred = LanguageManager.systemLanguageCode(preferences: ["en-GB", "ja"]) {
            Issue.record("優先言語が取得できるときはバンドルを再照会しない")
            return ["ja"]
        }
        #expect(preferred == "en")
        #expect(LanguageManager.systemLanguageCode(preferences: nil) { ["fr", "en"] } == "en")
        #expect(LanguageManager.systemLanguageCode(preferences: []) { ["fr"] } == "ja")
        let bundled = Bundle.main.preferredLocalizations.first { ["ja", "en"].contains($0) }
        #expect(LanguageManager.systemLanguageCode(preferences: nil) == (bundled ?? "ja"))
    }

    @Test("言語設定を読むだけではシステム UI の言語を上書きせず、起動時に明示した言語だけを復元する",
          arguments: ["ja", "en", "system", "unknown"])
    func restoreExplicitLanguageOnlyAtLaunch(raw: String) {
        let original = ["fr", "en"]
        testDefaults.set(original, forKey: Self.appleLanguagesKey)
        testDefaults.set(raw, forKey: Self.appLanguageKey)
        let reader = LanguageManager(defaults: testDefaults, updatesSharedBundle: false)
        #expect(reader.currentLanguage == (Language(rawValue: raw) ?? .system))
        #expect(testDefaults.stringArray(forKey: Self.appleLanguagesKey) == original)
        LanguageManager.restoreLanguageAtLaunch(in: testDefaults)
        let expected = ["ja", "en"].contains(raw) ? [raw] : original
        #expect(testDefaults.stringArray(forKey: Self.appleLanguagesKey) == expected)
    }

    /// デフォルト言語がsystemであることを検証
    @Test func defaultLanguageIsSystem() {
        #expect(manager.currentLanguage == .system)
    }

    /// 日本語への切り替えとUserDefaults永続化を検証
    @Test func setLanguageToJapanese() {
        manager.currentLanguage = .japanese
        #expect(manager.currentLanguage == .japanese)
        #expect(testDefaults.string(forKey: Self.appLanguageKey) == "ja")
    }

    /// 英語への切り替えとUserDefaults永続化を検証
    @Test func setLanguageToEnglish() {
        manager.currentLanguage = .english
        #expect(manager.currentLanguage == .english)
        #expect(testDefaults.string(forKey: Self.appLanguageKey) == "en")
    }

    /// システム言語への切り替えでUserDefaultsがクリアされることを検証
    @Test func setLanguageToSystemRemovesDefaults() {
        manager.currentLanguage = .japanese
        manager.currentLanguage = .system
        #expect(manager.currentLanguage == .system)
        #expect(testDefaults.string(forKey: Self.appLanguageKey) == nil)
    }

    /// Language enumが3つのケースを持つことを検証
    @Test func allLanguageCases() {
        #expect(Language.allCases.count == 3)
        #expect(Language.allCases.contains(.system))
        #expect(Language.allCases.contains(.japanese))
        #expect(Language.allCases.contains(.english))
    }

    /// 各言語の表示名が正しいことを検証
    @Test func languageDisplayNames() {
        #expect(Language.japanese.displayName == "日本語")
        #expect(Language.english.displayName == "English")
    }

    // MARK: - Bundle

    /// システム言語でもバンドルが設定されることを検証
    @Test func systemLanguageBundleIsNotNil() {
        manager.currentLanguage = .system
        // .system でもシステム言語に基づくバンドルが設定される
        #expect(manager.currentBundle != nil)
    }

    /// 英語からシステム言語に戻した際にバンドルが復元されUserDefaultsがクリアされることを検証
    @Test func switchFromEnglishToSystemRestoresBundle() {
        manager.currentLanguage = .english
        #expect(manager.currentBundle != nil)

        manager.currentLanguage = .system
        // システム言語に戻してもバンドルが設定されている（nil にならない）
        #expect(manager.currentBundle != nil)
        #expect(testDefaults.string(forKey: Self.appLanguageKey) == nil)
    }

    // MARK: - Notification

    /// 言語変更時にlanguageDidChange通知が発行されることを検証
    @Test func languageChangePostsNotification() async {
        await confirmation("Language change notification posted") { confirm in
            let observer = NotificationCenter.default.addObserver(
                forName: .languageDidChange,
                object: nil,
                queue: nil
            ) { _ in
                confirm()
            }
            manager.currentLanguage = .english
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// システム言語への切り替え時にlanguageDidChange通知が発行されることを検証
    @Test func switchToSystemPostsNotification() async {
        manager.currentLanguage = .english

        await confirmation("Language change notification posted on system switch") { confirm in
            let observer = NotificationCenter.default.addObserver(
                forName: .languageDidChange,
                object: nil,
                queue: nil
            ) { _ in
                confirm()
            }
            manager.currentLanguage = .system
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 通知名がアプリのサブシステムで名前空間化されていることを検証
    @Test func languageDidChangeNameIsNamespaced() {
        #expect(Notification.Name.languageDidChange.rawValue == "\(AppConstants.loggerSubsystem).languageDidChange")
    }

    // MARK: - Shared Bundle

    /// 言語変更でL()が参照する共有バンドルが更新され、別スレッドからも同時に読み取れることを検証
    @Test func sharedBundleIsUpdatedAndReadableConcurrently() throws {
        let savedBundle = sharedLocalizationBundle
        defer { sharedLocalizationBundle = savedBundle }

        let sharedUpdatingManager = LanguageManager(defaults: testDefaults, updatesSharedBundle: true)
        sharedUpdatingManager.currentLanguage = .english
        let bundle = try #require(sharedUpdatingManager.currentBundle)
        #expect(sharedLocalizationBundle === bundle)

        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            _ = L("menu.quit")
        }
        #expect(sharedLocalizationBundle === bundle)
        sharedUpdatingManager.currentLanguage = .system
    }
}
