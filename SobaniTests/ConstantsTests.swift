import AppKit
import Foundation
import Testing
import os.log
@testable import Sobani

/// Constants.swiftの定数・ユーティリティの整合性と動作を検証するテスト
@Suite(.serialized)
@MainActor struct ConstantsTests {

    private let logger = Logger(category: "ConstantsTests")

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sobani_test_\(UUID().uuidString)")
    }

    // MARK: - AppConstants 整合性検証

    /// ウィンドウサイズ定数の大小関係が正しいことを検証
    @Test func appConstants_WindowSizeRange() {
        #expect(AppConstants.minImageHeight < AppConstants.defaultWindowHeight)
        #expect(AppConstants.defaultWindowHeight < AppConstants.maxImageHeight)
    }

    /// 不透明度の範囲が0.0〜1.0以内であることを検証
    @Test func appConstants_OpacityRange() {
        #expect(AppConstants.opacityMin < AppConstants.opacityMax)
        #expect(AppConstants.opacityMin >= 0.0)
        #expect(AppConstants.opacityMax <= 1.0)
    }

    /// デバウンスインターバルの大小関係が正しいことを検証
    @Test func appConstants_DebounceIntervals() {
        #expect(AppConstants.screenChangeDebounceInterval < AppConstants.wakeDebounceInterval)
    }

    /// オンボーディングバージョンが1以上であることを検証
    @Test func appConstants_OnboardingVersion() {
        #expect(AppConstants.Onboarding.currentVersion >= 1)
    }

    /// オンボーディングウィンドウサイズが正の値であることを検証
    @Test func appConstants_OnboardingSize() {
        #expect(AppConstants.Onboarding.width > 0)
        #expect(AppConstants.Onboarding.height > 0)
    }

    // MARK: - MenuItemTag 検証

    /// 全タグのrawValueが一意であることを検証
    @Test func menuItemTag_AllValuesUnique() {
        let rawValues = MenuItemTag.allCases.map { $0.rawValue }
        #expect(
            rawValues.count == Set(rawValues).count,
            "MenuItemTag に重複するrawValueがあります"
        )
    }

    /// 全タグ値が1001以上であることを検証
    @Test(arguments: MenuItemTag.allCases)
    func menuItemTag_AllValuesAboveMinimum(tag: MenuItemTag) {
        #expect(tag.rawValue >= 1001, "\(tag) のrawValue \(tag.rawValue) が 1001 未満です")
    }

    /// MenuItemTagのケース数が想定通りであることを検証
    @Test func menuItemTag_CaseCount() {
        #expect(MenuItemTag.allCases.count == 38)
    }

    // MARK: - Screen Restoration / Wake Retry 定数検証

    /// Screen Restoration定数の正値と整合性を検証
    @Test func appConstants_ScreenRestoration() {
        #expect(AppConstants.screenMatchTolerance > 0)
        #expect(AppConstants.screenIntersectionThreshold > 0)
        #expect(AppConstants.wakeInitialDelay > 0)
    }

    /// Wake Retry定数の整合性を検証（threshold < maxAttempts）
    @Test func appConstants_WakeRetryRelationship() {
        #expect(AppConstants.wakeRetryCountThreshold < AppConstants.wakeRetryMaxAttempts)
        #expect(AppConstants.wakeRetryCountThreshold >= 0)
        #expect(AppConstants.wakeRetryMaxAttempts > 0)
        #expect(AppConstants.wakeRetryInterval > 0)
    }

    /// Fallback定数の正値を検証
    @Test func appConstants_FallbackValues() {
        #expect(AppConstants.fallbackScreenSize.width > 0)
        #expect(AppConstants.fallbackScreenSize.height > 0)
    }

    /// 浮動小数点許容誤差・UI定数の正値を検証
    @Test func appConstants_MiscPositiveValues() {
        #expect(AppConstants.floatingPointTolerance > 0)
        #expect(AppConstants.statusBarIconSize > 0)
        #expect(AppConstants.menuWindowMinWidth > 0)
        #expect(AppConstants.menuTabPadding > 0)
        #expect(AppConstants.layoutDialogFieldWidth > 0)
        #expect(AppConstants.layoutDialogFieldHeight > 0)
    }

    /// appNameが正しい値であることを検証
    @Test func testAppName() {
        #expect(AppConstants.appName == "Sobani")
    }

    /// loggerSubsystemが正しい値であることを検証
    @Test func testLoggerSubsystem() {
        #expect(AppConstants.loggerSubsystem == "com.shiroemons.Sobani")
    }

    /// UserDefaultsキーが正しい値であることを検証
    @Test func appConstants_UserDefaultsKeys() {
        #expect(AppConstants.appLanguageKey == "AppLanguage")
        #expect(AppConstants.appleLanguagesKey == "AppleLanguages")
    }

    // MARK: - AppSupportDirectory テスト

    /// カスタムbaseDirectoryが指定された場合にそのパスが返されることを検証
    @Test func appSupportDirectory_CustomBaseDirectory() throws {
        let tempDir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let result = AppSupportDirectory.url(baseDirectory: tempDir, logger: logger)
        #expect(result?.path == tempDir.path)
    }

    /// 存在しないディレクトリが自動作成されることを検証
    @Test func appSupportDirectory_CreatesNonexistentDirectory() throws {
        let tempDir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(!FileManager.default.fileExists(atPath: tempDir.path))

        let result = AppSupportDirectory.url(baseDirectory: tempDir, logger: logger)

        #expect(result != nil)
        #expect(FileManager.default.fileExists(atPath: tempDir.path))
    }

    /// 既存ディレクトリがそのまま返されることを検証
    @Test func appSupportDirectory_ExistingDirectory() throws {
        let tempDir = makeTempDirectory()
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let result = AppSupportDirectory.url(baseDirectory: tempDir, logger: logger)
        #expect(result?.path == tempDir.path)
    }

    @Test("保存ディレクトリと同名のファイルを保護し、利用可能な保存先だけを有効にする", arguments: [true, false])
    func unavailableStoragePreservesExistingFiles(blockRoot: Bool) throws {
        let base = makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: base) }
        if !blockRoot { try files.createDirectory(at: base, withIntermediateDirectories: true) }
        let occupied = blockRoot ? [base] : ["images", "layouts"].map { base.appendingPathComponent($0) }
        let marker = Data("preserve".utf8)
        for url in occupied { try marker.write(to: url) }

        let windows = WindowStateManager(baseDirectory: base)
        #expect(windows.loadStates().isEmpty)
        #expect(windows.isSaveBlocked == blockRoot)
        #expect(windows.saveStates([]) == !blockRoot)
        let queue = ScreenRestorationManager(baseDirectory: base)
        #expect(queue.savePending() == !blockRoot)
        let images = ImageManager(baseDirectory: base)
        #expect(images.registeredImageNames().isEmpty)
        #expect(try images.registerPNGData(createTestPNGData(), name: "sample") == nil)
        let presets = LayoutPresetManager(baseDirectory: base)
        #expect(presets.layoutsDirectoryURL == nil)
        #expect(!presets.savePreset(name: "sample", states: []))
        for url in occupied { #expect(try Data(contentsOf: url) == marker) }
    }

    /// nil baseDirectoryでデフォルトパスが使用されることを検証
    @Test func appSupportDirectory_NilBaseDirectoryUsesDefault() {
        let result = AppSupportDirectory.url(baseDirectory: nil, logger: logger)
        #expect(result != nil)
        #expect(result?.lastPathComponent == AppConstants.appName)
    }

    // MARK: - NSMenu.item(withMenuTag:) テスト

    /// 該当タグのメニューアイテムが正しく検索されることを検証
    @Test func nsMenu_ItemWithMenuTag_FindsItem() {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Test", action: nil, keyEquivalent: "")
        item.tag = MenuItemTag.quit.rawValue
        menu.addItem(item)

        let found = menu.item(withMenuTag: .quit)
        #expect(found != nil)
        #expect(found?.title == "Test")
    }

    /// 存在しないタグでnilが返されることを検証
    @Test func nsMenu_ItemWithMenuTag_ReturnsNilForMissingTag() {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Test", action: nil, keyEquivalent: "")
        item.tag = MenuItemTag.quit.rawValue
        menu.addItem(item)

        #expect(menu.item(withMenuTag: .addImage) == nil)
    }

    /// 空メニューでnilが返されることを検証
    @Test func nsMenu_ItemWithMenuTag_EmptyMenu() {
        let menu = NSMenu()
        #expect(menu.item(withMenuTag: .quit) == nil)
    }

    // MARK: - L() ローカライズヘルパーテスト

    /// L()が空でない文字列を返すことを検証
    @Test func localizeHelper_ReturnsNonEmptyString() {
        let result = L("dialog.select")
        #expect(!result.isEmpty)
    }

    /// L()に空キーを渡した場合に空文字列が返されることを検証
    @Test func localizeHelper_HandlesEmptyKey() {
        let result = L("")
        #expect(result.isEmpty)
    }

    // MARK: - SFSymbolUtils テスト

    @Test func symbolConfigurationFailurePreservesTheOriginalIcon() {
        final class UnsupportedIcon: NSImage {
            override func withSymbolConfiguration(_ configuration: NSImage.SymbolConfiguration) -> NSImage? { nil }
        }
        let image = UnsupportedIcon(size: CGSize(width: 16, height: 16))
        let icon = SFSymbolUtils.configuredIcon(image, pointSize: 20, weight: .medium, color: .red)
        #expect(icon === image)
    }

    /// 有効なSF Symbol名でnon-nilが返されることを検証
    @Test func sfSymbolUtils_ValidSymbolReturnsImage() {
        let image = SFSymbolUtils.icon("photo")
        #expect(image != nil)
    }

    /// 無効なSF Symbol名でnilが返されることを検証
    @Test func sfSymbolUtils_InvalidSymbolReturnsNil() {
        let image = SFSymbolUtils.icon("this.symbol.does.not.exist.xyz")
        #expect(image == nil)
    }

    /// デフォルトパラメータ（menuIconPointSize, .regular）で動作することを検証
    @Test func sfSymbolUtils_DefaultParametersWork() {
        let image = SFSymbolUtils.icon("star")
        #expect(image != nil)
    }

    /// カスタムpointSizeとweightで動作することを検証
    @Test func sfSymbolUtils_CustomPointSizeAndWeightWork() {
        let image = SFSymbolUtils.icon("star", pointSize: 18, weight: .medium)
        #expect(image != nil)
    }

    // MARK: - GhostModeSettings テスト

    /// ghostModeAlpha定数の範囲が正しいことを検証
    @Test func appConstants_GhostModeAlphaRange() {
        #expect(AppConstants.ghostModeAlphaMin < AppConstants.ghostModeAlphaMax)
        #expect(AppConstants.ghostModeAlphaMin >= 0.0)
        #expect(AppConstants.ghostModeAlphaMax <= 1.0)
        #expect(AppConstants.ghostModeAlphaDefault >= AppConstants.ghostModeAlphaMin)
        #expect(AppConstants.ghostModeAlphaDefault <= AppConstants.ghostModeAlphaMax)
    }

    /// 未設定時にデフォルト値が返されることを検証
    @Test func ghostModeSettings_DefaultValue() throws {
        try withGhostModeDefaults { defaults in
            #expect(GhostModeSettings.loadAlpha(from: defaults) == AppConstants.ghostModeAlphaDefault)
        }
    }

    @Test(arguments: [(0.0, AppConstants.ghostModeAlphaMin), (1.0, AppConstants.ghostModeAlphaMax)])
    func ghostModeSettings_ClampsOutOfRange(input: CGFloat, expected: CGFloat) throws {
        try withGhostModeDefaults { defaults in
            defaults.set(Double(input), forKey: AppConstants.ghostModeAlphaKey)
            #expect(GhostModeSettings.loadAlpha(from: defaults) == expected)

            GhostModeSettings.saveAlpha(input, to: defaults)
            #expect(defaults.double(forKey: AppConstants.ghostModeAlphaKey) == Double(expected))
        }
    }

    /// UserDefaultsへの保存・読み出しラウンドトリップを検証
    @Test func ghostModeSettings_RoundTrip() throws {
        try withGhostModeDefaults { defaults in
            GhostModeSettings.saveAlpha(0.5, to: defaults)
            #expect(GhostModeSettings.loadAlpha(from: defaults) == 0.5)
        }
    }

    @Test func ghostModeSettings_NonFiniteWritePreservesSavedValue() throws {
        try withGhostModeDefaults { defaults in
            GhostModeSettings.saveAlpha(0.5, to: defaults)
            GhostModeSettings.saveAlpha(.nan, to: defaults)
            GhostModeSettings.saveAlpha(.infinity, to: defaults)
            #expect(defaults.double(forKey: AppConstants.ghostModeAlphaKey) == 0.5)
        }
    }

    private func withGhostModeDefaults(_ body: (UserDefaults) -> Void) throws {
        let suiteName = "GhostModeSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }

    // MARK: - FormatUtils テスト

    /// 100%不透明度のフォーマットを検証
    @Test func formatUtils_formatOpacity_full() {
        #expect(FormatUtils.formatOpacity(1.0) == "100%")
    }

    /// 50%不透明度のフォーマットを検証
    @Test func formatUtils_formatOpacity_half() {
        #expect(FormatUtils.formatOpacity(0.5) == "50%")
    }

    /// 最小不透明度のフォーマットを検証
    @Test func formatUtils_formatOpacity_minimum() {
        #expect(FormatUtils.formatOpacity(0.1) == "10%")
    }

    /// 0%不透明度のフォーマットを検証
    @Test func formatUtils_formatOpacity_zero() {
        #expect(FormatUtils.formatOpacity(0.0) == "0%")
    }

    /// 四捨五入が正しく行われることを検証
    @Test func formatUtils_formatOpacity_rounding() {
        #expect(FormatUtils.formatOpacity(0.555) == "56%")
    }

    // MARK: - Notification Names

    /// imageWindowStateDidChange通知名が正しいことを検証
    @Test func notificationName_imageWindowStateDidChange() {
        #expect(
            AppConstants.imageWindowStateDidChange.rawValue
                == "com.shiroemons.Sobani.imageWindowStateDidChange"
        )
    }

    /// imageWindowListDidChange通知名が正しいことを検証
    @Test func notificationName_imageWindowListDidChange() {
        #expect(
            AppConstants.imageWindowListDidChange.rawValue
                == "com.shiroemons.Sobani.imageWindowListDidChange"
        )
    }
}

// MARK: - FormatUtils Numeric Input

/// 数値入力の解析と整数表示が、不正値でもトラップしないことを検証するテスト
@Suite struct FormatUtilsNumericTests {
    @Test(arguments: [("12.5", 12.5), (" -3 ", -3.0), ("100000", 100_000.0)])
    func parseFiniteNumberAcceptsFiniteValues(text: String, expected: CGFloat) throws {
        let value = try #require(FormatUtils.parseFiniteNumber(text))
        #expect(abs(value - expected) < AppConstants.floatingPointTolerance)
    }

    @Test(arguments: ["", "abc", "nan", "inf", "-inf", "1e309", "1e300", "100001"])
    func parseFiniteNumberRejectsInvalidValues(text: String) {
        #expect(FormatUtils.parseFiniteNumber(text) == nil)
    }

    @Test func integerStringRoundsAndNeverTraps() {
        #expect(FormatUtils.integerString(10.5) == "11")
        #expect(FormatUtils.integerString(-10.5) == "-11")
        #expect(FormatUtils.integerString(99.9, rule: .towardZero) == "99")
        #expect(FormatUtils.formatDimensions(width: 99.9, height: 100) == "100×100 pt")
        #expect(FormatUtils.integerString(.nan).isEmpty)
        #expect(FormatUtils.integerString(.infinity).isEmpty)
        #expect(FormatUtils.integerString(1e300).isEmpty)
    }

    @Test func formatUtils_formatOpacity_handlesNonFinite() {
        #expect(FormatUtils.formatOpacity(.nan) == "0%")
        #expect(FormatUtils.formatOpacity(.infinity) == "0%")
        #expect(FormatUtils.formatOpacity(-.infinity) == "0%")
    }
}

// MARK: - Debouncer

/// メニュー操作中も予約を実行し、取り消しや即時実行で重複しないことを検証する。
@Suite @MainActor struct DebouncerTests {
    @Test func firesWhileTrackingEvents() {
        let debouncer = Debouncer(delay: 0)
        var calls = 0
        debouncer.schedule { calls += 1 }
        let deadline = Date().addingTimeInterval(0.2)
        while calls == 0, Date() < deadline {
            RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.005))
        }
        #expect(calls == 1)
        #expect(!debouncer.isPending)
    }

    @Test func flushRunsOnlyTheLatestActionOnce() {
        let debouncer = Debouncer(delay: 60)
        var calls: [Int] = []
        debouncer.schedule { calls.append(1) }
        debouncer.schedule { calls.append(2) }
        #expect(debouncer.isPending)

        debouncer.flush()
        debouncer.flush()

        #expect(calls == [2])
        #expect(!debouncer.isPending)
    }

    @Test func cancelDropsPendingAction() {
        let debouncer = Debouncer(delay: 60)
        var called = false
        debouncer.schedule { called = true }

        debouncer.cancel()
        debouncer.flush()

        #expect(!called)
        #expect(!debouncer.isPending)
    }
}
