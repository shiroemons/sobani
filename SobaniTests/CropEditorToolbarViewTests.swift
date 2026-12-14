import AppKit
import Testing
@testable import Sobani

@Suite("CropEditorToolbarView Tests")
struct CropEditorToolbarViewTests {

    @MainActor @Test(arguments: [true, false])
    func sliderAndCanvasScrollAreSeparateUndoSteps(sliderFirst: Bool) throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: true)
        let editor = CropEditorPanelController()
        editor.show(image: image, near: window)
        defer { editor.close() }
        let canvas = try #require(editor.canvasView)
        let toolbar = try #require(editor.toolbarView)
        toolbar.setMode(.correction)
        let slider = try #require(toolbar.subviews.compactMap { $0 as? StraightenSliderView }.first)
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: scroll))
        let first: NSView = sliderFirst ? slider : canvas
        let second: NSView = sliderFirst ? canvas : slider
        first.scrollWheel(with: event)
        let firstEdit = editor.currentCropRect
        second.scrollWheel(with: event)
        let combined = editor.currentCropRect
        #expect(!firstEdit.isEffectivelyEqual(to: .full))
        #expect(!combined.isEffectivelyEqual(to: firstEdit))
        editor.undoTapped()
        #expect(editor.currentCropRect.isEffectivelyEqual(to: firstEdit))
        editor.undoTapped()
        #expect(editor.currentCropRect.isEffectivelyEqual(to: .full))
        editor.redoTapped()
        editor.redoTapped()
        #expect(editor.currentCropRect.isEffectivelyEqual(to: combined))
    }

    @MainActor @Test func smallestSavedCropKeepsBothOffsets() throws {
        let canvas = CropEditorCanvasView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 10_000, height: 100))
        let crop = CropRect(x: 0.1, y: 0.15, width: 0.0001, height: 0.5)
        canvas.initializeFromCropRect(crop)
        #expect(canvas.computeFinalCropRect().isEffectivelyEqual(to: crop))
    }

    // MARK: - resolveModeSwitchAngle Tests

    @Test("同じモードを選択するとリセットされる")
    func resolveModeSwitchAngleSameMode() {
        let angles: [StraightenMode: CGFloat] = [
            .straighten: 15.0, .verticalPerspective: 0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.resolveModeSwitchAngle(
            targetMode: .straighten, currentMode: .straighten, modeAngles: angles
        )
        #expect(result.shouldReset)
        #expect(abs(result.newAngle) < AppConstants.floatingPointTolerance)
    }

    @Test("異なるモードに切替時、そのモードの角度を返す")
    func resolveModeSwitchAngleDifferentMode() {
        let angles: [StraightenMode: CGFloat] = [
            .straighten: 0, .verticalPerspective: 10.0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.resolveModeSwitchAngle(
            targetMode: .verticalPerspective, currentMode: .straighten, modeAngles: angles
        )
        #expect(!result.shouldReset)
        #expect(abs(result.newAngle - 10.0) < AppConstants.floatingPointTolerance)
    }

    @Test("存在しないモードの角度はデフォルト0")
    func resolveModeSwitchAngleEmptyAngles() {
        let angles: [StraightenMode: CGFloat] = [:]
        let result = CropEditorToolbarView.resolveModeSwitchAngle(
            targetMode: .horizontalPerspective, currentMode: .straighten, modeAngles: angles
        )
        #expect(!result.shouldReset)
        #expect(abs(result.newAngle) < AppConstants.floatingPointTolerance)
    }

    // MARK: - buildSyncedAngles Tests

    @Test("全モードの角度が正しく設定される")
    func buildSyncedAnglesBasic() {
        let angles = CropEditorToolbarView.buildSyncedAngles(
            straighten: 5.0, verticalPerspective: 10.0, horizontalPerspective: -3.0
        )
        #expect(abs(angles[.straighten, default: 0] - 5.0) < AppConstants.floatingPointTolerance)
        #expect(abs(angles[.verticalPerspective, default: 0] - 10.0) < AppConstants.floatingPointTolerance)
        #expect(abs(angles[.horizontalPerspective, default: 0] - (-3.0)) < AppConstants.floatingPointTolerance)
    }

    @Test("ゼロ値で同期")
    func buildSyncedAnglesAllZero() {
        let angles = CropEditorToolbarView.buildSyncedAngles(
            straighten: 0, verticalPerspective: 0, horizontalPerspective: 0
        )
        for mode in StraightenMode.allCases {
            #expect(abs(angles[mode, default: 0]) < AppConstants.floatingPointTolerance)
        }
    }

    // MARK: - anglesAfterReset Tests

    @Test("指定モードのみリセットされる")
    func anglesAfterResetSpecificMode() {
        let initial: [StraightenMode: CGFloat] = [
            .straighten: 15.0, .verticalPerspective: 10.0, .horizontalPerspective: 5.0
        ]
        let result = CropEditorToolbarView.anglesAfterReset(initial, resettingMode: .straighten)
        #expect(abs(result[.straighten, default: 0]) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.verticalPerspective, default: 0] - 10.0) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.horizontalPerspective, default: 0] - 5.0) < AppConstants.floatingPointTolerance)
    }

    @Test("他のモードは影響を受けない")
    func anglesAfterResetOtherModesUnchanged() {
        let initial: [StraightenMode: CGFloat] = [
            .straighten: 0, .verticalPerspective: 20.0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.anglesAfterReset(
            initial, resettingMode: .verticalPerspective
        )
        #expect(abs(result[.verticalPerspective, default: 0]) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.straighten, default: 0]) < AppConstants.floatingPointTolerance)
    }

    // MARK: - anglesAfterFullReset Tests

    @Test("全モードがゼロにリセットされる")
    func anglesAfterFullResetAllZero() {
        let result = CropEditorToolbarView.anglesAfterFullReset()
        for mode in StraightenMode.allCases {
            #expect(abs(result[mode, default: 0]) < AppConstants.floatingPointTolerance)
        }
    }

    @Test("全モードが含まれる")
    func anglesAfterFullResetContainsAllModes() {
        let result = CropEditorToolbarView.anglesAfterFullReset()
        #expect(result.count == StraightenMode.allCases.count)
    }

    // MARK: - anglesAfterSliderChange Tests

    @Test("現在のモードの角度のみ更新される")
    func anglesAfterSliderChangeUpdatesCurrentMode() {
        let initial: [StraightenMode: CGFloat] = [
            .straighten: 0, .verticalPerspective: 0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.anglesAfterSliderChange(
            initial, currentMode: .straighten, newAngle: 12.5
        )
        #expect(abs(result[.straighten, default: 0] - 12.5) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.verticalPerspective, default: 0]) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.horizontalPerspective, default: 0]) < AppConstants.floatingPointTolerance)
    }

    @Test("負の角度も正しく設定される")
    func anglesAfterSliderChangeNegativeAngle() {
        let initial: [StraightenMode: CGFloat] = [
            .straighten: 0, .verticalPerspective: 5.0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.anglesAfterSliderChange(
            initial, currentMode: .verticalPerspective, newAngle: -7.5
        )
        #expect(abs(result[.verticalPerspective, default: 0] - (-7.5)) < AppConstants.floatingPointTolerance)
        #expect(abs(result[.straighten, default: 0]) < AppConstants.floatingPointTolerance)
    }

    @Test("既存の角度を上書きする")
    func anglesAfterSliderChangeOverwritesExisting() {
        let initial: [StraightenMode: CGFloat] = [
            .straighten: 10.0, .verticalPerspective: 0, .horizontalPerspective: 0
        ]
        let result = CropEditorToolbarView.anglesAfterSliderChange(
            initial, currentMode: .straighten, newAngle: 20.0
        )
        #expect(abs(result[.straighten, default: 0] - 20.0) < AppConstants.floatingPointTolerance)
    }

    // MARK: - StraightenMode Properties Tests

    @Test("各モードのシンボル名が正しい")
    func straightenModeSymbolNames() {
        #expect(StraightenMode.straighten.symbolName == "circle.and.line.horizontal")
        #expect(StraightenMode.verticalPerspective.symbolName == "trapezoid.and.line.vertical")
        #expect(StraightenMode.horizontalPerspective.symbolName == "trapezoid.and.line.horizontal")
    }

    @Test("各モードのローカリゼーションキーが正しい")
    func straightenModeLocalizationKeys() {
        #expect(StraightenMode.straighten.localizationKey == "crop_editor.straighten")
        #expect(StraightenMode.verticalPerspective.localizationKey == "crop_editor.vertical_perspective")
        #expect(
            StraightenMode.horizontalPerspective.localizationKey
                == "crop_editor.horizontal_perspective"
        )
    }

    @Test("全モードが3つ存在する")
    func straightenModeAllCasesCount() {
        #expect(StraightenMode.allCases.count == 3)
    }
}

@Suite("クロップ編集の描画とマウス入力")
@MainActor
struct CropEditorInteractionTests {
    private let frame = NSRect(x: 0, y: 0, width: 200, height: 200)

    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width), pixelsHigh: Int(frame.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(view.bounds)
        view.draw(view.bounds)
        return bitmap
    }

    private func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    @Test("クロップ枠の形状に応じて画像の外側だけを暗くする", arguments: CropShape.allCases)
    func canvasOverlay(shape: CropShape) throws {
        let canvas = CropEditorCanvasView(frame: frame)
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        canvas.initializeFromCropRect(CropRect(
            x: 0.25, y: 0.25, width: 0.5, height: 0.5, shape: shape, cornerRadii: .uniform(1)
        ))
        let bitmap = try render(canvas)
        let center = try #require(bitmap.colorAt(x: 100, y: 100)).redComponent
        let outside = try #require(bitmap.colorAt(x: 8, y: 80)).redComponent
        let corner = try #require(bitmap.colorAt(x: 30, y: 30)).redComponent
        #expect(center > 0.9)
        #expect(outside > 0)
        #expect(outside < center - 0.2)
        #expect(abs(corner - (shape == .rectangle ? center : outside)) < 0.05)
    }

    @Test("傾き補正のドラッグで目盛りが動いても中央の指標は固定される")
    func straightenRulerTracksDrag() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        var edits: [CGFloat] = []
        ruler.onDragEnded = { [weak ruler] in
            if let ruler { edits.append(ruler.angle) }
        }
        let before = try render(ruler)
        let end = 100 - 5 * AppConstants.cropEditorRulerTickSpacing
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: end, y: 100, in: window))
        let after = try render(ruler)
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: end, y: 100, in: window))
        #expect(edits == [5])
        #expect(!ruler.isInteracting)
        // 下の目盛りがフェード中でも、黄色の指標は中央にある。
        for bitmap in [before, after] {
            let indicator = try #require(bitmap.colorAt(x: 100, y: 94))
            #expect(indicator.alphaComponent > 0.7)
            #expect(indicator.redComponent - indicator.blueComponent > 0.5)
            #expect(indicator.greenComponent - indicator.blueComponent > 0.4)
            #expect(try #require(bitmap.colorAt(x: 103, y: 94)).alphaComponent == 0)
        }
    }

    @Test("回転ダイヤルの針は角度の更新で時計回りに移動する")
    func dialIndicator() throws {
        let dial = RotationDialView(frame: frame)
        let initial = try render(dial)
        dial.angle = 90
        let rotated = try render(dial)
        #expect(try #require(initial.colorAt(x: 125, y: 100)).alphaComponent == 0)
        #expect(try #require(rotated.colorAt(x: 125, y: 100)).alphaComponent > 0.8)
    }

    @Test("中心のクリックを無視し、ドラッグ角を5度刻みに吸着して一周させる")
    func dialDragWrapsOnce() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let dial = RotationDialView(frame: frame)
        window.contentView = dial
        var changes: [CGFloat] = []
        dial.onAngleChanged = { changes.append($0) }
        dial.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window))
        for positionX: CGFloat in [94, 93, 99, 101] {
            dial.mouseDragged(with: try mouse(.leftMouseDragged, x: positionX, y: 175, in: window))
        }
        dial.mouseUp(with: try mouse(.leftMouseUp, x: 101, y: 175, in: window))
        dial.mouseDragged(with: try mouse(.leftMouseDragged, x: 175, y: 100, in: window))
        #expect(changes == [355, 0])
        #expect(dial.angle == 0)
    }

    @Test("キャンバスをドラッグすると表示距離に応じてクロップ位置を一度確定する")
    func panCommitsOnMouseUp() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        var commits: [CropRect] = []
        canvas.onCropRectChanged = { commits.append($0) }
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 140, y: 80, in: window))
        #expect(commits.isEmpty)
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 140, y: 80, in: window))
        let expected = CropRect(x: -0.25, y: 0.125, width: 1, height: 1)
        #expect(commits == [expected])
        #expect(canvas.computeFinalCropRect() == expected)
    }
}
