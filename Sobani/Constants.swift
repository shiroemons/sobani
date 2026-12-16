import Cocoa
import os.log

struct WindowCommand {
    private let key: String
    let symbol: String

    var title: String { L("floating_menu." + key) }
    var shortLabel: String { L("floating_menu.label." + key) }

    static let crop = Self(key: "crop", symbol: "crop")
    static let flip = Self(key: "flip", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right")
    static let adjust = Self(key: "adjust", symbol: "slider.horizontal.3")
    static let removeBackground = Self(key: "remove_background", symbol: "eraser.fill")
    static let ghostMode = Self(key: "ghost_mode", symbol: AppConstants.ghostModeSymbol)
    static let resetDisplay = Self(key: "reset_display", symbol: "arrow.counterclockwise")
    static let hide = Self(key: "hide", symbol: AppConstants.hiddenWindowSymbol)
    static let close = Self(key: "close", symbol: AppConstants.closeSymbol)
}

enum AppConstants {
    // App Identity
    static let appName = "Sobani"
    static let loggerSubsystem = "com.shiroemons.Sobani"

    static let defaultImageName = "default"

    // Window
    static let defaultWindowHeight: CGFloat = 600
    static let minImageHeight: CGFloat = 100
    static let maxImageHeight: CGFloat = 6000
    static let windowSpawnRandomOffset: CGFloat = 100
    static let scrollScaleSensitivity: CGFloat = 0.01
    static let dialScrollSensitivity: CGFloat = 0.5
    /// 精密スクロールでないホイール 1 行をポイントに換算する量（トラックパッドの精密スクロールと単位を揃える）
    static let scrollPointsPerLine: CGFloat = 10
    /// 数値入力欄で受け付ける絶対値の上限（これを超える値は入力ミスとして扱う）
    static let maxNumericInputMagnitude: CGFloat = 100_000

    // Screen Restoration
    static let screenChangeDebounceInterval: TimeInterval = 1.0
    static let wakeDebounceInterval: TimeInterval = 1.5
    static let wakeInitialDelay: TimeInterval = 3.0
    static let wakeDetectDriftThreshold: CGFloat = 1.0
    static let screenMatchTolerance: CGFloat = 100
    static let screenIntersectionThreshold: CGFloat = 50

    // Fallback
    static let fallbackScreenSize = NSSize(width: 1920, height: 1080)

    // Floating-point comparison
    static let floatingPointTolerance: CGFloat = 0.01
    /// 0〜1 に正規化された座標（`CropRect` 等）同士の比較に使う許容誤差。
    /// `floatingPointTolerance`（0.01）は正規化座標では画像の 1% に相当し粗すぎるため別に持つ。
    static let normalizedTolerance: CGFloat = 1e-4

    // Hit Test
    /// 透過ピクセル判定のしきい値。alpha 値がこの値未満ならクリックスルーする。
    static let hitTestAlphaThreshold: UInt8 = 16

    // Hotkey
    static let optionHKeyCode: UInt16 = 4
    static let optionMKeyCode: UInt16 = 46    // Option + M (管理パネル切り替え)
    static let escKeyCode: UInt16 = 53
    static let hotkeySignature: FourCharCode = 0x534F424E  // "SOBN"

    // Display ID
    static let unknownDisplayID: CGDirectDisplayID = 0
    static let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")

    // Status Bar
    static let statusBarIconSize: CGFloat = 18

    // Menu
    static let menuWindowMinWidth: CGFloat = 10
    static let menuIconPointSize: CGFloat = 14

    // Image Preview Panel
    static let previewMaxDimension: CGFloat = 256
    static let previewGap: CGFloat = 6
    static let previewFallbackMouseOffset: CGFloat = 20
    static let menuTabPadding: CGFloat = 16
    static let layoutDialogFieldWidth: CGFloat = 260
    static let layoutDialogFieldHeight: CGFloat = 24

    // Screen Restoration (追加)
    static let wakeRetryCountThreshold = 2
    static let wakeRetryMaxAttempts = 10
    static let wakeRetryInterval: TimeInterval = 3.0

    // Launch Restoration
    /// 起動後、ディスプレイ構成の変化に追従してアンカー位置を再適用し続ける期間（ログイン直後の
    /// 外部ディスプレイ認識遅延・プライマリ入れ替わりに対応）
    static let launchRestoreWindow: TimeInterval = 120

    // Persistence
    /// ウィンドウ状態変更から `window_states.json` へ保存するまでのデバウンス間隔
    static let statePersistDebounceInterval: TimeInterval = 1.0
    /// 画面構成変更の直後は macOS がウィンドウを一時退避している可能性があるため保存を見送る期間
    static let statePersistScreenSettleInterval: TimeInterval = 10
    /// 登録できる画像の縦横それぞれの最大ピクセル数（巨大画像のデコードでメモリを使い果たさないため）
    static let maxImagePixelDimension = 16_384
    /// 登録できる画像の総ピクセル数の上限（約 1.3 億ピクセル。RGBA で約 512MB）
    static let maxImagePixelCount = 128 * 1_024 * 1_024
    /// サービス（「Sobani で表示」）1 回の呼び出しで開く画像の最大数（大量のウィンドウ生成を防ぐ）
    static let maxServiceImageCount = 20

    // Opacity
    static let opacityMin: CGFloat = 0.1
    static let opacityMax: CGFloat = 1.0

    // Ghost Mode
    static let ghostModeAlphaDefault: CGFloat = 0.3
    static let ghostModeAlphaMin: CGFloat = 0.1
    static let ghostModeAlphaMax: CGFloat = 0.9
    static let ghostModeAlphaKey = "ghostModeAlpha"
    static let ghostModeAnimationDuration: TimeInterval = 0.3
    static let optionGKeyCode: UInt16 = 5
    static let ghostModeSymbol = "face.dashed"
    static let normalModeSymbol = "face.smiling"
    static let hiddenWindowSymbol = "eye.slash"
    static let visibleWindowSymbol = "eye"
    static let opacitySymbol = "circle.lefthalf.filled"
    static let themeSystemSymbol = "circle.lefthalf.filled"
    static let themeLightSymbol = "sun.max"
    static let themeDarkSymbol = "moon"
    static let themeParentSymbol = "paintbrush"
    static let resetSymbol = "arrow.counterclockwise.circle"
    static let closeSymbol = "xmark.circle"
    static let changeImageSymbol = "photo.on.rectangle"

    // Ghost Mode Slider Layout
    static let ghostAlphaSliderContainerWidth: CGFloat = 260
    static let ghostAlphaSliderContainerHeight: CGFloat = 28
    static let ghostAlphaSliderPercentWidth: CGFloat = 45
    static let ghostAlphaSliderHeight: CGFloat = 21
    static let ghostAlphaSliderTrailingMargin: CGFloat = 8

    // Ghost Alpha Slider Checkbox Layout
    static let ghostAlphaCheckboxX: CGFloat = 32
    static let ghostAlphaCheckboxSize: CGFloat = 18
    static let ghostAlphaCheckboxTrailingGap: CGFloat = 22

    // Crop
    static let cropMinProportion: CGFloat = 0.1
    static let cropOverlayAlpha: CGFloat = 0.5

    // Crop Editor
    static let cropEditorPanelWidth: CGFloat = 480
    static let cropEditorPanelHeight: CGFloat = 648
    static let cropEditorTopBarHeight: CGFloat = 90
    static let cropEditorToolbarHeight: CGFloat = 130
    static let cropEditorLastToolbarModeKey = "cropEditorLastToolbarMode"
    static let cropEditorCanvasPadding: CGFloat = 20
    static let cropEditorCanvasGap: CGFloat = 4
    static let cropEditorHandleLength: CGFloat = 20
    static let cropEditorHandleThickness: CGFloat = 3
    static let cropEditorGridLineWidth: CGFloat = 0.5
    static let cropEditorOverlayAlpha: CGFloat = 0.6

    // Top bar pill buttons
    static let cropEditorPillButtonSize: CGFloat = 36
    static let cropEditorPillCornerRadius: CGFloat = 18

    // Crop Editor - Apple-style colors
    static let cropEditorToolbarBackgroundLight: CGFloat = 0.98
    static let cropEditorToolbarBackgroundDark: CGFloat = 0.18
    static let cropEditorPillBackgroundDarkAlpha: CGFloat = 0.2
    static let cropEditorModeButtonSelectedDarkAlpha: CGFloat = 0.15

    // Ruler dial
    static let cropEditorRulerHeight: CGFloat = 36
    static let cropEditorRulerTickSpacing: CGFloat = 6

    // Straighten Slider
    static let straightenMinAngle: CGFloat = -45
    static let straightenMaxAngle: CGFloat = 45
    static let straightenMajorTickInterval = 15
    static let straightenMinorTickInterval = 5
    static let straightenZeroSnapThreshold: CGFloat = 1.0
    static let straightenScrollSensitivity: CGFloat = 0.5
    static let straightenInertiaDecayRate: CGFloat = 0.95
    static let straightenInertiaMinVelocity: CGFloat = 0.1
    static let straightenInertiaFrameInterval: TimeInterval = 1.0 / 60.0

    // Straighten Slider - Fade Trail
    static let straightenFadeDuration: CGFloat = 0.5
    static let straightenFadeHighlightHeight: CGFloat = 18
    static let straightenFadeHighlightWidth: CGFloat = 1.5

    // Selector View (shared by AspectRatio and CropShape selectors)
    static let selectorButtonSpacing: CGFloat = 8
    static let selectorCornerRadius: CGFloat = 6
    static let selectorSelectedAlpha: CGFloat = 0.1

    // Crop Shape
    static let cornerRadiusHandleSize: CGFloat = 8
    static let cornerRadiusHandleHitTolerance: CGFloat = 14
    static let cornerRadiusMin: CGFloat = 0.0
    static let cornerRadiusMax: CGFloat = 1.0
    static let cornerRadiusDefault: CGFloat = 0.3
    static let shapeButtonSize: CGFloat = 28

    // UserDefaults Keys
    static let appLanguageKey = "AppLanguage"
    static let appThemeKey = "AppTheme"
    static let panelGlassEnabledKey = "panelGlassEnabled"
    static let appleLanguagesKey = "AppleLanguages"

    // Hotkey Settings
    static let hotkeyEnabledKey = "hotkeyEnabled"
    static let hotkeyToggleVisibilityKeyCodeKey = "hotkeyToggleVisibilityKeyCode"
    static let hotkeyToggleVisibilityModifiersKey = "hotkeyToggleVisibilityModifiers"
    static let hotkeyToggleGhostModeKeyCodeKey = "hotkeyToggleGhostModeKeyCode"
    static let hotkeyToggleGhostModeModifiersKey = "hotkeyToggleGhostModeModifiers"
    static let hotkeyToggleManagementKeyCodeKey = "hotkeyToggleManagementKeyCode"
    static let hotkeyToggleManagementModifiersKey = "hotkeyToggleManagementModifiers"
    static let hotkeyToggleScreenVisKeyCodeKey = "hotkeyToggleScreenVisKeyCode"
    static let hotkeyToggleScreenVisModifiersKey = "hotkeyToggleScreenVisModifiers"
    static let hotkeyToggleScreenGhostKeyCodeKey = "hotkeyToggleScreenGhostKeyCode"
    static let hotkeyToggleScreenGhostModifiersKey = "hotkeyToggleScreenGhostModifiers"

    // Window Snap
    static let snapThreshold: CGFloat = 8
    static let snapEnabledKey = "windowSnapEnabled"

    // Position Log
    static let positionLogEnabledKey = "positionLogEnabled"

    // Floating Menu
    static let floatingMenuButtonSize: CGFloat = 36
    static let floatingMenuColumnWidth: CGFloat = 50
    static let floatingMenuPadding: CGFloat = 8
    static let floatingMenuGap: CGFloat = 4
    static let floatingMenuCornerRadius: CGFloat = 10

    // Floating Menu Opacity Slider
    static let floatingMenuSliderRowHeight: CGFloat = 28
    static let floatingMenuSeparatorHeight: CGFloat = 1

    // Menu Opacity Slider (two-line layout)
    static let opacitySliderContainerHeight: CGFloat = 44
    static let opacitySliderTopRowHeight: CGFloat = 20

    // Onboarding
    enum Onboarding {
        static let width: CGFloat = 520
        static let height: CGFloat = 480
        static let currentVersion = 2
        static let completedVersionKey = "onboardingCompletedVersion"
    }

    // Management Panel
    static let managementPanelWidth: CGFloat = 1200
    static let managementPanelHeight: CGFloat = 800
    static let managementPreviewMaxHeight: CGFloat = 300
    static let managementSplitIdealWidth: CGFloat = 500
    static let managementImagePickerPopoverWidth: CGFloat = 400
    static let managementImagePickerPopoverHeight: CGFloat = 300
    static let managementImagePickerListWidth: CGFloat = 220
    static let managementImagePickerPreviewWidth: CGFloat = 170
    static let layoutUndoTimeoutSeconds: Double = 5
    static let managementMinimapPadding: CGFloat = 16
    static let minimapDragMinimumDistance: CGFloat = 3

    // App Version
    struct VersionInfo: Sendable {
        let version: String
        let buildLabel: String

        init(info: [String: Any]?) {
            let release = info?["CFBundleShortVersionString"] as? String ?? ""
            let build = info?["CFBundleVersion"] as? String ?? ""
            version = release.isEmpty ? "unknown" : release
            buildLabel = build == version ? "" : build
        }
    }
    static let versionInfo = VersionInfo(info: Bundle.main.infoDictionary)

    // MARK: - Notifications
    static let imageWindowStateDidChange = Notification.Name(
        "\(loggerSubsystem).imageWindowStateDidChange"
    )
    static let imageWindowListDidChange = Notification.Name(
        "\(loggerSubsystem).imageWindowListDidChange"
    )
    static let registeredImagesDidChange = Notification.Name(
        "\(loggerSubsystem).registeredImagesDidChange"
    )
    /// レイアウトプリセットの保存・削除・リネームで発火する
    static let layoutPresetsDidChange = Notification.Name(
        "\(loggerSubsystem).layoutPresetsDidChange"
    )

    // MARK: - Notification UserInfo Keys
    static let notificationTriggerKey = "trigger"

    /// snapshot.update イベントの発火原因を示すトリガー
    enum SnapshotTrigger: String {
        case launch
        // imageWindowStateDidChange 経由
        case position
        case image
        case editing
        case size
        case flip
        case opacity
        case rotation
        case reset
        case ghost
        case ghostAlpha
        case hidden
        case crop
        // imageWindowListDidChange 経由
        case windowAdd = "window.add"
        case windowRemove = "window.remove"
        case reorder
        case layout
        case zorder
        case closeAll
    }
}

enum MenuItemTag: Int, CaseIterable, Sendable {
    // Phase 2 で使用
    case resetToDefault = 1001
    case defaultImage = 1002
    case changeDefaultImage = 1003
    case resetDefaultImage = 1004
    case addImage = 1005
    case showCount = 1006
    case flipHorizontal = 1007
    case adjust = 1008
    case moveToFront = 1009
    case moveToBack = 1010
    case close = 1011
    case launchAtLogin = 1012
    case checkForUpdates = 1013
    case quit = 1014
    case changeImageSubmenu = 1015
    case addNewWindowSubmenu = 1016
    case otherSubmenu = 1018
    case showOnboarding = 1019
    case removeBackground = 1020
    case flipContext = 1021
    case adjustPanelContext = 1022
    case layoutSubmenu = 1023
    case saveLayout = 1024
    case deleteLayout = 1025
    case updateLayout = 1026
    case createLayout = 1027
    case settingsSubmenu = 1028
    case bulkResetSubmenu = 1029
    case renameLayout = 1030
    case cropImage = 1031
    case resetCrop = 1032
    case ghostModeToggle = 1033
    case ghostModeAllDisable = 1034
    case ghostModeAlphaSlider = 1035
    case opacitySliderContext = 1036
    case hideWindowToggle = 1037
    case managementPanel = 1038
    case quitWithoutSaving = 1039
}

// MARK: - SF Symbol Utils

enum SFSymbolUtils {
    static func icon(
        _ name: String,
        pointSize: CGFloat = AppConstants.menuIconPointSize,
        weight: NSFont.Weight = .regular,
        color: NSColor? = nil
    ) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        return configuredIcon(image, pointSize: pointSize, weight: weight, color: color)
    }

    static func configuredIcon(_ image: NSImage, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor?) -> NSImage {
        var config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        if let color {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        }
        return image.withSymbolConfiguration(config) ?? image
    }
}

extension NSMenu {
    func item(withMenuTag tag: MenuItemTag) -> NSMenuItem? {
        items.first { $0.tag == tag.rawValue }
    }
}

extension Logger {
    init(category: String) {
        self.init(subsystem: AppConstants.loggerSubsystem, category: category)
    }
}
