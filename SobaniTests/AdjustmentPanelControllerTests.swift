import AppKit
import Foundation
import Testing
@testable import Sobani

@Suite @MainActor struct AdjustmentPanelControllerTests {

    @Test func editsKeepThePanelInSyncWithTheUnrotatedImage() throws {
        let window = ImageWindow(image: NSImage(size: CGSize(width: 200, height: 100)))
        defer { window.dismiss() }
        window.showAdjustmentPanel()
        let panel = try #require(window.adjustmentPanelController)
        let xField = try #require(panel.xField)
        let yField = try #require(panel.yField)
        let width = try #require(panel.wField)
        let height = try #require(panel.hField)
        let screen = try #require(panel.currentScreen)
        window.rotationPanel(panel, didChangeAngle: -90)
        #expect(window.imageView.rotationAngle == 270)

        xField.stringValue = "100"
        panel.xFieldChanged(xField)
        yField.stringValue = "120"
        panel.yFieldChanged(yField)
        let origin = CGPoint(x: screen.frame.minX + 100, y: screen.frame.minY + 120)
        #expect(window.imageFrameInScreen.origin == origin)
        width.stringValue = "400"
        panel.wFieldChanged(width)
        #expect(height.stringValue == "200")
        #expect(panel.currentPosition == window.imageFrameInScreen.origin)
        height.stringValue = "150"
        panel.hFieldChanged(height)
        #expect(window.imageFrameInScreen.size == CGSize(width: 300, height: 150))
        #expect(width.stringValue == "300")
        width.stringValue = "-1"
        panel.wFieldChanged(width)
        height.stringValue = "nan"
        panel.hFieldChanged(height)
        #expect(width.stringValue == "300" && height.stringValue == "150")

        panel.resetPositionAndSize()
        #expect(window.imageView.rotationAngle == 270)
        #expect(panel.currentPosition == window.imageFrameInScreen.origin)
        #expect(panel.currentSize == window.imageFrameInScreen.size)
        window.rotationPanel(panel, didChangeAngle: 0)
        #expect(window.imageView.rotationAngle == 0)
        window.hideThisWindow()
        #expect(!panel.isVisible)
        #expect(window.adjustmentPanelController == nil)
        #expect(window.imageView.scrollRotationHandler == nil)
    }

    @Test func positionInputReformatsEvenWhenWindowDoesNotMove() throws {
        let controller = AdjustmentPanelController()
        let screen = try #require(NSScreen.main)
        controller.currentScreen = screen
        let field = NSTextField(string: "100.2")
        controller.xField = field
        controller.xFieldChanged(field)
        #expect(field.stringValue == "100")
    }

    @Test func dialogsStayAboveFloatingTools() {
        let levels = [
            SobaniWindowLevel.image, SobaniWindowLevel.management, SobaniWindowLevel.editor,
            SobaniWindowLevel.menu, SobaniWindowLevel.dialog
        ]
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $0.rawValue < $1.rawValue })
    }

    // MARK: - formatAngle Tests

    /// 整数値の角度はフォーマットされることを検証
    @Test func formatAngle_integerValue() {
        #expect(AdjustmentPanelController.formatAngle(90) == "90")
    }

    /// tolerance 近傍の角度は整数としてフォーマットされることを検証
    @Test func formatAngle_nearInteger() {
        #expect(AdjustmentPanelController.formatAngle(45.0000001) == "45")
    }

    /// 小数を含む角度は小数点1桁でフォーマットされることを検証
    @Test func formatAngle_decimalValue() {
        #expect(AdjustmentPanelController.formatAngle(45.3) == "45.3")
    }

    /// 0度のフォーマットを検証
    @Test func formatAngle_zero() {
        #expect(AdjustmentPanelController.formatAngle(0) == "0")
    }

    /// 360度のフォーマットを検証
    @Test func formatAngle_fullCircle() {
        #expect(AdjustmentPanelController.formatAngle(360) == "360")
    }

    /// 負のゼロ・非有限値が "-0" やクラッシュにならないことを検証
    @Test func formatAngle_negativeZeroAndNonFinite() {
        #expect(AdjustmentPanelController.formatAngle(-0.001) == "0")
        #expect(AdjustmentPanelController.formatAngle(-0.04) == "0")
        #expect(AdjustmentPanelController.formatAngle(.nan) == "0")
        #expect(AdjustmentPanelController.formatAngle(.infinity) == "0")
    }

    // MARK: - globalToMonitorRelative Tests

    /// プライマリモニター（原点 0,0）での座標変換を検証
    @Test func globalToMonitorRelative_primaryMonitor() {
        let result = AdjustmentPanelController.globalToMonitorRelative(
            CGPoint(x: 100, y: 200), screenOrigin: CGPoint(x: 0, y: 0)
        )
        #expect(abs(result.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    /// セカンダリモニター（正オフセット）での座標変換を検証
    @Test func globalToMonitorRelative_secondaryMonitor() {
        let result = AdjustmentPanelController.globalToMonitorRelative(
            CGPoint(x: 1920 + 100, y: 200), screenOrigin: CGPoint(x: 1920, y: 0)
        )
        #expect(abs(result.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    /// 負オフセットのモニターでの座標変換を検証
    @Test func globalToMonitorRelative_negativeOffset() {
        let result = AdjustmentPanelController.globalToMonitorRelative(
            CGPoint(x: -1820, y: 100), screenOrigin: CGPoint(x: -1920, y: 0)
        )
        #expect(abs(result.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 100) < AppConstants.floatingPointTolerance)
    }

    // MARK: - monitorRelativeToGlobal Tests

    /// プライマリモニターでのグローバル座標への変換を検証
    @Test func monitorRelativeToGlobal_primaryMonitor() {
        let result = AdjustmentPanelController.monitorRelativeToGlobal(
            CGPoint(x: 100, y: 200), screenOrigin: CGPoint(x: 0, y: 0)
        )
        #expect(abs(result.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    /// セカンダリモニターでのグローバル座標への変換を検証
    @Test func monitorRelativeToGlobal_secondaryMonitor() {
        let result = AdjustmentPanelController.monitorRelativeToGlobal(
            CGPoint(x: 100, y: 200), screenOrigin: CGPoint(x: 1920, y: 0)
        )
        #expect(abs(result.x - 2020) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    // MARK: - Coordinate Conversion Round Trip

    /// グローバル→モニター相対→グローバルのラウンドトリップを検証
    @Test func coordinateConversion_roundTrip() {
        let original = CGPoint(x: 2500, y: 300)
        let screenOrigin = CGPoint(x: 1920, y: -200)
        let relative = AdjustmentPanelController.globalToMonitorRelative(
            original, screenOrigin: screenOrigin
        )
        let restored = AdjustmentPanelController.monitorRelativeToGlobal(
            relative, screenOrigin: screenOrigin
        )
        #expect(abs(restored.x - original.x) < AppConstants.floatingPointTolerance)
        #expect(abs(restored.y - original.y) < AppConstants.floatingPointTolerance)
    }

    // MARK: - clampedSize Tests

    /// 正常な幅入力でアスペクト比を維持したサイズを返すことを検証
    @Test func clampedSize_normalWidth() throws {
        let result = try #require(
            AdjustmentPanelController.clampedSize(newValue: 400, aspectRatio: 2.0, isWidth: true)
        )
        #expect(abs(result.width - 400) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 200) < AppConstants.floatingPointTolerance)
    }

    /// 正常な高さ入力でアスペクト比を維持したサイズを返すことを検証
    @Test func clampedSize_normalHeight() throws {
        let result = try #require(
            AdjustmentPanelController.clampedSize(newValue: 200, aspectRatio: 2.0, isWidth: false)
        )
        #expect(abs(result.width - 400) < AppConstants.floatingPointTolerance)
        #expect(abs(result.height - 200) < AppConstants.floatingPointTolerance)
    }

    /// 最小サイズ以下の入力がクランプされることを検証
    @Test func clampedSize_clampToMinimum() throws {
        let result = try #require(
            AdjustmentPanelController.clampedSize(newValue: 10, aspectRatio: 1.0, isWidth: false)
        )
        #expect(
            abs(result.height - AppConstants.minImageHeight) < AppConstants.floatingPointTolerance
        )
    }

    /// 最大サイズ以上の入力がクランプされることを検証
    @Test func clampedSize_clampToMaximum() throws {
        let result = try #require(
            AdjustmentPanelController.clampedSize(newValue: 10000, aspectRatio: 1.0, isWidth: false)
        )
        #expect(
            abs(result.height - AppConstants.maxImageHeight) < AppConstants.floatingPointTolerance
        )
    }

    /// 0の入力で nil を返すことを検証
    @Test func clampedSize_zeroValue() {
        let result = AdjustmentPanelController.clampedSize(
            newValue: 0, aspectRatio: 1.0, isWidth: true
        )
        #expect(result == nil)
    }

    /// 負の入力で nil を返すことを検証
    @Test func clampedSize_negativeValue() {
        let result = AdjustmentPanelController.clampedSize(
            newValue: -100, aspectRatio: 1.0, isWidth: true
        )
        #expect(result == nil)
    }

    /// 無効なアスペクト比で nil を返すことを検証
    @Test func clampedSize_invalidAspectRatio() {
        let result = AdjustmentPanelController.clampedSize(
            newValue: 400, aspectRatio: 0, isWidth: true
        )
        #expect(result == nil)
    }

    // MARK: - generateMonitorPopupTitles Tests

    /// 空配列で空配列を返すことを検証
    @Test func generateMonitorPopupTitles_empty() {
        let result = AdjustmentPanelController.generateMonitorPopupTitles(screenSizes: [])
        #expect(result.isEmpty)
    }

    /// 1画面で正しいタイトルを生成することを検証
    @Test func generateMonitorPopupTitles_singleScreen() {
        let result = AdjustmentPanelController.generateMonitorPopupTitles(
            screenSizes: [(width: 1920, height: 1080)]
        )
        #expect(result == ["1: 1920×1080"])
    }

    /// 複数画面で正しいインデックスとサイズのタイトルを生成することを検証
    @Test func generateMonitorPopupTitles_multipleScreens() {
        let result = AdjustmentPanelController.generateMonitorPopupTitles(
            screenSizes: [(width: 1920, height: 1080), (width: 2560, height: 1440)]
        )
        #expect(result == ["1: 1920×1080", "2: 2560×1440"])
    }

    // MARK: - formatResolutionLabel Tests

    /// 一般的な解像度のフォーマットを検証
    @Test func formatResolutionLabel_commonResolution() {
        let result = AdjustmentPanelController.formatResolutionLabel(width: 1920, height: 1080)
        #expect(result == "1920×1080")
    }

    /// 大きな数値の解像度のフォーマットを検証
    @Test func formatResolutionLabel_largeResolution() {
        let result = AdjustmentPanelController.formatResolutionLabel(width: 5120, height: 2880)
        #expect(result == "5120×2880")
    }

    // MARK: - updatedRelativePosition Tests

    /// isXField=true で x が更新されることを検証
    @Test func updatedRelativePosition_updateX() {
        let current = CGPoint(x: 100, y: 200)
        let result = AdjustmentPanelController.updatedRelativePosition(
            newAxisValue: 300, currentRelative: current, isXField: true
        )
        #expect(abs(result.x - 300) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 200) < AppConstants.floatingPointTolerance)
    }

    /// isXField=false で y が更新されることを検証
    @Test func updatedRelativePosition_updateY() {
        let current = CGPoint(x: 100, y: 200)
        let result = AdjustmentPanelController.updatedRelativePosition(
            newAxisValue: 500, currentRelative: current, isXField: false
        )
        #expect(abs(result.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - 500) < AppConstants.floatingPointTolerance)
    }

    /// isXField=true で y 軸が変更されないことを検証
    @Test func updatedRelativePosition_xFieldPreservesY() {
        let current = CGPoint(x: 50, y: 75)
        let result = AdjustmentPanelController.updatedRelativePosition(
            newAxisValue: 999, currentRelative: current, isXField: true
        )
        #expect(abs(result.y - 75) < AppConstants.floatingPointTolerance)
    }

    /// isXField=false で x 軸が変更されないことを検証
    @Test func updatedRelativePosition_yFieldPreservesX() {
        let current = CGPoint(x: 50, y: 75)
        let result = AdjustmentPanelController.updatedRelativePosition(
            newAxisValue: 999, currentRelative: current, isXField: false
        )
        #expect(abs(result.x - 50) < AppConstants.floatingPointTolerance)
    }

    // MARK: - AdjustmentPanelState Tests

    /// AdjustmentPanelState の初期化を検証
    @Test func adjustmentPanelState_initialization() {
        let state = AdjustmentPanelState(
            angle: 45,
            position: CGPoint(x: 100, y: 200),
            size: CGSize(width: 300, height: 400),
            aspectRatio: 0.75
        )
        #expect(abs(state.angle - 45) < AppConstants.floatingPointTolerance)
        #expect(abs(state.position.x - 100) < AppConstants.floatingPointTolerance)
        #expect(abs(state.position.y - 200) < AppConstants.floatingPointTolerance)
        #expect(abs(state.size.width - 300) < AppConstants.floatingPointTolerance)
        #expect(abs(state.size.height - 400) < AppConstants.floatingPointTolerance)
        #expect(abs(state.aspectRatio - 0.75) < AppConstants.floatingPointTolerance)
    }
}

extension AdjustmentPanelControllerTests {
    @Test func dialAndAngleFieldStayInSyncAndIgnoreEventsAfterClose() throws {
        let window = ImageWindow(image: NSImage(size: CGSize(width: 200, height: 100)))
        defer { window.dismiss() }
        window.showAdjustmentPanel()
        let controller = try #require(window.adjustmentPanelController)
        let panel = try #require(controller.xField?.window)
        let controls = try #require(panel.contentView?.subviews)
        let dial = try #require(controls.compactMap { $0 as? RotationDialView }.first)
        let field = try #require(controls.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        let reset = try #require(controls.compactMap { $0 as? NSButton }.first {
            $0.title == L("adjust.reset") && $0.action != #selector(AdjustmentPanelController.resetPositionAndSize)
        })
        let action = try #require(field.action)
        for input in ["-90", "630", "nan"] {
            field.stringValue = input
            try #require(NSApp.sendAction(action, to: field.target, from: field))
            #expect(field.stringValue == "270")
            #expect(dial.angle == 270)
            #expect(window.imageView.rotationAngle == 270)
        }
        field.stringValue = "編集中"
        controller.updateAngle(270)
        #expect(field.stringValue == "編集中")
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0))
        dial.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        #expect(dial.angle != 270)
        #expect(window.imageView.rotationAngle == dial.angle)
        #expect(field.stringValue == AdjustmentPanelController.formatAngle(dial.angle))
        reset.performClick(nil)
        #expect(field.stringValue == "0" && dial.angle == 0)
        #expect(window.imageView.rotationAngle == 0)
        panel.close()
        #expect(window.adjustmentPanelController == nil)
        dial.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        #expect(window.imageView.rotationAngle == 0)
    }

    @Test func monitorChangesRebuildChoicesAndInvalidCoordinatesRevert() throws {
        let window = ImageWindow(image: NSImage(size: CGSize(width: 100, height: 100)))
        defer { window.dismiss() }
        window.showAdjustmentPanel()
        let controller = try #require(window.adjustmentPanelController)
        let popup = try #require(controller.monitorPopup)
        let xField = try #require(controller.xField)
        let previous = xField.stringValue
        xField.stringValue = "NaN"
        controller.xFieldChanged(xField)
        #expect(xField.stringValue == previous)
        controller.currentScreen = nil
        controller.updateResolutionLabel()
        #expect(controller.resolutionLabel?.stringValue.isEmpty == true)
        popup.removeAllItems()
        controller.updatePosition(of: window)
        #expect(popup.numberOfItems == NSScreen.screens.count)
        popup.removeAllItems()
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        try #require(popup.numberOfItems == NSScreen.screens.count && popup.numberOfItems > 0)
        popup.selectItem(at: popup.numberOfItems - 1)
        let screen = try #require(popup.selectedItem?.representedObject as? NSScreen)
        controller.monitorPopupChanged(popup)
        #expect(controller.currentScreen == screen)
        #expect(screen.visibleFrame.intersects(window.window.frame))
        #expect(controller.currentPosition == window.imageFrameInScreen.origin)
    }
}
