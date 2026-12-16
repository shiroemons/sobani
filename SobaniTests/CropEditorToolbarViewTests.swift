import AppKit
import Testing
@testable import Sobani

@Suite("CropEditorToolbarView Tests")
struct CropEditorToolbarViewTests {

    @MainActor @Test func fadingTicksUseNormalColorWhenEitherColorCannotBeBlended() throws {
        let tile = try DraggableImageViewImageReplacementTests.makeImage(width: 2, height: 2)
        let pattern = NSColor(patternImage: tile)
        let normal = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        let patternHighlight = StraightenSliderView.TickColors(primary: pattern, secondary: normal)
        #expect(patternHighlight.blended(progress: 0.5) == normal)
        let patternBase = StraightenSliderView.TickColors(primary: normal, secondary: pattern)
        #expect(patternBase.blended(progress: 0.5) === pattern)
        let colors = StraightenSliderView.TickColors(primary: .white, secondary: normal)
        let early = try #require(colors.blended(progress: 0.25).usingColorSpace(.sRGB))
        let late = try #require(colors.blended(progress: 0.75).usingColorSpace(.sRGB))
        #expect(early.redComponent < 1 && early.redComponent > late.redComponent && late.redComponent > 0)
        #expect(abs(early.blueComponent - late.blueComponent) < 0.01)
    }

    @MainActor @Test func decodedSelectorsSendOneActionPerClick() throws {
        func restored<View: NSView>(_ original: View) throws -> View {
            let data = try NSKeyedArchiver.archivedData(withRootObject: original, requiringSecureCoding: false)
            let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
            decoder.requiresSecureCoding = false
            defer { decoder.finishDecoding() }
            return try #require(decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? View)
        }

        let frame = CGRect(x: 0, y: 0, width: 600, height: 36)
        let ratios = try restored(AspectRatioSelectorView(frame: frame))
        let shapes = try restored(CropShapeSelectorView(frame: frame))
        var selectedRatios: [AspectRatioPreset] = []
        var selectedShapes: [CropShape] = []
        ratios.onPresetSelected = { selectedRatios.append($0) }
        shapes.onShapeSelected = { selectedShapes.append($0) }
        let square = ratios.descendants(of: NSButton.self).filter { $0.title == AspectRatioPreset.square.localizedName }
        let circle = shapes.descendants(of: NSButton.self).filter { $0.toolTip == L("crop_editor.shape_circle") }
        try #require(square.count == 1 && circle.count == 1)
        square[0].performClick(nil)
        circle[0].performClick(nil)
        #expect(selectedRatios == [.square])
        #expect(selectedShapes == [.circle])
    }

    @MainActor @Test func decodedToolbarCentersTheSelectedCorrectionAndBoundsItsValue() throws {
        let frame = CGRect(x: 0, y: 0, width: 600, height: 140)
        // nib のカスタムクラス指定と同様に、既存のボタンを持つビューから復元する。
        let container = NSView(frame: frame)
        container.addSubview(NSButton(frame: .zero))
        let data = try NSKeyedArchiver.archivedData(withRootObject: container, requiringSecureCoding: false)
        let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
        decoder.requiresSecureCoding = false
        decoder.setClass(CropEditorToolbarView.self, forClassName: NSStringFromClass(NSView.self))
        let toolbar = try #require(decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? CropEditorToolbarView)
        decoder.finishDecoding()
        #expect(toolbar.frame == frame)
        #expect(toolbar.subviews.compactMap { $0 as? NSButton }.count == StraightenMode.allCases.count)
        toolbar.setMode(.correction)
        toolbar.syncAngles(straighten: .nan, verticalPerspective: 1000, horizontalPerspective: -1000)
        toolbar.layoutSubtreeIfNeeded()
        let slider = try #require(toolbar.descendants(of: StraightenSliderView.self).first)
        #expect(slider.angle == 0)
        for mode in StraightenMode.allCases {
            let button = try #require(toolbar.descendants(of: NSButton.self).first { $0.toolTip == L(mode.localizationKey) })
            if mode != .straighten { button.performClick(nil) }
            toolbar.layoutSubtreeIfNeeded()
            #expect(button.frame.midX == toolbar.bounds.midX)
            #expect(button.isAccessibilitySelected())
            let value: CGFloat = switch mode {
            case .straighten: 0
            case .verticalPerspective: AppConstants.straightenMaxAngle
            case .horizontalPerspective: AppConstants.straightenMinAngle
            }
            #expect(slider.angle == value)
        }
    }

    @MainActor @Test func aspectConstraintWithoutAnImageUsesASquareAndLeavesFreeCropUnchanged() {
        let editor = CropEditorPanelController()
        let crop = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.5)
        #expect(editor.effectiveImageSize(for: crop) == CGSize(width: 1, height: 1))
        #expect(editor.applyCurrentAspectRatioConstraint(to: crop) == crop)
        let locked = crop.with(aspectRatioPreset: AspectRatioPreset.original.rawValue)
        let adjusted = editor.applyCurrentAspectRatioConstraint(to: locked)
        #expect(GeometryUtils.isApproximatelyEqual(adjusted.width, adjusted.height))
    }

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

    @MainActor @Test func lockedAspectRatioUsesRotatedImageDimensions() throws {
        let canvas = CropEditorCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 50))
        for turns in [0, 1] {
            let rotated = CropRect.full.with(quarterTurns: turns)
            canvas.initializeFromCropRect(rotated.with(aspectRatioPreset: AspectRatioPreset.original.rawValue))
            #expect(canvas.resolveLockedAspectRatio() == 1)
            canvas.initializeFromCropRect(rotated.with(aspectRatioPreset: AspectRatioPreset.square.rawValue))
            #expect(canvas.resolveLockedAspectRatio() == (turns == 0 ? 0.5 : 2))
            canvas.initializeFromCropRect(rotated.with(aspectRatioPreset: AspectRatioPreset.free.rawValue))
            #expect(canvas.resolveLockedAspectRatio() == nil)
        }
    }

    @MainActor @Test func smallestSavedCropKeepsBothOffsets() throws {
        let canvas = CropEditorCanvasView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 10_000, height: 100))
        let crop = CropRect(x: 0.1, y: 0.15, width: 0.0001, height: 0.5)
        canvas.initializeFromCropRect(crop)
        #expect(canvas.computeFinalCropRect().isEffectivelyEqual(to: crop))
    }

    @MainActor @Test("補正ボタンは読み上げ名を持ち、再実行で選択中の補正だけをリセットする",
                     arguments: StraightenMode.allCases)
    func resetSelectedCorrection(mode: StraightenMode) throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: true)
        let initial = CropRect.full.with(straightenAngle: 5, verticalPerspective: 10, horizontalPerspective: -3)
        let editor = CropEditorPanelController(cropRect: initial)
        editor.show(image: image, near: window)
        defer { editor.close() }
        let toolbar = try #require(editor.toolbarView)
        toolbar.setMode(.correction)
        toolbar.layoutSubtreeIfNeeded()
        let slider = try #require(toolbar.subviews.compactMap { $0 as? StraightenSliderView }.first)
        let label = L(mode.localizationKey)
        let buttons = toolbar.subviews.compactMap { $0 as? NSButton }
        let button = try #require(buttons.first { $0.toolTip == label })
        #expect(button.accessibilityRole() == .button)
        #expect(button.accessibilityLabel() == label)
        if mode != .straighten { button.performClick(nil) }
        #expect(button.isAccessibilitySelected())
        let originalAngle = slider.angle
        #expect(toolbar.currentStraightenMode == mode)
        #expect(editor.currentCropRect == initial)
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0))
        slider.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        let edited = editor.currentCropRect
        let editedAngle = slider.angle
        #expect(editedAngle != originalAngle)
        button.performClick(nil)
        #expect(slider.angle == 0)
        let expected = switch mode {
        case .straighten: initial.with(straightenAngle: 0)
        case .verticalPerspective: initial.with(verticalPerspective: 0)
        case .horizontalPerspective: initial.with(horizontalPerspective: 0)
        }
        #expect(editor.currentCropRect == expected)
        #expect(editor.canvasView?.computeFinalCropRect() == expected)
        editor.undoTapped()
        #expect(editor.currentCropRect == edited)
        #expect(slider.angle == editedAngle)
        editor.undoTapped()
        #expect(editor.currentCropRect == initial)
        #expect(slider.angle == originalAngle)
    }

    @MainActor @Test("角丸の連動を解除し、正方形に切り抜いた後にフリーへ戻しても枠を保つ")
    func changeShapeAndAspectRatio() throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 128, height: 64)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: true)
        let editor = CropEditorPanelController()
        editor.show(image: image, near: window)
        defer { editor.close() }
        let toolbar = try #require(editor.toolbarView)
        toolbar.setMode(.aspectRatio)
        toolbar.layoutSubtreeIfNeeded()
        let stacks = toolbar.subviews.flatMap(\.subviews).compactMap { $0 as? NSStackView }
        let buttons = stacks.flatMap(\.arrangedSubviews).compactMap { $0 as? NSButton }
        try #require(buttons.first { $0.toolTip == L("crop_editor.shape_rounded_rect") }).performClick(nil)
        try #require(buttons.first { $0.toolTip == L("crop_editor.corners_linked") }).performClick(nil)
        let rounded = CropRect.full.with(shape: .roundedRectangle, cornerRadii: .defaultLinked, cornersLinked: false)
        #expect(editor.currentCropRect == rounded)
        try #require(buttons.first { $0.title == AspectRatioPreset.square.localizedName }).performClick(nil)
        let square = rounded.with(x: 0.25, width: 0.5, aspectRatioPreset: AspectRatioPreset.square.rawValue)
        #expect(editor.currentCropRect == square)
        try #require(buttons.first { $0.title == AspectRatioPreset.free.localizedName }).performClick(nil)
        #expect(editor.currentCropRect == rounded.with(x: 0.25, width: 0.5))
        editor.undoTapped()
        #expect(editor.currentCropRect == square)
        editor.rotate90Tapped()
        let rotated = editor.currentCropRect
        #expect(rotated.width == 1)
        #expect(rotated.height == 0.5)
        #expect(editor.canvasView?.computeFinalCropRect().isEffectivelyEqual(to: rotated) == true)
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

    private func render(_ view: NSView, focusMask: Bool = false) throws -> NSBitmapImageRep {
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
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if focusMask {
                view.drawFocusRingMask()
            } else {
                view.draw(view.bounds)
            }
        }
        return bitmap
    }

    private func mouse(
        _ type: NSEvent.EventType, x: CGFloat, y: CGFloat, in window: NSWindow,
        timestamp: TimeInterval = 0
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: timestamp,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    @Test func correctionButtonsRestoreTheirIconsAfterReset() throws {
        let toolbar = CropEditorToolbarView(frame: frame)
        toolbar.setMode(.correction)
        toolbar.layoutSubtreeIfNeeded()
        let buttons = toolbar.subviews.compactMap { $0 as? NSButton }
        try #require(buttons.count == StraightenMode.allCases.count)
        let icons = try buttons.map { try #require(render($0).tiffRepresentation) }
        toolbar.syncAngles(straighten: 10, verticalPerspective: 5, horizontalPerspective: -15)
        for (button, icon) in zip(buttons, icons) {
            #expect(try render(button).tiffRepresentation != icon)
        }
        toolbar.syncAngles(straighten: 0, verticalPerspective: 0, horizontalPerspective: 0)
        for (button, icon) in zip(buttons, icons) {
            #expect(try render(button).tiffRepresentation == icon)
        }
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

    @Test("ドラッグの確定と破棄は、その後に届く同じドラッグのイベントを無視する", arguments: [true, false])
    func interruptStraightenDrag(commit: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        var changes: [CGFloat] = []
        var commits = 0
        ruler.onAngleChanged = { changes.append($0) }
        ruler.onDragEnded = { commits += 1 }
        let end = 100 - AppConstants.cropEditorRulerTickSpacing / 2
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: end, y: 100, in: window))
        if commit {
            ruler.commitPendingInteraction()
        } else {
            ruler.cancelPendingInteraction()
        }
        #expect(!ruler.isInteracting)
        ruler.setAngleSilently(12)
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: 50, y: 100, in: window))
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: 50, y: 100, in: window))
        #expect(ruler.angle == 12)
        #expect(changes == (commit ? [0.5, 0] : [0.5]))
        #expect(commits == (commit ? 1 : 0))
    }

    @Test("素早く離した場合だけ慣性が続き、無移動のスクロールで終了しない", arguments: [true, false])
    func straightenInertiaOnRelease(immediate: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        var commits = 0
        ruler.onDragEnded = { commits += 1 }
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window, timestamp: 1))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: 70, y: 100, in: window, timestamp: 1.01))
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: 70, y: 100, in: window, timestamp: immediate ? 1.02 : 2))
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
        ruler.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        #expect(ruler.isInteracting == immediate)
        #expect(commits == (immediate ? 0 : 1))
        ruler.commitPendingInteraction()
        #expect(!ruler.isInteracting)
        #expect(commits == 1)
    }

    @Test("慣性が上限か0度に達したときの確定は一度だけ", arguments: [true, false])
    func straightenInertiaStopsAtTarget(limit: Bool) async throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        defer { ruler.stopTimers() }
        ruler.setAngleSilently(limit ? AppConstants.straightenMaxAngle - 1.5 : 0)
        var commits: [CGFloat] = []
        ruler.onDragEnded = { [weak ruler] in
            if let ruler { commits.append(ruler.angle) }
        }
        let end = 100 - AppConstants.cropEditorRulerTickSpacing * (limit ? 1 : 0.5)
        let time = limit ? 1.01 : 1.04
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window, timestamp: 1))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: end, y: 100, in: window, timestamp: time))
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: end, y: 100, in: window, timestamp: time))
        try #require(ruler.isInteracting)
        let deadline = ContinuousClock.now + .seconds(2)
        while ruler.isInteracting, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!ruler.isInteracting)
        #expect(commits == [limit ? AppConstants.straightenMaxAngle : 0])
    }

    @Test("時刻が巻き戻った直後に離すと、直前のドラッグ速度を引き継がない", arguments: [true, false])
    func straightenDragDiscardsStaleVelocity(duringDrag: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window, timestamp: 3))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: 70, y: 100, in: window, timestamp: 3.01))
        if duringDrag {
            ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: 65, y: 100, in: window, timestamp: 2))
        }
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: duringDrag ? 65 : 70, y: 100, in: window, timestamp: 2))
        #expect(!ruler.isInteracting)
        #expect(ruler.angle == (duringDrag ? 35 : 30) / AppConstants.cropEditorRulerTickSpacing)
    }

    @Test("限界と原点から離れたドラッグは慣性が減衰して止まり、通過した目盛りは元の表示に戻る")
    func straightenInertiaDecaysAndTicksFade() async throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let ruler = StraightenSliderView(frame: frame)
        window.contentView = ruler
        defer { ruler.stopTimers() }
        ruler.setAngleSilently(10)
        let end = 100 - AppConstants.cropEditorRulerTickSpacing
        var commits = 0
        ruler.onDragEnded = { commits += 1 }
        ruler.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window, timestamp: 1))
        ruler.mouseDragged(with: try mouse(.leftMouseDragged, x: end, y: 100, in: window, timestamp: 1.1))
        ruler.mouseUp(with: try mouse(.leftMouseUp, x: end, y: 100, in: window, timestamp: 1.1))
        try #require(ruler.isInteracting)
        try #require(ruler.isFading)
        let deadline = ContinuousClock.now + .seconds(3)
        while ruler.isInteracting || ruler.isFading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!ruler.isInteracting && !ruler.isFading)
        #expect(commits == 1)
        #expect(ruler.angle > 11)
        #expect(ruler.angle < AppConstants.straightenMaxAngle)
        let reference = StraightenSliderView(frame: frame)
        reference.setAngleSilently(ruler.angle)
        let expected = try #require(render(reference).tiffRepresentation)
        #expect(try render(ruler).tiffRepresentation == expected)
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

    @Test("角丸ハンドルの端をつかんでも移動量だけ半径を変える", arguments: [true, false])
    func dragCornerRadius(linked: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        let initial = CropRect.full.with(shape: .roundedRectangle, cornerRadii: .uniform(0.25), cornersLinked: linked)
        canvas.initializeFromCropRect(initial)
        // 左上のハンドル中心は (40, 160)。中心の 4pt 左をつかみ、内側へ 20pt 動かす。
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 36, y: 160, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 46, y: 150, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 56, y: 140, in: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 56, y: 140, in: window))
        let radii = linked ? CornerRadii.uniform(0.5) : initial.cornerRadii.with(topLeft: 0.5)
        #expect(canvas.computeFinalCropRect() == initial.with(cornerRadii: radii))
    }

    @Test("右端を縮めると固定比率のときだけ高さも縮む", arguments: [true, false])
    func resizeFromRight(locked: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        let preset = locked ? AspectRatioPreset.square.rawValue : nil
        canvas.initializeFromCropRect(.full.with(aspectRatioPreset: .some(preset)))
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 180, y: 100, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 140, y: 100, in: window))
        let preview = canvas.computeFinalCropRect()
        let bitmap = try render(canvas)
        let inside = try #require(bitmap.colorAt(x: 90, y: 80)).redComponent
        let outside = try #require(bitmap.colorAt(x: 165, y: 80)).redComponent
        #expect(outside < inside - 0.2)
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 140, y: 100, in: window))
        #expect(preview.width == 0.75)
        #expect(preview.height == (locked ? 0.75 : 1))
        #expect(preview.x == 0)
        #expect(canvas.computeFinalCropRect().isEffectivelyEqual(to: preview))
    }
}

extension CropEditorInteractionTests {
    @Test("履歴の復元でリサイズ中のプレビューと残りのドラッグを破棄する")
    func restoringCropCancelsResize() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        let restored = CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        canvas.initializeFromCropRect(restored)
        let original = try #require(render(canvas).tiffRepresentation)
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 180, y: 100, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 140, y: 100, in: window))
        #expect(canvas.isInteracting)
        #expect(canvas.computeFinalCropRect() != restored)
        canvas.initializeFromCropRect(restored)
        #expect(!canvas.isInteracting)
        #expect(try render(canvas).tiffRepresentation == original)
        var commits = 0
        canvas.onDragEnded = { commits += 1 }
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 120, y: 100, in: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 120, y: 100, in: window))
        #expect(commits == 0)
        #expect(canvas.computeFinalCropRect() == restored)
    }

    @Test("角丸とサイズ変更のハンドルが重なる場合は枠の内外で操作を分ける", arguments: [true, false])
    func overlappingCornerHandles(inside: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        canvas.setImage(try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100))
        let initial = CropRect.full.with(shape: .roundedRectangle, cornerRadii: .uniform(0))
        canvas.initializeFromCropRect(initial)
        let delta: CGFloat = inside ? 2 : -2
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 20 + delta, y: 180 - delta, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 40 + delta, y: 160 - delta, in: window))
        let result = canvas.computeFinalCropRect()
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 40 + delta, y: 160 - delta, in: window))
        if inside {
            #expect(result == initial.with(cornerRadii: .uniform(0.25)))
        } else {
            #expect(result.width == 0.875)
            #expect(result.height == 0.875)
            #expect(result.cornerRadii == initial.cornerRadii)
        }
    }

    @Test("画像がないときのドラッグや遅れて届くイベントで編集を確定しない")
    func ignoreUnmatchedDragEvents() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let canvas = CropEditorCanvasView(frame: frame)
        window.contentView = canvas
        var commits = 0
        canvas.onDragEnded = { commits += 1 }
        canvas.initializeFromCropRect(.full)
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 100, y: 100, in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 140, y: 100, in: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 140, y: 100, in: window))
        #expect(!canvas.isInteracting)
        #expect(canvas.computeFinalCropRect() == .full)
        #expect(commits == 0)
    }

    @Test func closedEditorReleasesItsImageAndIgnoresOldControlsAfterReopening() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let editor = CropEditorPanelController()
        defer { editor.close() }
        editor.show(image: try DraggableImageViewImageReplacementTests.makeImage(width: 48, height: 48), near: window)
        let canvas = try #require(editor.canvasView)
        let toolbar = try #require(editor.toolbarView)
        let circle = try #require(toolbar.descendants(of: NSButton.self).first { $0.toolTip == L("crop_editor.shape_circle") })
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0))
        canvas.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        try #require(canvas.isInteracting && canvas.displayImage != nil)
        editor.cancelTapped()
        #expect(!canvas.isInteracting)
        #expect(canvas.displayImage == nil)
        editor.handleStraightenAngleChanged(7)
        #expect(editor.currentCropRect == .full)
        editor.show(image: try DraggableImageViewImageReplacementTests.makeImage(width: 80, height: 60), near: window)
        circle.performClick(nil)
        canvas.onCropRectChanged?(.full.with(width: 0.5))
        canvas.onDragEnded?()
        #expect(editor.currentCropRect == .full)
        #expect(editor.canvasView?.cropShape == .rectangle)
        #expect(editor.undoButton?.isEnabled == false)
    }

    @Test func emptyCanvasHasNoSourcePixelsOrCropArea() {
        let canvas = CropEditorCanvasView(frame: frame)
        canvas.setImage(NSImage())
        #expect(canvas.sourcePixels == .zero)
        #expect(canvas.calculateCropFrameRect().isEmpty)
    }

    @Test("キャンセルとウィンドウを閉じる操作は編集を破棄し一度だけ通知する", arguments: [true, false])
    func cancelEdit(closeWindow: Bool) throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let initial = CropRect.full.with(straightenAngle: 7)
        let editor = CropEditorPanelController(cropRect: initial)
        let delegate = CropDelegate()
        editor.delegate = delegate
        editor.show(image: try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64), near: window)
        defer { editor.close() }
        editor.flipTapped()
        #expect(editor.currentCropRect != initial)
        if closeWindow {
            editor.panel?.close()
        } else {
            editor.cancelTapped()
        }
        editor.cancelTapped()
        #expect(delegate.cancellations == [initial])
        #expect(delegate.confirmations.isEmpty)
        #expect(editor.panel == nil)
        #expect(editor.currentCropRect == initial)
    }

    @Test("モードを復元し、EscとReturnは操作したパネルだけを閉じる", arguments: [true, false])
    func editorShortcuts(cancel: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let first = CropEditorPanelController(defaults: defaults)
        first.show(image: image, near: window)
        defer { first.close() }
        first.correctionModeTapped()
        let editor = CropEditorPanelController(defaults: defaults)
        let delegate = CropDelegate()
        editor.delegate = delegate
        editor.show(image: image, near: window)
        defer { editor.close() }
        let panel = try #require(editor.panel)
        #expect(editor.toolbarView?.currentToolbarMode == .correction)
        let buttons = try #require(editor.modeButtons)
        #expect(buttons.correction.isAccessibilitySelected())
        #expect(buttons.aspectRatio.accessibilityLabel() == L("crop_editor.aspect_ratio"))
        buttons.aspectRatio.performClick(nil)
        #expect(editor.toolbarView?.currentToolbarMode == .aspectRatio)
        #expect(!buttons.correction.isAccessibilitySelected())
        #expect(buttons.aspectRatio.isAccessibilitySelected())
        editor.flipTapped()
        let flipped = editor.currentCropRect
        editor.resetTapped()
        #expect(editor.currentCropRect == .full)
        #expect(editor.toolbarView?.currentToolbarMode == .correction)
        editor.undoTapped()
        #expect(editor.currentCropRect == flipped)
        let key = cancel ? "\u{1b}" : "\r"
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
            keyCode: cancel ? AppConstants.escKeyCode : 36
        ))
        #expect(panel.performKeyEquivalent(with: event))
        #expect(first.panel?.isVisible == true)
        #expect(editor.panel == nil)
        #expect(delegate.cancellations == (cancel ? [.full] : []))
        #expect(delegate.confirmations == (cancel ? [] : [flipped]))
    }

    @Test("適用できなかったクロップは編集中のまま警告し、再試行または破棄できる", arguments: [true, false])
    func failedCropConfirmation(retry: Bool) async throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let editor = CropEditorPanelController()
        let delegate = CropDelegate()
        delegate.canApply = false
        editor.delegate = delegate
        editor.show(image: try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64), near: window)
        defer { editor.close() }
        let panel = try #require(editor.panel)
        editor.flipTapped()
        let edit = editor.currentCropRect
        editor.doneTapped()
        let sheet = try #require(panel.attachedSheet)
        let content = try #require(sheet.contentView)
        let message = L("crop.apply_failed")
        #expect(content.descendants(of: NSTextField.self).contains { $0.stringValue == message })
        editor.doneTapped()
        #expect(delegate.confirmations == [edit])
        #expect(editor.currentCropRect == edit)
        #expect(editor.isVisible)
        if retry {
            let button = try #require(content.descendants(of: NSButton.self).first { $0.title == L("common.ok") })
            button.performClick(nil)
        } else {
            editor.cancelTapped()
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while panel.attachedSheet != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(panel.attachedSheet == nil)
        if retry {
            delegate.canApply = true
            editor.doneTapped()
        }
        #expect(delegate.confirmations == (retry ? [edit, edit] : [edit]))
        #expect(delegate.cancellations == (retry ? [] : [.full]))
        #expect(editor.panel == nil)
    }

    private final class CropDelegate: CropEditorPanelDelegate {
        var canApply = true
        var cancellations: [CropRect] = []
        var confirmations: [CropRect] = []

        func cropEditorDidCancel(_ editor: CropEditorPanelController) {
            cancellations.append(editor.currentCropRect)
        }

        func cropEditorDidConfirm(_ editor: CropEditorPanelController, cropRect: CropRect) -> Bool {
            confirmations.append(cropRect)
            return canApply
        }
    }
}

extension CropEditorInteractionTests {
    @Test("補正ボタンのフォーカスは円の内側だけを覆う")
    func circularFocusRing() throws {
        let toolbar = CropEditorToolbarView(frame: frame)
        toolbar.setMode(.correction)
        toolbar.layoutSubtreeIfNeeded()
        let buttons = toolbar.subviews.compactMap { $0 as? NSButton }
        try #require(buttons.count == StraightenMode.allCases.count)
        for button in buttons {
            let mask = button.focusRingMaskBounds
            #expect(mask.width == mask.height)
            #expect(button.bounds.contains(mask))
            let bitmap = try render(button, focusMask: true)
            let center = try #require(bitmap.colorAt(x: Int(mask.midX), y: bitmap.pixelsHigh - 1 - Int(mask.midY)))
            let corner = try #require(bitmap.colorAt(x: Int(mask.minX), y: bitmap.pixelsHigh - 1 - Int(mask.minY)))
            #expect(center.alphaComponent == 1)
            #expect(corner.alphaComponent == 0)
        }
    }

    @Test("パネルの外観を切り替えても上下の背景は一致し、完了ボタンには編集状態が反映される")
    func panelAppearanceTracksEdits() throws {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: AppConstants.panelGlassEnabledKey)
        let editor = CropEditorPanelController(defaults: defaults)
        editor.show(image: try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 128), near: window)
        defer { editor.close() }
        let panel = try #require(editor.panel)
        let toolbar = try #require(editor.toolbarView)
        let top = try #require(editor.topBarView)
        let done = try #require(editor.donePillContainer)
        let pill = try #require(editor.pillContainers.first)
        toolbar.setMode(.correction)
        toolbar.layoutSubtreeIfNeeded()
        let button = try #require(toolbar.subviews.compactMap { $0 as? NSButton }.first { $0.isAccessibilitySelected() })
        panel.appearance = NSAppearance(named: .aqua)
        let lightIcon = try #require(render(button).tiffRepresentation)
        let lightBackground = try #require(top.layer?.backgroundColor)
        #expect(lightBackground == toolbar.layer?.backgroundColor)
        #expect(done.layer?.backgroundColor == NSColor.white.cgColor)
        panel.appearance = NSAppearance(named: .darkAqua)
        #expect(try render(button).tiffRepresentation != lightIcon)
        #expect(top.layer?.backgroundColor != lightBackground)
        #expect(top.layer?.backgroundColor == toolbar.layer?.backgroundColor)
        #expect(top.layer?.backgroundColor == panel.backgroundColor.cgColor)
        #expect(pill.layer?.backgroundColor == done.layer?.backgroundColor)
        #expect(done.layer?.backgroundColor?.alpha == AppConstants.cropEditorPillBackgroundDarkAlpha)
        editor.flipTapped()
        panel.appearance = NSAppearance(named: .aqua)
        #expect(top.layer?.backgroundColor == lightBackground)
        #expect(try render(button).tiffRepresentation == lightIcon)
        #expect(done.layer?.backgroundColor != pill.layer?.backgroundColor)
        editor.undoTapped()
        #expect(done.layer?.backgroundColor == pill.layer?.backgroundColor)
    }
}
