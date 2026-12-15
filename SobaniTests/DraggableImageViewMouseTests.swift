import Cocoa
import Foundation
import Testing
@testable import Sobani

@Suite("画像ビューのマウス操作")
@MainActor
struct DraggableImageViewMouseTests {
    private func window() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 210, y: 210, width: 100, height: 100),
                 styleMask: .borderless, backing: .buffered, defer: false)
    }

    private func mouse(
        _ type: NSEvent.EventType, in window: NSWindow, x: CGFloat = 20,
        count: Int = 1, flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 20), modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1
        ))
    }

    @Test("単クリックは移動を開始し、複数クリックはダブルクリック時だけ通知する", arguments: [1, 2, 3])
    func dragAfterClick(count: Int) throws {
        let window = window()
        let view = DraggableImageView(frame: .zero)
        window.contentView = view
        var positions = 0
        var doubleClicks = 0
        view.onPositionChanged = { positions += 1 }
        view.onDoubleClick = { doubleClicks += 1 }
        let origin = window.frame.origin
        view.mouseDown(with: try mouse(.leftMouseDown, in: window, count: count))
        view.mouseDragged(with: try mouse(.leftMouseDragged, in: window, x: 65))
        #expect((window.frame.origin != origin) == (count == 1))
        #expect(positions == 0)
        view.mouseUp(with: try mouse(.leftMouseUp, in: window))
        #expect(positions == (count == 1 ? 1 : 0))
        #expect(doubleClicks == (count == 2 ? 1 : 0))
    }

    @Test func emptyViewWithoutADelegateIgnoresGroupDragAndRechecksTransparencyOnLoad() throws {
        let window = window()
        let view = DraggableImageView(frame: .zero)
        window.contentView = view
        let origin = window.frame.origin
        view.onPositionChanged = { Issue.record("対象のない一括ドラッグで位置が変わった") }
        view.mouseDown(with: try mouse(.leftMouseDown, in: window, flags: .option))
        view.mouseDragged(with: try mouse(.leftMouseDragged, in: window, x: 65))
        view.mouseUp(with: try mouse(.leftMouseUp, in: window))
        #expect(window.frame.origin == origin)
        #expect(!view.sourceImageHasAlpha())
        view.image = try DraggableImageViewImageReplacementTests.makeImage(width: 36, height: 36, transparentRight: true)
        #expect(view.sourceImageHasAlpha())
    }

    @Test("ドラッグ中に取り外した画像ビューはマウスを離す前に解放される")
    func interruptedDragReleasesView() throws {
        weak var released: DraggableImageView?
        try autoreleasepool {
            let window = window()
            let view = DraggableImageView(frame: .zero)
            window.contentView = view
            view.mouseDown(with: try mouse(.leftMouseDown, in: window))
            released = view
            window.contentView = nil
        }
        #expect(released == nil)
    }

    @Test(arguments: [true, false])
    func singleDragSnapsOnlyToVisibleNeighbors(snap: Bool) throws {
        let delegate = AppDelegate()
        let image = NSImage(size: CGSize(width: 100, height: 100))
        let windows = (1...3).map { delegate.makeImageWindow(image: image, displayName: "test", windowId: $0) }
        delegate.zOrderedWindows = windows
        defer { windows.forEach { $0.dismiss() } }
        let source = windows[0]
        let target = CGRect(x: 205, y: 213, width: 100, height: 100)
        source.window.setFrame(CGRect(x: 180, y: 210, width: 100, height: 100), display: false)
        windows[1].window.setFrame(target, display: false)
        windows[2].window.setFrame(CGRect(x: 200, y: 210, width: 100, height: 100), display: false)
        windows[2].setHidden(true)
        let view = source.imageView
        view.beginDrag(at: CGPoint(x: 20, y: 20), moveAll: false, snapEnabled: snap)
        view.mouseDragged(with: try mouse(.leftMouseDragged, in: source.window, x: 40))
        view.mouseUp(with: try mouse(.leftMouseUp, in: source.window))
        #expect(source.window.frame.origin == (snap ? target.origin : CGPoint(x: 200, y: 210)))
        #expect(windows[1].window.frame == target)
    }

    @Test("クリックだけでは位置変更を通知しない")
    func clickDoesNotReportPositionChange() throws {
        let window = window()
        let view = DraggableImageView(frame: .zero)
        window.contentView = view
        var positions = 0
        view.onPositionChanged = { positions += 1 }
        view.mouseDown(with: try mouse(.leftMouseDown, in: window))
        view.mouseUp(with: try mouse(.leftMouseUp, in: window))
        #expect(positions == 0)
    }

    @Test("スクロールで画像を拡大し、回転ハンドラーがあればサイズを保持する")
    func scrollResizesOrRotates() throws {
        let window = window()
        let container = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = container
        let view = DraggableImageView(frame: container.bounds)
        container.addSubview(view)
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0))
        scroll.flags = []
        let event = try #require(NSEvent(cgEvent: scroll))
        let original = view.frame
        var resized = 0
        view.onSizeChanged = { resized += 1 }
        view.scrollWheel(with: event)
        let enlarged = view.frame
        #expect(enlarged.height > original.height)
        var rotation: CGFloat?
        view.scrollRotationHandler = { rotation = $0 }
        view.scrollWheel(with: event)
        #expect(resized == 1)
        #expect(view.frame == enlarged)
        #expect(rotation == event.verticalScrollPoints)
    }

    @Test("最小サイズに達した画像は縮小を続けても位置とサイズを保つ")
    func scrollingAtMinimumSizeDoesNotResize() throws {
        let window = window()
        let container = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = container
        let side = AppConstants.minImageHeight
        let view = DraggableImageView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        container.addSubview(view)
        let scroll = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0
        ))
        scroll.flags = []
        let originalWindowFrame = window.frame
        let originalImageFrame = view.frame
        var changes = 0
        view.onSizeChanged = { changes += 1 }
        view.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        #expect(changes == 0)
        #expect(view.frame == originalImageFrame)
        #expect(window.frame == originalWindowFrame)
    }

    @Test("一括ドラッグの途中で切り離された画像には位置変更を通知しない")
    func detachedWindowDoesNotReceiveGroupDrag() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let first = ImageWindow(image: image)
        let detached = ImageWindow(image: image)
        defer {
            first.dismiss()
            detached.dismiss()
        }
        delegate.zOrderedWindows = [first, detached]
        first.imageView.imageWindowDelegate = delegate
        let original = detached.window.frame
        var changes = 0
        detached.imageView.onPositionChanged = { changes += 1 }
        first.imageView.mouseDown(with: try mouse(.leftMouseDown, in: first.window, flags: .option))
        detached.imageView.removeFromSuperview()
        first.imageView.mouseDragged(with: try mouse(.leftMouseDragged, in: first.window, x: 55))
        first.imageView.mouseUp(with: try mouse(.leftMouseUp, in: first.window))
        #expect(detached.window.frame == original)
        #expect(changes == 0)
    }

    @Test("Option ドラッグとスクロールは表示中の画像だけを一括操作する")
    func optionGesturesAffectVisibleWindows() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let windows = (0..<3).map { _ in ImageWindow(image: image) }
        defer { windows.forEach { $0.dismiss() } }
        windows[2].setHidden(true)
        delegate.zOrderedWindows = windows
        let first = windows[0]
        first.imageView.imageWindowDelegate = delegate
        let original = windows.map { $0.window.frame }
        first.imageView.mouseDown(with: try mouse(.leftMouseDown, in: first.window, flags: .option))
        first.imageView.mouseDragged(with: try mouse(.leftMouseDragged, in: first.window, x: 55))
        first.imageView.mouseUp(with: try mouse(.leftMouseUp, in: first.window))
        for index in 0..<2 {
            #expect(windows[index].window.frame == original[index].offsetBy(dx: 35, dy: 0))
        }
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0))
        scroll.flags = .maskAlternate
        first.imageView.scrollWheel(with: try #require(NSEvent(cgEvent: scroll)))
        for index in 0..<2 {
            #expect(windows[index].window.frame.height > original[index].height)
        }
        #expect(windows[2].window.frame == original[2])
    }

    @Test func dragHighlightsTheWindowUntilExit() throws {
        let window = ImageWindow(image: NSImage())
        defer { window.dismiss() }
        #expect(window.imageView.aspectRatio == 1)
        #expect(window.imageView.frame.width == window.imageView.frame.height)
        let border = try #require(window.window.contentView?.layer)
        let sender = FileDropSender()
        defer { sender.draggingPasteboard.releaseGlobally() }
        let url = try sender.prepareImage()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(window.imageView.draggingEntered(sender) == .copy)
        #expect(border.borderWidth > 0)
        #expect(border.borderColor != nil)
        window.imageView.draggingExited(sender)
        #expect(border.borderWidth == 0)
        #expect(border.borderColor == nil)
    }

    @Test("画像ファイルのドロップはハイライトを終了して URL を通知する")
    func dropImageNotifiesWithoutReplacingDisplayedImage() throws {
        let view = DraggableImageView(frame: .zero)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 10, height: 10)
        view.image = image
        let sender = FileDropSender()
        defer { sender.draggingPasteboard.releaseGlobally() }
        var isHighlighted = false
        var droppedURL: URL?
        view.onDragEntered = { isHighlighted = true }
        view.onDragExited = { isHighlighted = false }
        view.onDropImage = { url, _ in
            #expect(!isHighlighted)
            droppedURL = url
        }

        #expect(view.draggingEntered(sender).isEmpty)
        #expect(!view.performDragOperation(sender))
        #expect(droppedURL == nil)
        #expect(!isHighlighted)

        let url = try sender.prepareImage()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(view.draggingEntered(sender) == .copy)
        #expect(isHighlighted)
        view.draggingExited(sender)
        #expect(!isHighlighted)
        #expect(view.draggingEntered(sender) == .copy)
        #expect(view.performDragOperation(sender))
        #expect(droppedURL == url)
        view.concludeDragOperation(sender)
        #expect(view.image === image)
    }
}

@MainActor
private final class FileDropSender: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    nonisolated var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func prepareImage() throws -> URL {
        let url = URL.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        draggingPasteboard.declareTypes([.fileURL], owner: nil)
        try #require(draggingPasteboard.setString(url.absoluteString, forType: .fileURL))
        try createTestPNGData().write(to: url)
        return url
    }

    func slideDraggedImage(to screenPoint: NSPoint) { Issue.record("ドロップ先から位置を変更した") }
    func resetSpringLoading() { Issue.record("ドロップ先からスプリングローディングを解除した") }

    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions,
        for view: NSView?,
        classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        Issue.record("ドロップ先がドラッグ項目の列挙を要求した")
    }
}

extension DraggableImageViewImageReplacementTests {
    @Test("透過率の通知先がなければビュー自身のアルファ値を更新する")
    func opacityWithoutHandlerUpdatesViewAlpha() {
        let view = DraggableImageView(frame: .zero)
        view.opacityLevel = 0.4
        #expect(GeometryUtils.isApproximatelyEqual(view.alphaValue, 0.4))
    }

    @Test("復号した画像ビューもファイル URL のドロップを受け付ける")
    func decodingRegistersFileDrops() throws {
        let data = try NSKeyedArchiver.archivedData(
            withRootObject: DraggableImageView(frame: .zero), requiringSecureCoding: false
        )
        let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
        decoder.requiresSecureCoding = false
        defer { decoder.finishDecoding() }
        let decoded = try #require(decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? DraggableImageView)
        #expect(decoded.registeredDraggedTypes.contains(.fileURL))
    }

    @Test("画素データを持たない画像のクロップは失敗し、表示中の画像を保持する")
    func cropWithoutPixelDataPreservesImage() {
        let view = DraggableImageView(frame: .zero)
        let image = NSImage(size: .zero)
        view.image = image
        #expect(!view.applyCrop(CropRect(x: 0, y: 0, width: 0.5, height: 1)))
        #expect(view.image === image)
        #expect(view.savedCrop == nil)
    }

    @Test("クロップなしで元画像を差し替えると画像と縦横比を更新する")
    func setOriginalImageWithoutCropReplacesImage() throws {
        let view = DraggableImageView(frame: .zero)
        let replacement = try Self.makeImage(width: 30, height: 60)
        #expect(view.setOriginalImage(replacement))
        #expect(view.image === replacement)
        #expect(view.aspectRatio == 0.5)
        #expect(view.savedCrop == nil)
    }
}
