import AppKit
import SwiftUI
import Testing
@testable import Sobani

/// 実際の管理パネルと同じく、アプリが非アクティブでも入力を受け付ける。
@MainActor struct ManagementPanelTestHost {
    let panel: NSPanel
    let view: NSView

    init(panel: NSPanel, view: NSView) {
        self.panel = panel
        self.view = view
    }

    init(
        _ content: some View,
        size: CGSize = CGSize(width: AppConstants.managementPanelWidth, height: AppConstants.managementPanelHeight)
    ) {
        let host = NSHostingController(rootView: content)
        panel = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isReleasedWhenClosed = false
        panel.setContentSize(size)
        panel.makeKeyAndOrderFront(nil)
        view = host.view
        view.layoutSubtreeIfNeeded()
    }

    func waitForLayout(sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            view.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        try #require(condition(), sourceLocation: sourceLocation)
    }

    func click(_ target: NSView) throws {
        try send(.leftMouseDown, in: target)
        try send(.leftMouseUp, in: target)
    }

    func click(at point: CGPoint) throws {
        let offset = CGSize(
            width: point.x - view.bounds.midX,
            height: view.isFlipped ? point.y - view.bounds.midY : view.bounds.midY - point.y
        )
        try send(.leftMouseDown, offset: offset)
        try send(.leftMouseUp, offset: offset)
    }

    func menu(at point: CGPoint) async throws -> NSMenu {
        let tracker = MenuTracker()
        let center = NotificationCenter.default
        center.addObserver(tracker, selector: #selector(MenuTracker.began(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(tracker, selector: #selector(MenuTracker.ended(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        defer { center.removeObserver(tracker) }
        try click(at: point)
        try await waitForLayout { tracker.dismissed }
        return try #require(tracker.menu)
    }

    @MainActor private final class MenuTracker: NSObject {
        var menu: NSMenu?
        var dismissed = false

        @objc func began(_ notification: Notification) {
            guard menu == nil, let menu = notification.object as? NSMenu else { return }
            self.menu = menu
            // 次のクリックが閉じる途中のメニューに奪われないよう、追跡の終了通知まで待つ。
            let timer = Timer(timeInterval: 0.05, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.menu?.cancelTrackingWithoutAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
        }

        @objc func ended(_ notification: Notification) {
            if let menu, notification.object as? NSMenu === menu { dismissed = true }
        }
    }

    func pressConfirmationButton(_ title: String) async throws {
        try await waitForLayout { panel.attachedSheet != nil }
        let sheet = try #require(panel.attachedSheet?.contentView)
        sheet.layoutSubtreeIfNeeded()
        let button = try #require(sheet.descendants(of: NSButton.self).first { $0.title == title })
        try #require(button.isEnabled)
        button.performClick(nil)
        try await waitForLayout { panel.attachedSheet == nil }
    }

    func clickRow(_ row: Int, in table: NSTableView) throws {
        let frame = table.rect(ofRow: row)
        let point = table.convert(CGPoint(x: frame.midX, y: frame.midY), to: view)
        let location = view.convert(point, to: nil)
        let number = panel.windowNumber
        // NSTableView の追跡ループ内では click が mouseUp を送る前に待ち状態になる。
        let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let release = NSEvent.mouseEvent(
                    with: .leftMouseUp, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                ) else {
                    Issue.record("サイドバーのクリックを完了できません")
                    return
                }
                NSApp.postEvent(release, atStart: true)
            }
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer { timer.invalidate() }
        try click(at: point)
    }

    func send(_ type: NSEvent.EventType, in target: NSView? = nil, offset: CGSize = .zero) throws {
        let target = target ?? view
        try #require(target.window === panel)
        let point = CGPoint(
            x: target.bounds.midX + offset.width,
            y: target.bounds.midY + (target.isFlipped ? offset.height : -offset.height)
        )
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: target.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ))
        panel.sendEvent(event)
    }
}

extension NSView {
    func descendants<Control: NSView>(of type: Control.Type) -> [Control] {
        var result: [Control] = []
        func visit(_ view: NSView) {
            for child in view.subviews {
                if let control = child as? Control { result.append(control) }
                visit(child)
            }
        }
        visit(self)
        return result
    }
}
