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
}
