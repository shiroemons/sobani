import AppKit
import Testing
@testable import Sobani

@Suite("画像プレビュー")
struct ImagePreviewPanelTests {

    // MARK: - scaledSize Tests

    /// 最大寸法以下の画像はそのまま返されることを検証
    @Test("最大寸法以下の画像はそのまま")
    func scaledSizeWithinMax() {
        let result = ImagePreviewPanel.scaledSize(for: NSSize(width: 100, height: 100))
        #expect(abs(result.width - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 100) < AppConstants.floatingPointTolerance)
    }

    /// 最大寸法を超える横長画像が正しく縮小されることを検証
    @Test("最大寸法を超える横長画像は縮小")
    func scaledSizeLandscapeOverMax() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 512, height: 256), maxDimension: 256
        )
        #expect(abs(result.width - 256) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 128) < AppConstants.floatingPointTolerance)
    }

    /// 最大寸法を超える縦長画像が正しく縮小されることを検証
    @Test("最大寸法を超える縦長画像は縮小")
    func scaledSizePortraitOverMax() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 256, height: 512), maxDimension: 256
        )
        #expect(abs(result.width - 128) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 256) < AppConstants.floatingPointTolerance)
    }

    /// 正方形画像のスケーリングが正しいことを検証
    @Test("正方形画像のスケーリング")
    func scaledSizeSquare() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 400, height: 400), maxDimension: 200
        )
        #expect(abs(result.width - 200) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 200) < AppConstants.floatingPointTolerance)
    }

    /// ゼロサイズの画像でフォールバックサイズが返されることを検証
    @Test("ゼロサイズの画像")
    func scaledSizeZero() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 0, height: 0), maxDimension: 256
        )
        #expect(abs(result.width - 256) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 256) < AppConstants.floatingPointTolerance)
    }

    /// 幅のみゼロの画像でフォールバックサイズが返されることを検証
    @Test("幅ゼロの画像")
    func scaledSizeZeroWidth() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 0, height: 100), maxDimension: 256
        )
        #expect(abs(result.width - 256) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 256) < AppConstants.floatingPointTolerance)
    }

    /// ちょうど最大寸法の画像はそのまま返されることを検証
    @Test("ちょうど最大寸法の画像")
    func scaledSizeExactMax() {
        let result = ImagePreviewPanel.scaledSize(
            for: NSSize(width: 256, height: 200), maxDimension: 256
        )
        #expect(abs(result.width - 256) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 200) < AppConstants.floatingPointTolerance)
    }

    // MARK: - calculatePanelPosition Tests

    /// メニュー右側に配置されることを検証
    @Test("メニュー右側に配置")
    func panelPositionRightSide() {
        let screenFrame = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: 700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: screenFrame, gap: 4
        )
        #expect(abs(result.x - 304) < AppConstants.floatingPointTolerance)
    }

    /// 右端を超える場合は左側に配置されることを検証
    @Test("右端超え時は左側に配置")
    func panelPositionFallbackToLeft() {
        let screenFrame = NSRect(x: 0, y: 0, width: 600, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 350...500, mouseY: 700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: screenFrame, gap: 4
        )
        #expect(abs(result.x - (350 - 200 - 4)) < AppConstants.floatingPointTolerance)
    }

    /// 左側へ折り返しても画面左外へ出る場合は左端へクランプされることを検証
    @Test("左折り返し時は左端へクランプ")
    func panelPositionClampsToLeftEdge() {
        let screenFrame = NSRect(x: 0, y: 0, width: 400, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 100...300, mouseY: 700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: screenFrame, gap: 4
        )
        #expect(abs(result.x - screenFrame.minX) < AppConstants.floatingPointTolerance)
    }

    @Test(arguments: [CGFloat(-1500)...(-1200), CGFloat(300)...600])
    func previewStaysOnMouseDisplayWhenMenusAreOnAnotherDisplay(menuX: ClosedRange<CGFloat>) {
        let frame = NSRect(x: -800, y: -510, width: 800, height: 500)
        let size = NSSize(width: 160, height: 80)
        let origin = ImagePreviewPanel.calculatePanelPosition(
            menuX: menuX, mouseY: -200, panelSize: size, visibleFrame: frame
        )
        #expect(frame.contains(NSRect(origin: origin, size: size)))
        #expect(origin.y == -240)
    }

    /// 垂直方向の中央配置を検証
    @Test("垂直方向の中央配置")
    func panelPositionVerticalCenter() {
        let screenFrame = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: 700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: screenFrame, gap: 4
        )
        #expect(abs(result.y - 600) < AppConstants.floatingPointTolerance)
    }

    /// 垂直方向の下端クランプを検証
    @Test("垂直方向のクランプ（下端）")
    func panelPositionVerticalClampBottom() {
        let visibleFrame = NSRect(x: 0, y: 100, width: 2560, height: 1340)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: 50, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: visibleFrame, gap: 4
        )
        #expect(result.y >= visibleFrame.minY)
    }

    /// 垂直方向の上端クランプを検証
    @Test("垂直方向のクランプ（上端）")
    func panelPositionVerticalClampTop() {
        let visibleFrame = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: 1500, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: visibleFrame, gap: 4
        )
        #expect(result.y + 200 <= visibleFrame.maxY)
    }

    /// スクリーン情報なしでもクラッシュしないことを検証
    @Test("スクリーン情報なしの場合")
    func panelPositionNoScreen() {
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: -700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: nil, gap: 4
        )
        #expect(result == NSPoint(x: 304, y: -800))
    }

    /// デフォルト gap 値が使用されることを検証
    @Test("デフォルト gap 値の使用")
    func panelPositionDefaultGap() {
        let screenFrame = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let result = ImagePreviewPanel.calculatePanelPosition(
            menuX: 0...300, mouseY: 700, panelSize: NSSize(width: 200, height: 200),
            visibleFrame: screenFrame
        )
        // デフォルト gap は 6
        #expect(abs(result.x - 306) < AppConstants.floatingPointTolerance)
    }

    // MARK: - fallbackPosition Tests

    @Test @MainActor func menuDisplaySuppliesScaleAndPositionWhenPointerIsOutsideDisplays() throws {
        let screen = try #require(NSScreen.screens.first)
        let frame = screen.visibleFrame
        let pointer = NSPoint(x: screen.frame.maxX + 100, y: frame.midY)
        let menu = frame.midX...(frame.midX + 30)
        let placement = ImagePreviewPanel.Placement(mouseLocation: pointer, menuX: menu, screens: [screen], main: nil)
        #expect(placement.screen === screen)
        #expect(placement.maxPixels == AppConstants.previewMaxDimension * screen.backingScaleFactor)
        let size = NSSize(width: 80, height: 80)
        #expect(frame.contains(NSRect(origin: placement.origin(for: size), size: size)))
        let fallback = ImagePreviewPanel.Placement(mouseLocation: pointer, menuX: nil, screens: [])
        let main = try #require(NSScreen.main)
        #expect(fallback.screen === main)
        #expect(main.visibleFrame.contains(NSRect(origin: fallback.origin(for: size), size: size)))
    }

    @Test @MainActor func disconnectedDisplayAndInvalidPointerNeverProduceANonfiniteOrigin() {
        let menus: [ClosedRange<CGFloat>?] = [0...40, nil]
        for bounds in menus {
            let point = NSPoint(x: 0, y: CGFloat.nan)
            let placement = ImagePreviewPanel.Placement(mouseLocation: point, menuX: bounds, screens: [], main: nil)
            #expect(placement.maxPixels == AppConstants.previewMaxDimension * 2)
            #expect(placement.origin(for: NSSize(width: 80, height: 80)) == .zero)
        }
    }

    @Test func invalidCoordinatesDoNotEnterMenuBounds() {
        let frame = NSRect(x: -800, y: -510, width: 800, height: 500)
        let invalid = NSRect(x: CGFloat.nan, y: 0, width: 200, height: 100)
        let menu = ImagePreviewPanel.menuWindowBounds(frames: [(invalid, 100), (frame, 100)], menuLevel: 100)
        #expect(menu == -800...0)
        let origin = ImagePreviewPanel.fallbackPosition(
            mouseLocation: NSPoint(x: CGFloat.nan, y: 0), panelSize: NSSize(width: 80, height: 80), visibleFrame: frame
        )
        #expect(origin == frame.origin)
    }

    @Test func fallbackPlacesPreviewInsideOffsetDisplayAtRightEdge() {
        let frame = NSRect(x: -800, y: -510, width: 800, height: 500)
        let size = NSSize(width: 160, height: 80)
        let mouse = NSPoint(x: frame.maxX - 1, y: frame.maxY - 1)
        let origin = ImagePreviewPanel.fallbackPosition(mouseLocation: mouse, panelSize: size, visibleFrame: frame, offset: 12)
        #expect(frame.contains(NSRect(origin: origin, size: size)))
        #expect(origin.x + size.width == mouse.x - 12)
        #expect(origin.y + size.height == frame.maxY)
    }

    /// フォールバック位置の基本計算を検証
    @Test("フォールバック位置の基本計算")
    func fallbackPositionBasic() {
        let mouse = NSPoint(x: 500, y: 500)
        let panelSize = NSSize(width: 200, height: 200)
        let result = ImagePreviewPanel.fallbackPosition(
            mouseLocation: mouse, panelSize: panelSize, offset: 20
        )
        #expect(abs(result.x - 520) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 400) < AppConstants.floatingPointTolerance)
    }

    /// デフォルトオフセットが使用されることを検証
    @Test("デフォルトオフセットの使用")
    func fallbackPositionDefaultOffset() {
        let mouse = NSPoint(x: 100, y: 300)
        let panelSize = NSSize(width: 200, height: 200)
        let result = ImagePreviewPanel.fallbackPosition(mouseLocation: mouse, panelSize: panelSize)
        // デフォルト offset は 20
        #expect(abs(result.x - 120) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    /// ゼロ位置でのフォールバック計算を検証
    @Test("ゼロ位置でのフォールバック計算")
    func fallbackPositionAtOrigin() {
        let mouse = NSPoint(x: 0, y: 0)
        let panelSize = NSSize(width: 100, height: 100)
        let result = ImagePreviewPanel.fallbackPosition(
            mouseLocation: mouse, panelSize: panelSize, offset: 10
        )
        #expect(abs(result.x - 10) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - (-50)) < AppConstants.floatingPointTolerance)
    }

    // MARK: - calculatePanelFrames Tests

    /// 正方形画像のパネルフレーム計算を検証
    @Test("正方形画像のパネルフレーム計算")
    func calculatePanelFramesSquare() {
        let result = ImagePreviewPanel.calculatePanelFrames(
            imageSize: NSSize(width: 200, height: 200), maxDimension: 256, padding: 8
        )
        // 200 <= 256 なのでそのまま
        #expect(abs(result.panelSize.width - 216) < AppConstants.floatingPointTolerance)
        #expect(abs(result.panelSize.height - 216) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.origin.x - 8) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.origin.y - 8) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.width - 200) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.height - 200) < AppConstants.floatingPointTolerance)
    }

    /// 横長画像のアスペクト比維持を検証
    @Test("横長画像のアスペクト比維持")
    func calculatePanelFramesLandscape() {
        let result = ImagePreviewPanel.calculatePanelFrames(
            imageSize: NSSize(width: 512, height: 256), maxDimension: 256, padding: 10
        )
        // 512 > 256 → scale = 0.5 → 256x128
        #expect(abs(result.panelSize.width - 276) < AppConstants.floatingPointTolerance)
        #expect(abs(result.panelSize.height - 148) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.width - 256) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.height - 128) < AppConstants.floatingPointTolerance)
    }

    /// maxDimension より小さい画像はそのまま使用されることを検証
    @Test("maxDimension より小さい画像")
    func calculatePanelFramesSmallImage() {
        let result = ImagePreviewPanel.calculatePanelFrames(
            imageSize: NSSize(width: 50, height: 30), maxDimension: 256, padding: 5
        )
        // 50 <= 256 なのでそのまま
        #expect(abs(result.panelSize.width - 60) < AppConstants.floatingPointTolerance)
        #expect(abs(result.panelSize.height - 40) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.width - 50) < AppConstants.floatingPointTolerance)
        #expect(abs(result.imageFrame.size.height - 30) < AppConstants.floatingPointTolerance)
    }

    // MARK: - menuWindowBounds Tests

    /// レベルとサイズでフィルタリングされることを検証
    @Test("レベルとサイズでフィルタリング")
    func menuWindowBoundsIgnoresNarrowAndLowerWindows() throws {
        let frames: [(frame: NSRect, level: Int)] = [
            (frame: NSRect(x: 0, y: 0, width: 200, height: 300), level: 100),
            (frame: NSRect(x: -100, y: 0, width: 50, height: 300), level: 100),
            (frame: NSRect(x: 600, y: 0, width: 200, height: 300), level: 50),
            (frame: NSRect(x: 300, y: 0, width: 200, height: 300), level: 150),
        ]
        let result = try #require(ImagePreviewPanel.menuWindowBounds(frames: frames, menuLevel: 100, minWidth: 60))
        #expect(result == 0...500)
    }

    @Test("最小幅と等しいウィンドウは除外")
    func menuWindowBoundsExcludesExactMinimumWidth() {
        let frames = [(frame: NSRect(x: -100, y: 0, width: 60, height: 300), level: 100)]
        #expect(ImagePreviewPanel.menuWindowBounds(frames: frames, menuLevel: 100, minWidth: 60) == nil)
    }

    /// すべてフィルタアウトされる場合を検証
    @Test("すべてフィルタアウト")
    func menuWindowBoundsAllFiltered() {
        let frames: [(frame: NSRect, level: Int)] = [
            (frame: NSRect(x: 0, y: 0, width: 10, height: 300), level: 100),  // 幅不足
            (frame: NSRect(x: 0, y: 0, width: 200, height: 300), level: 10),  // レベル不足
        ]
        let result = ImagePreviewPanel.menuWindowBounds(frames: frames, menuLevel: 100, minWidth: 60)
        #expect(result == nil)
    }

    /// 空配列で nil が返されることを検証
    @Test("空配列→nil")
    func menuWindowBoundsEmpty() {
        let result = ImagePreviewPanel.menuWindowBounds(frames: [], menuLevel: 100)
        #expect(result == nil)
    }

    /// 1フレームの境界計算を検証
    @Test("1フレームの境界計算")
    func menuWindowBoundsSingleFrame() throws {
        let frames = [(frame: NSRect(x: 100, y: 200, width: 300, height: 400), level: 100)]
        let result = try #require(ImagePreviewPanel.menuWindowBounds(frames: frames, menuLevel: 100))
        #expect(result == 100...400)
    }

    /// 複数フレームの最大右端と最小左端を検証
    @Test("複数フレームの境界計算")
    func menuWindowBoundsMultipleFrames() throws {
        let frames = [
            NSRect(x: 50, y: 0, width: 200, height: 100),   // minX=50, maxX=250
            NSRect(x: 100, y: 0, width: 400, height: 100),  // minX=100, maxX=500
            NSRect(x: 30, y: 0, width: 100, height: 100),   // minX=30, maxX=130
        ]
        let result = try #require(ImagePreviewPanel.menuWindowBounds(frames: frames.lazy.map { (frame: $0, level: 100) }, menuLevel: 100))
        #expect(result == 30...500)
    }

    /// 重複するフレームの境界計算を検証
    @Test("重複するフレームの境界計算")
    func menuWindowBoundsOverlappingFrames() throws {
        let frames = [
            NSRect(x: 100, y: 0, width: 200, height: 100),  // minX=100, maxX=300
            NSRect(x: 100, y: 0, width: 200, height: 100),  // 同一フレーム
        ]
        let result = try #require(ImagePreviewPanel.menuWindowBounds(frames: frames.lazy.map { (frame: $0, level: 100) }, menuLevel: 100))
        #expect(result == 100...300)
    }

}

extension ImagePreviewPanelTests {
    @Test @MainActor func previewFollowsMenuHighlightAndReleasesImageOnClose() throws {
        let delegate = AppDelegate()
        let menu = try #require(delegate.buildNewWindowMenuItem().submenu)
        let item = try #require(menu.items.first { $0.action == #selector(AppDelegate.addNewWindowFromMenu) })
        let preview = ImagePreviewPanel.shared
        defer { preview.hide() }
        delegate.menu(menu, willHighlight: item)
        try #require(preview.isVisible)
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let panel = try #require(NSApp.windows.first { $0.isVisible && $0.level.rawValue == level + 1 && $0.ignoresMouseEvents })
        let view = try #require(panel.contentView?.subviews.compactMap { $0 as? NSImageView }.first)
        let image = try #require(view.image)
        let frames = ImagePreviewPanel.calculatePanelFrames(imageSize: image.size)
        #expect(view.frame == frames.imageFrame)
        #expect(panel.frame.size == frames.panelSize)
        delegate.menu(menu, willHighlight: nil)
        #expect(!preview.isVisible)
        #expect(view.image == nil)

        let popup = NSPanel(contentRect: CGRect(x: 50, y: 50, width: 170, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        popup.level = NSWindow.Level(rawValue: level)
        popup.orderFront(nil)
        defer { popup.orderOut(nil) }
        let window = ImageWindow(image: image)
        defer { window.dismiss() }
        let context = try #require(window.imageView.menu)
        window.menuNeedsUpdate(context)
        let add = try #require(context.item(withMenuTag: .addNewWindowSubmenu)?.submenu)
        window.updateContextSubmenu(add)
        let defaultItem = try #require(add.items.first { $0.action == #selector(ImageWindow.addNewWindow) })
        window.menu(add, willHighlight: defaultItem)
        #expect(panel.isVisible && view.image != nil)
        let missing = NSMenuItem(title: "", action: #selector(ImageWindow.addNewWindowWithImage(_:)), keyEquivalent: "")
        missing.representedObject = UUID().uuidString + ".png"
        window.menu(add, willHighlight: missing)
        #expect(!panel.isVisible && view.image == nil)
        window.menu(add, willHighlight: defaultItem)
        window.menuDidClose(add)
        #expect(!panel.isVisible && view.image == nil)
    }
}
