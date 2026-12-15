import Cocoa

@MainActor
final class ImagePreviewPanel {
    static let shared = ImagePreviewPanel()
    private let panel: NSPanel
    private let imageView: NSImageView
    /// 画像の周囲の余白
    nonisolated static let padding: CGFloat = 8
    private static let cornerRadius: CGFloat = 8

    private static let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Self.menuLevel + 1)
        panel.configureForFloating()
        panel.isMovable = false
        panel.ignoresMouseEvents = true

        let contentView = NSView()
        contentView.wantsLayer = true
        contentView.layer?.cornerRadius = Self.cornerRadius
        contentView.layer?.masksToBounds = true
        panel.contentView = contentView

        imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.wantsLayer = true
        contentView.addSubview(imageView)
    }

    /// 表示中のメニューの横（入らなければ反対側）に画像のプレビューを出す。
    private func show(image: NSImage, placement: Placement) {
        let (panelSize, imageFrame) = Self.calculatePanelFrames(imageSize: image.size)

        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            panel.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        imageView.image = image
        imageView.frame = imageFrame

        panel.setFrame(
            NSRect(origin: placement.origin(for: panelSize), size: panelSize),
            display: true
        )
        panel.orderFront(nil)
    }

    func hide() {
        panel.orderOut(nil)
        imageView.image = nil
    }

    var isVisible: Bool {
        return panel.isVisible
    }

    // MARK: - Testable Static Methods

    /// 画像サイズを最大寸法に収まるようスケーリング
    nonisolated static func scaledSize(
        for imageSize: NSSize,
        maxDimension: CGFloat = AppConstants.previewMaxDimension) -> NSSize {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return NSSize(width: maxDimension, height: maxDimension)
        }
        let scale = GeometryUtils.downscaleFactor(for: imageSize, maxDimension: maxDimension)
        guard scale < 1 else { return imageSize }
        return NSSize(
            width: max(1, round(imageSize.width * scale)),
            height: max(1, round(imageSize.height * scale))
        )
    }

    /// プレビューパネルの表示位置を計算
    nonisolated static func calculatePanelPosition(
        menuX: ClosedRange<CGFloat>, mouseY: CGFloat, panelSize: NSSize, visibleFrame: NSRect?,
        gap: CGFloat = AppConstants.previewGap
    ) -> NSPoint {
        guard mouseY.isFinite else { return visibleFrame?.origin ?? .zero }
        var origin = NSPoint(x: menuX.upperBound + gap, y: mouseY - panelSize.height / 2)
        guard let visibleFrame else { return origin }
        if origin.x + panelSize.width > visibleFrame.maxX {
            origin.x = menuX.lowerBound - panelSize.width - gap
        }
        // メニューが別の画面にある場合、左右どちらに置いても表示領域から外れ得る。
        return ScreenRestorationUtils.clampOrigin(origin, windowSize: panelSize, to: visibleFrame)
    }

    /// フォールバック位置を計算
    nonisolated static func fallbackPosition(
        mouseLocation: NSPoint,
        panelSize: NSSize,
        visibleFrame: NSRect? = nil,
        offset: CGFloat = AppConstants.previewFallbackMouseOffset
    ) -> NSPoint {
        guard mouseLocation.x.isFinite, mouseLocation.y.isFinite else { return visibleFrame?.origin ?? .zero }
        return calculatePanelPosition(
            menuX: mouseLocation.x...mouseLocation.x, mouseY: mouseLocation.y,
            panelSize: panelSize, visibleFrame: visibleFrame, gap: offset
        )
    }

    /// 画像サイズからパネルサイズと画像フレームを計算
    nonisolated static func calculatePanelFrames(
        imageSize: NSSize,
        maxDimension: CGFloat = AppConstants.previewMaxDimension,
        padding: CGFloat = padding
    ) -> (panelSize: NSSize, imageFrame: NSRect) {
        let previewSize = scaledSize(for: imageSize, maxDimension: maxDimension)
        let panelSize = NSSize(
            width: previewSize.width + padding * 2,
            height: previewSize.height + padding * 2
        )
        let imageFrame = NSRect(
            x: padding,
            y: padding,
            width: previewSize.width,
            height: previewSize.height
        )
        return (panelSize, imageFrame)
    }

    nonisolated static func menuWindowBounds(
        frames: some Sequence<(frame: NSRect, level: Int)>,
        menuLevel: Int,
        minWidth: CGFloat = AppConstants.menuWindowMinWidth
    ) -> ClosedRange<CGFloat>? {
        var bounds = NSRect.null
        for (frame, level) in frames where level >= menuLevel && frame.width > minWidth {
            guard frame.minX.isFinite, frame.maxX.isFinite else { continue }
            bounds = bounds.union(frame)
        }
        guard !bounds.isNull else { return nil }
        return bounds.minX...bounds.maxX
    }

    // サムネイルの解像度とパネルの位置を同じ画面から決める。
    @MainActor struct Placement {
        let mouseLocation: NSPoint
        let menuX: ClosedRange<CGFloat>?
        let screen: NSScreen?

        init(
            mouseLocation: NSPoint, menuX: ClosedRange<CGFloat>?,
            screens: [NSScreen] = NSScreen.screens, main: @autoclosure () -> NSScreen? = NSScreen.main
        ) {
            self.mouseLocation = mouseLocation
            self.menuX = menuX
            screen = NSScreen.screen(containingPoint: mouseLocation, in: screens)
                ?? menuX.flatMap { NSScreen.screen(containingPoint: NSPoint(x: $0.lowerBound, y: mouseLocation.y), in: screens) }
                ?? main()
        }

        var maxPixels: CGFloat { AppConstants.previewMaxDimension * (screen?.backingScaleFactor ?? 2) }

        func origin(for size: NSSize) -> NSPoint {
            guard let menuX else {
                return fallbackPosition(mouseLocation: mouseLocation, panelSize: size, visibleFrame: screen?.visibleFrame)
            }
            return calculatePanelPosition(menuX: menuX, mouseY: mouseLocation.y, panelSize: size, visibleFrame: screen?.visibleFrame)
        }
    }

    private func currentPlacement() -> Placement {
        let visibleWindows = NSApp.windows.lazy.filter { [panel] in $0 !== panel && $0.isVisible }
        let bounds = Self.menuWindowBounds(
            frames: visibleWindows.map { (frame: $0.frame, level: $0.level.rawValue) },
            menuLevel: Self.menuLevel
        )
        return Placement(mouseLocation: NSEvent.mouseLocation, menuX: bounds)
    }
}

// MARK: - Shared Preview Helper

extension ImagePreviewPanel {
    /// メニュー項目に応じてプレビューを表示または
    /// 非表示にする共通ヘルパー。
    ///
    /// - Parameters:
    ///   - item: ハイライトされたメニュー項目（nilの場合は非表示）
    ///   - registeredImageActions: 登録済み画像名をプレビューするセレクター群
    ///   - defaultImageActions: デフォルト画像をプレビューするセレクター群
    func showPreviewIfApplicable(
        for item: NSMenuItem?,
        registeredImageActions: Set<Selector>,
        defaultImageActions: Set<Selector>,
        in manager: ImageManager = .shared
    ) {
        guard let item, let action = item.action else {
            hide()
            return
        }
        let name = registeredImageActions.contains(action) ? item.representedObject as? String : nil
        guard name != nil || defaultImageActions.contains(action) else {
            hide()
            return
        }

        let placement = currentPlacement()
        let maxPixels = placement.maxPixels
        let image = if let name {
            manager.loadRegisteredThumbnailCached(named: name, maxPixelSize: maxPixels)
        } else {
            CroppedImageHelper.defaultThumbnail(maxPixelSize: maxPixels, in: manager)
        }
        if let image {
            show(image: image, placement: placement)
        } else {
            hide()
        }
    }
}
