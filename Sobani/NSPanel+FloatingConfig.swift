import AppKit
import SwiftUI

/// AppKit の操作部を作り直さず、設定とアクセシビリティの変化を背景から伝える。
struct AuxiliaryPanelBackground: View {
    enum Kind {
        case window, menu, editor
    }

    @AppStorage private var enabled: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private let kind: Kind
    private let onChange: (@MainActor (Bool) -> Void)?

    init(defaults: UserDefaults, kind: Kind, onChange: (@MainActor (Bool) -> Void)?) {
        _enabled = PanelGlass.storage(in: defaults)
        self.kind = kind
        self.onChange = onChange
    }

    var body: some View {
        let glass = PanelGlass(enabled: enabled, reduceTransparency: reduceTransparency)
        AuxiliaryPanelSurface(kind: kind, active: glass.showsBackdrop(contrast: contrast), onChange: onChange)
    }
}

/// 設定の監視と描画を分け、AppKit の操作部にも同じ適用判定を渡す。
struct AuxiliaryPanelSurface: View {
    let kind: AuxiliaryPanelBackground.Kind
    let active: Bool
    let onChange: (@MainActor (Bool) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if #available(macOS 26, *), active, kind == .menu {
                // 背景の輝度に応じて色が反転しない AppKit の小さなラベルを保護する。
                let shape = RoundedRectangle(cornerRadius: AppConstants.floatingMenuCornerRadius)
                shape.fill(scheme == .dark ? Color.black.opacity(0.48) : Color.white.opacity(0.36))
                    .glassEffect(.regular, in: shape)
            } else if kind == .editor, !active {
                // 編集画面の不透明な背景色は上下のツールバーと一緒に AppKit で管理する。
                Color.clear
            } else {
                PanelBackground(glass: active ? .active : .off)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: active, initial: true) { _, value in onChange?(value) }
    }
}

extension NSView {
    func updatePanelButtons(glass: Bool) {
        guard #available(macOS 26, *) else { return }
        for case let button as NSButton in subviews where button.isBordered && !(button is NSPopUpButton) {
            button.bezelStyle = glass ? .glass : .rounded
        }
    }
}

enum SobaniWindowLevel {
    static let image = NSWindow.Level.floating
    static let management: NSWindow.Level = .floating + 1
    static let editor: NSWindow.Level = .floating + 2
    static let menu: NSWindow.Level = .floating + 3
    static let dialog = NSWindow.Level.modalPanel
}

extension NSPanel {
    func installPanelBackground(
        in content: NSView, defaults: UserDefaults, kind: AuxiliaryPanelBackground.Kind = .window,
        onChange: (@MainActor (Bool) -> Void)? = nil
    ) {
        isOpaque = false
        backgroundColor = .clear
        if styleMask.contains(.titled) {
            // 元のフレームを保ち、固定座標の操作部より上にタイトル用の高さを残す。
            let originalFrame = frame
            styleMask.insert(.fullSizeContentView)
            titlebarAppearsTransparent = true
            setFrame(originalFrame, display: false)
        }
        contentView = content
        let background = NSHostingView(rootView: AuxiliaryPanelBackground(defaults: defaults, kind: kind, onChange: onChange))
        background.sizingOptions = []
        background.frame = content.bounds
        background.autoresizingMask = [.width, .height]
        content.addSubview(background, positioned: .below, relativeTo: nil)
    }

    /// Sobaniのフローティングパネル共通設定を適用
    func configureForFloating() {
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    /// 対象ウィンドウの横に付属パネルを置くときの原点を計算する。
    ///
    /// 右側に収まらなければ左側、それでも収まらなければ画面中央に置き、縦方向は可視領域にクランプする。
    static func auxiliaryPanelOrigin(
        near windowFrame: NSRect,
        panelSize: NSSize,
        gap: CGFloat,
        screenFrame: NSRect
    ) -> NSPoint {
        var x = windowFrame.maxX + gap
        var y = windowFrame.midY - panelSize.height / 2

        if x + panelSize.width > screenFrame.maxX {
            x = windowFrame.minX - panelSize.width - gap
        }
        if x < screenFrame.minX || x + panelSize.width > screenFrame.maxX {
            x = screenFrame.midX - panelSize.width / 2
        }
        if panelSize.height >= screenFrame.height {
            // パネルが画面より高いときはタイトルバーが見切れないよう上端を揃える
            y = screenFrame.maxY - panelSize.height
        } else {
            y = max(screenFrame.minY, min(y, screenFrame.maxY - panelSize.height))
        }

        return NSPoint(x: x, y: y)
    }

    /// `window` が表示されている画面（なければメイン画面）の可視領域を基準に付属パネルの原点を計算する。
    @MainActor
    static func auxiliaryPanelOrigin(near window: NSWindow, panelSize: NSSize, gap: CGFloat) -> NSPoint {
        auxiliaryPanelOrigin(
            near: window.frame, panelSize: panelSize, gap: gap, screenFrame: window.visibleScreenFrame
        )
    }
}
