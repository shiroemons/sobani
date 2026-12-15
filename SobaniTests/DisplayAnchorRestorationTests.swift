import AppKit
import Foundation
import Testing
@testable import Sobani

extension WindowSessionTests {
    @Test func overlappingRestorationsSaveMostRecentPositionAndCurrentAppearance() throws {
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        window.applyOpacity(0.5)
        session.screenRestorationManager.addPending(windowId: 1, originalState: state(x: 200), displayID: 42)
        session.launchContext.states[1] = state(x: 300)
        session.wakeContext.states[1] = state(x: 400)

        func checkSavedPosition(_ x: CGFloat) throws {
            try #require(session.persistNow() == 1)
            let saved = try #require(session.stateManager.loadStates().first)
            #expect(saved.originX == x)
            #expect(saved.opacityLevel == 0.5)
        }
        try checkSavedPosition(400)
        session.wakeContext.clear()
        try checkSavedPosition(300)
        session.cancelLaunchRestoration()
        try checkSavedPosition(200)
    }

    @Test func disconnectedAtLaunchDeadlineRemainsReachableUntilReconnection() throws {
        let screens = ScreenInfo.current()
        let right = try #require(screens.map(\.frame.maxX).max())
        let external = ScreenInfo(
            frame: NSRect(x: right, y: 0, width: 1200, height: 900), displayID: 42, isMain: false, displayUUID: "external"
        )
        var original = state(x: right + 300)
        original.displayAnchor = DisplayAnchor(screen: external)
        session.restoreWindows([original], screens: screens + [external], images: images)
        let window = try #require(session.zOrderedWindows.first)
        let timer = try #require(session.launchRestoreTimer)
        timer.fire()
        #expect(!session.launchContext.isActive)
        #expect(session.screenRestorationManager.isPending(windowId: 1))
        #expect(session.persistableWindowStates().first?.frame == original.frame)
        #expect(session.captureCurrentWindowStates().first?.isPositionVisible(on: screens) == true)
        let fallback = ScreenInfo(frame: NSRect(x: -1400, y: 0, width: 1200, height: 900), displayID: 7, isMain: true)
        window.setImageOrigin(CGPoint(x: 200, y: 100))
        session.attemptPendingRestorations(screens: [fallback])
        #expect(fallback.frame.contains(window.window.frame))
        #expect(session.screenRestorationManager.pendingRestorations.first?.originalState == original)
        session.attemptPendingRestorations(screens: screens + [external])
        #expect(window.imageFrameInScreen.origin == original.frame.origin)
        #expect(!session.screenRestorationManager.hasPending)
    }

    @Test func manualMoveDuringLaunchStopsTrackingAndSavesNewPosition() throws {
        let screen = ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), displayID: 1, isMain: true, displayUUID: "main")
        var original = state()
        original.displayAnchor = DisplayAnchor(screen: screen)
        session.restoreWindows([original], screens: [screen], images: images)
        let window = try #require(session.zOrderedWindows.first)
        let timer = try #require(session.launchRestoreTimer)
        session.startWindowMonitoring()
        let moved = CGPoint(x: 300, y: 200)
        window.setPositionAndSize(origin: moved, size: original.frame.size)
        #expect(!timer.isValid)
        #expect(!session.launchContext.isActive)
        session.snapshotDebouncer.flush()
        session.persistDebouncer.flush()
        #expect(session.screenSnapshot.states[1]?.frame.origin == moved)
        #expect(session.stateManager.loadStates().first?.frame.origin == moved)
    }

    @Test func wakeRetriesRestoreDriftAndCancelRedundantSnapshots() throws {
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        session.startWindowMonitoring()
        let origin = window.window.frame.origin
        session.handleScreenChange()
        session.handleWillSleep()
        #expect(!session.screenChangeDebouncer.isPending)
        window.window.setFrameOrigin(CGPoint(x: origin.x + 200, y: origin.y))
        session.handleDidWake()
        window.toggleFlip()
        #expect(session.snapshotDebouncer.isPending)
        for _ in 0...AppConstants.wakeRetryCountThreshold {
            session.screenChangeDebouncer.flush()
        }
        #expect(window.window.frame.origin == origin)
        #expect(!session.wakeContext.isRestoring)
        #expect(!session.screenChangeDebouncer.isPending)
        #expect(!session.snapshotDebouncer.isPending)
        let events = session.positionLogger.loadEntries().map(\.event)
        #expect(events.contains("sleep.enter"))
        #expect(events.contains("sleep.wake"))
        #expect(events.contains("wake.detect"))
        #expect(events.filter { $0 == "wake.restore" }.count == AppConstants.wakeRetryCountThreshold + 1)
    }

    @Test func onlyCurrentWindowCanStopWakeRetries() throws {
        session.restoreWindows([state()], images: images)
        let previous = try #require(session.zOrderedWindows.first)
        previous.dismiss()
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        session.startWindowMonitoring()
        session.handleWillSleep()
        session.handleDidWake()
        previous.notifyStateDidChange(.position)
        #expect(session.wakeContext.isRestoring)
        #expect(!session.persistDebouncer.isPending)
        window.setPositionAndSize(origin: CGPoint(x: 300, y: 200), size: state().frame.size)
        #expect(!session.wakeContext.isRestoring)
        #expect(!session.screenChangeDebouncer.isPending)
        #expect(session.screenSnapshot.windowOrigins[1] == window.window.frame.origin)
        session.handleScreenChange()
        session.screenChangeDebouncer.flush()
        #expect(!session.snapshotDebouncer.isPending)
        #expect(window.imageFrameInScreen.origin == CGPoint(x: 300, y: 200))
    }

    @Test(arguments: [true, false])
    func reconnectAfterLongSleepRestoresPendingWindow(withSnapshot: Bool) throws {
        let main = ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), displayID: 1, isMain: true)
        let external = ScreenInfo(
            frame: NSRect(x: -1200, y: 0, width: 1200, height: 900), displayID: 2, isMain: false, displayUUID: "external"
        )
        let queue = session.screenRestorationManager
        let start = Date()
        queue.currentDate = { start }
        session.restoreWindows([state(x: -900)], screens: [main, external], images: images)
        let window = try #require(session.zOrderedWindows.first)
        if withSnapshot {
            session.updateScreenSnapshot(screens: [main, external])
            session.processScreenChange(screens: [main])
            for _ in 0..<AppConstants.wakeRetryMaxAttempts {
                session.attemptWakeRestoration(screens: [main])
            }
        } else {
            session.attemptPendingRestorations(screens: [main])
        }
        #expect(!session.screenChangeDebouncer.isPending)
        #expect(queue.pendingRestorations.first?.originalState.originX == -900)
        #expect(main.frame.intersects(window.window.frame))
        session.prepareForSleep(screens: [main])
        queue.currentDate = { start.addingTimeInterval(86_400) }
        session.handleDidWake()
        let returned = ScreenInfo(
            frame: external.frame.offsetBy(dx: withSnapshot ? 2400 : 0, dy: 0),
            displayID: 3, isMain: false, displayUUID: "external"
        )
        session.attemptWakeRestoration(screens: [main, returned])
        #expect(!queue.hasPending)
        #expect(window.imageFrameInScreen.origin == CGPoint(x: returned.frame.minX + 300, y: 100))
        let events = session.positionLogger.loadEntries().map(\.event)
        #expect(events.contains(withSnapshot ? "pending.add" : "pending.phase0"))
        #expect(events.contains(withSnapshot ? "pending.phase2.anchor" : "pending.phase2"))
    }
}

/// 再起動後にウィンドウ位置がずれる問題（ディスプレイアンカー復元・常時保存・終了理由判定）の回帰テスト
@Suite @MainActor struct DisplayAnchorRestorationTests {
    private static let tol = AppConstants.floatingPointTolerance

    @Test func sleepingDuringLaunchPreservesExternalAnchorUntilReconnection() throws {
        let delegate = AppDelegate()
        let mainOnly = [Self.normalScreens[0]]
        var external = Self.makeState(windowId: 1, originX: -900, originY: 100)
        external.displayAnchor = Self.portraitAnchor
        let local = Self.makeState(windowId: 2, originX: 200, originY: 100)
        delegate.restoreWindows([external, local], screens: Self.normalScreens)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.cancelWakeRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let window = try #require(delegate.imageWindow(forWindowId: 1))
        window.setImageOrigin(CGPoint(x: 100, y: 100))
        delegate.prepareForSleep(screens: mainOnly)
        let saved = try #require(delegate.persistableWindowStates().first { $0.windowId == 1 })
        #expect(saved.displayAnchor == external.displayAnchor)
        #expect(saved.frame.origin == external.frame.origin)
        #expect(delegate.wakeContext.states[2]?.frame.origin == local.frame.origin)

        delegate.processScreenChange(screens: Self.normalScreens)
        for _ in 0...AppConstants.wakeRetryCountThreshold {
            delegate.attemptWakeRestoration(screens: Self.normalScreens)
        }
        #expect(!delegate.wakeContext.isRestoring)
        #expect(window.imageFrameInScreen.origin == external.frame.origin)
    }

    @Test func movingLastWakeWindowStillRestoresPreviouslyPendingWindow() throws {
        let delegate = AppDelegate()
        let mainOnly = [Self.normalScreens[0]]
        let local = Self.makeState(windowId: 1, originX: 100, originY: 100)
        var external = Self.makeState(windowId: 2, originX: -900, originY: 100)
        external.displayAnchor = Self.portraitAnchor
        delegate.restoreWindows([local, external], screens: mainOnly)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.cancelWakeRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let moved = try #require(delegate.imageWindow(forWindowId: 1))
        let pending = try #require(delegate.imageWindow(forWindowId: 2))
        try #require(delegate.screenRestorationManager.isPending(windowId: 2))
        delegate.wakeContext.capture(moved, screens: mainOnly)
        delegate.wakeContext.isActive = true
        delegate.processScreenChange(screens: Self.normalScreens)
        let manualOrigin = CGPoint(x: 650, y: 200)
        moved.setImageOrigin(manualOrigin)
        delegate.releaseAutomaticRestoration(windowId: 1)
        delegate.attemptWakeRestoration(screens: Self.normalScreens)

        #expect(moved.imageFrameInScreen.origin == manualOrigin)
        #expect(pending.imageFrameInScreen.origin == external.frame.origin)
        #expect(!delegate.screenRestorationManager.hasPending)
        #expect(!delegate.wakeContext.isRestoring)
        #expect(delegate.screenSnapshot.states[2]?.displayAnchor == Self.portraitAnchor)
    }

    @Test func launchDeadlineAppliesReconnectedScreenBeforeDebounce() throws {
        let delegate = AppDelegate()
        var external = Self.makeState(windowId: 1, originX: -900, originY: 100)
        external.displayAnchor = Self.portraitAnchor
        delegate.restoreWindows([external], screens: Self.normalScreens)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.cancelWakeRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let window = try #require(delegate.imageWindow(forWindowId: 1))
        window.setImageOrigin(CGPoint(x: 100, y: 100))
        let mainOnly = [Self.normalScreens[0]]
        delegate.attemptLaunchRestoration(screens: mainOnly)
        delegate.attemptPendingRestorations(screens: mainOnly)
        try #require(!delegate.screenRestorationManager.hasPending)
        delegate.processScreenChange(screens: Self.normalScreens)
        delegate.endLaunchRestoration(screens: Self.normalScreens)

        #expect(window.imageFrameInScreen.origin == external.frame.origin)
        #expect(delegate.screenSnapshot.states[1]?.displayAnchor == Self.portraitAnchor)
        #expect(!delegate.launchContext.isActive)
        #expect(!delegate.screenRestorationManager.hasPending)
    }

    @Test func captureRetainsDisplayIDWithoutUUID() throws {
        let delegate = AppDelegate()
        let state = Self.makeState(windowId: 1, originX: 100, originY: 100)
        let screen = ScreenInfo(frame: Self.normalScreens[0].frame, displayID: 9, isMain: true)
        delegate.restoreWindows([state], screens: [screen])
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        delegate.updateScreenSnapshot(screens: [screen])
        let captured = try #require(delegate.screenSnapshot.states[1])
        #expect(captured.displayAnchor == nil)
        #expect(delegate.screenSnapshot.displayIDs[1] == 9)
        #expect(delegate.screenSnapshot.windowOrigins[1] == state.frame.origin)
    }

    @Test func disconnectedDisplayWithoutUUIDRestoresOnOppositeSideAfterSleep() throws {
        let delegate = AppDelegate()
        let main = Self.normalScreens[0]
        let external = ScreenInfo(frame: Self.normalScreens[1].frame, displayID: 9, isMain: false)
        let state = Self.makeState(windowId: 1, originX: -900, originY: 100)
        delegate.restoreWindows([state], screens: [main, external])
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.cancelWakeRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let window = try #require(delegate.imageWindow(forWindowId: 1))
        delegate.updateScreenSnapshot(screens: [main, external])
        delegate.attemptPendingRestorations(screens: [main])
        let pending = try #require(delegate.screenRestorationManager.pendingRestorations.first)
        #expect(pending.displayID == external.displayID)
        #expect(pending.originalState.frame.origin == state.frame.origin)
        delegate.prepareForSleep(screens: [main])
        #expect(delegate.wakeContext.states.isEmpty)
        let reconnected = ScreenInfo(
            frame: external.frame.offsetBy(dx: 5000, dy: 0), displayID: external.displayID, isMain: false
        )
        delegate.attemptPendingRestorations(screens: [main, reconnected])
        #expect(window.imageFrameInScreen.origin == NSPoint(x: 4100, y: 100))
        #expect(!delegate.screenRestorationManager.hasPending)
    }

    @Test func sleepingAgainWhileDisplayIsMissingKeepsPreSleepPosition() throws {
        let delegate = AppDelegate()
        let state = Self.makeState(windowId: 1, originX: -900, originY: 100)
        let mainOnly = [Self.normalScreens[0]]
        delegate.restoreWindows([state], screens: Self.normalScreens)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.cancelWakeRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let window = try #require(delegate.imageWindow(forWindowId: 1))
        delegate.prepareForSleep(screens: Self.normalScreens)
        window.setImageOrigin(NSPoint(x: 100, y: 100))
        delegate.processScreenChange(screens: mainOnly)
        delegate.attemptWakeRestoration(screens: mainOnly)
        delegate.prepareForSleep(screens: mainOnly)
        #expect(delegate.wakeContext.windowOrigins[1] == state.frame.origin)
        #expect(delegate.wakeContext.displayIDs[1] == Self.normalScreens[1].displayID)
        delegate.processScreenChange(screens: mainOnly)
        for _ in 0..<AppConstants.wakeRetryMaxAttempts {
            delegate.attemptWakeRestoration(screens: mainOnly)
        }
        let pending = try #require(delegate.screenRestorationManager.pendingRestorations.first)
        #expect(pending.originalState.displayAnchor == Self.portraitAnchor)
        delegate.attemptPendingRestorations(screens: Self.transientScreens)
        #expect(window.imageFrameInScreen.origin == NSPoint(x: 540, y: 774))
        #expect(!delegate.screenRestorationManager.hasPending)
    }

    @Test func movingOneWindowDuringLaunchProtectsItOnDisconnect() throws {
        let delegate = AppDelegate()
        var state = Self.makeState(windowId: 1, originX: -900, originY: 100)
        state.displayAnchor = Self.portraitAnchor
        var other = state
        other.windowId = 2
        delegate.restoreWindows([state, other], screens: Self.normalScreens)
        defer {
            delegate.cancelWakeRestoration()
            delegate.cancelLaunchRestoration()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let moved = try #require(delegate.imageWindow(forWindowId: 1))
        moved.setImageOrigin(NSPoint(x: -700, y: 100))
        delegate.releaseAutomaticRestoration(windowId: 1)
        delegate.updateScreenSnapshot(screens: Self.normalScreens)
        moved.setImageOrigin(NSPoint(x: 100, y: 100))
        delegate.processScreenChange(screens: [Self.normalScreens[0]])
        #expect(delegate.wakeContext.states[1]?.originX == -700)
        #expect(delegate.wakeContext.states[1]?.displayAnchor == Self.portraitAnchor)
        #expect(delegate.wakeContext.states[2] == nil)
        #expect(delegate.launchContext.states[2] == other)
    }

    @Test func layoutQueuesMissingScreenUsingNewIDAndKeepsHiddenState() throws {
        let delegate = AppDelegate()
        let screen = Self.normalScreens[1]
        var state = Self.largePortraitState(anchor: DisplayAnchor(displayUUID: Self.portraitUUID, screenFrame: screen.frame))
        state.isHidden = true
        state.windowId = 145
        delegate.applyLayout(LayoutPreset(name: "External", createdAt: Date(), states: [state]))
        defer { delegate.cancelLaunchRestoration() }
        let window = try #require(delegate.zOrderedWindows.first)
        #expect(!window.window.isVisible)
        #expect(window.windowId != state.windowId)
        let pending = try #require(delegate.screenRestorationManager.pendingRestorations.first)
        #expect(pending.windowId == window.windowId)
        #expect(pending.originalState.windowId == window.windowId)
        #expect(delegate.persistableWindowStates().first?.displayAnchor == state.displayAnchor)
    }

}

extension DisplayAnchorRestorationTests {
    // 実ログ（position_log.jsonl / window_states.json）の構成を再現
    private static let mainUUID = "MAIN-32M2V"
    private static let portraitUUID = "PORTRAIT-EV2785"
    private static let smallUUID = "SMALL-1440x900"

    /// 通常時: メイン(0,0) / 縦画面(-1440,-674) / 小画面(1860,-900)
    private static let normalScreens = [
        ScreenInfo(frame: NSRect(x: 0, y: 0, width: 3008, height: 1692), displayID: 1, isMain: true, displayUUID: mainUUID),
        ScreenInfo(frame: NSRect(x: -1440, y: -674, width: 1440, height: 2560), displayID: 4, isMain: false, displayUUID: portraitUUID),
        ScreenInfo(frame: NSRect(x: 1860, y: -900, width: 1440, height: 900), displayID: 5, isMain: false, displayUUID: smallUUID),
    ]

    /// 起動直後の一時構成: メイン未認識で縦画面がプライマリ(0,0)になる（4/13・5/1 のログで観測）
    private static let transientScreens = [
        ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1440, height: 2560), displayID: 6, isMain: true, displayUUID: portraitUUID),
        ScreenInfo(frame: NSRect(x: 1440, y: -32, width: 1440, height: 900), displayID: 7, isMain: false, displayUUID: smallUUID),
    ]

    /// 縦画面に大きく表示し、一部が画面外へはみ出している画像（window #145）
    private static func largePortraitState(anchor: DisplayAnchor?) -> WindowState {
        WindowState(
            imageName: AppConstants.defaultImageName,
            originX: -1638.8348114611422,
            originY: -2394.7866163287017,
            width: 1808.6696229222846,
            height: 4704.573232657403,
            isFlippedHorizontally: false,
            windowId: 145,
            displayAnchor: anchor
        )
    }

    private static let portraitAnchor = DisplayAnchor(
        displayUUID: portraitUUID, screenFrame: NSRect(x: -1440, y: -674, width: 1440, height: 2560)
    )

    private static func makeState(windowId: Int, originX: CGFloat, originY: CGFloat, opacity: CGFloat = 1) -> WindowState {
        WindowState(
            imageName: AppConstants.defaultImageName,
            originX: originX, originY: originY, width: 300, height: 600,
            isFlippedHorizontally: false, opacityLevel: opacity, windowId: windowId
        )
    }

    // MARK: - ScreenRestorationUtils.mapOrigin

    @Test("mapOrigin: 同サイズのスクリーンは平行移動で写像する")
    func mapOriginTranslatesForSameSize() {
        let rect = NSRect(x: -1638.83, y: -2394.79, width: 1808.67, height: 4704.57)
        let result = ScreenRestorationUtils.mapOrigin(
            of: rect,
            from: NSRect(x: -1440, y: -674, width: 1440, height: 2560),
            to: NSRect(x: 0, y: 0, width: 1440, height: 2560)
        )
        #expect(abs(result.x - -198.83) < Self.tol)
        #expect(abs(result.y - -1720.79) < Self.tol)
    }

    @Test("mapOrigin: 解像度が変わった場合は中心を正規化座標で写像しサイズは維持する")
    func mapOriginScalesCenterForDifferentSize() {
        let rect = NSRect(x: 200, y: 450, width: 100, height: 100)  // center (250, 500)
        let result = ScreenRestorationUtils.mapOrigin(
            of: rect,
            from: NSRect(x: 0, y: 0, width: 1000, height: 1000),
            to: NSRect(x: 100, y: 0, width: 2000, height: 1000)
        )
        // center' = (100 + 0.25 * 2000, 0 + 0.5 * 1000) = (600, 500)
        #expect(abs(result.x - 550) < Self.tol)
        #expect(abs(result.y - 450) < Self.tol)
    }

    @Test("mapOrigin: 写像して戻すと元の位置に一致する（往復で誤差が蓄積しない）")
    func mapOriginRoundTrip() {
        let rect = NSRect(x: 123.4, y: -567.8, width: 400, height: 800)
        let frameA = NSRect(x: -1440, y: -674, width: 1440, height: 2560)
        let frameB = NSRect(x: 0, y: 0, width: 1440, height: 2560)
        let mapped = ScreenRestorationUtils.mapOrigin(of: rect, from: frameA, to: frameB)
        let back = ScreenRestorationUtils.mapOrigin(
            of: NSRect(origin: mapped, size: rect.size), from: frameB, to: frameA
        )
        #expect(abs(back.x - rect.minX) < Self.tol)
        #expect(abs(back.y - rect.minY) < Self.tol)
    }

    @Test("indexOfLargestOverlap: 重なり面積が最大のスクリーンを選ぶ")
    func indexOfLargestOverlapPicksLargest() {
        let rect = Self.largePortraitState(anchor: nil).frame
        let index = ScreenRestorationUtils.indexOfLargestOverlap(
            for: rect, in: Self.normalScreens.map(\.frame)
        )
        #expect(index == 1)  // 縦画面
    }

    @Test("indexOfLargestOverlap: どのスクリーンとも重ならなければ nil")
    func indexOfLargestOverlapReturnsNilWhenNoOverlap() {
        let index = ScreenRestorationUtils.indexOfLargestOverlap(
            for: NSRect(x: 99_999, y: 99_999, width: 10, height: 10),
            in: Self.normalScreens.map(\.frame)
        )
        #expect(index == nil)
    }

    // MARK: - DisplayAnchor

    @Test("DisplayAnchor.make: 大きくはみ出した画像は最も重なる縦画面にアンカーされる")
    func anchorMakeUsesLargestOverlap() throws {
        let anchor = try #require(
            DisplayAnchor.make(for: Self.largePortraitState(anchor: nil).frame, screens: Self.normalScreens)
        )
        #expect(anchor == Self.portraitAnchor)
    }

    @Test("DisplayAnchor.make: UUID が取れないスクリーンではアンカーを作らない")
    func anchorMakeReturnsNilWithoutUUID() {
        let screens = [ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080), displayID: 1, isMain: true)]
        #expect(DisplayAnchor.make(for: NSRect(x: 0, y: 0, width: 100, height: 100), screens: screens) == nil)
    }

    // MARK: - WindowState Codable

    @Test("WindowState: アンカー付きで JSON ラウンドトリップできる")
    func encodeDecodeWithAnchor() throws {
        let state = Self.largePortraitState(anchor: Self.portraitAnchor)
        let data = try JSONEncoder().encode([state])
        let decoded = try JSONDecoder().decode([WindowState].self, from: data)
        #expect(decoded == [state])
    }

    @Test("WindowState: アンカーのない旧形式 JSON も読み込める")
    func decodeLegacyWithoutAnchor() throws {
        let json = """
        [{"imageName":"default","originX":10,"originY":20,"width":300,"height":600,
          "isFlippedHorizontally":false,"windowId":3}]
        """
        let decoded = try JSONDecoder().decode([WindowState].self, from: Data(json.utf8))
        let state = try #require(decoded.first)
        #expect(state.displayAnchor == nil)
        #expect(state.windowId == 3)
    }

    // MARK: - resolvedForRestore

    @Test("旧形式（アンカーなし）: 一時構成では細い帯だけ見える位置でも補正されない（不具合の再現）")
    func legacyRestoreKeepsMostlyOffscreenPosition() {
        let resolution = Self.largePortraitState(anchor: nil).resolvedForRestore(on: Self.transientScreens)
        #expect(resolution.anchor == .unanchored)
        #expect(!resolution.wasAdjusted)
        // 縦画面(0,0)との重なりは x: 0…169.8 の細い帯だけ
        let visible = resolution.state.frame.intersection(Self.transientScreens[0].frame)
        #expect(visible.width < 200)
    }

    @Test("アンカー復元: 起動直後の一時構成でも縦画面上の見た目の位置を保つ")
    func anchoredRestoreKeepsPositionOnTransientLayout() {
        let resolution = Self.largePortraitState(anchor: Self.portraitAnchor)
            .resolvedForRestore(on: Self.transientScreens)
        #expect(resolution.anchor == .matched)
        #expect(!resolution.wasAdjusted)
        #expect(abs(resolution.state.originX - -198.8348114611422) < Self.tol)
        #expect(abs(resolution.state.originY - -1720.7866163287017) < Self.tol)
        // 縦画面を幅いっぱいに覆う（元の見た目と同じ）
        let visible = resolution.state.frame.intersection(Self.transientScreens[0].frame)
        #expect(abs(visible.width - 1440) < Self.tol)
        #expect(abs(visible.height - 2560) < Self.tol)
        // アンカーは現在のスクリーンフレームに更新される
        #expect(resolution.state.displayAnchor?.screenFrame == Self.transientScreens[0].frame)
    }

    @Test("アンカー復元: 一時構成→通常構成と2段階で写像しても元の座標に戻る")
    func anchoredRestoreReturnsToOriginalAfterLayoutSettles() {
        let original = Self.largePortraitState(anchor: Self.portraitAnchor)
        let transient = original.resolvedForRestore(on: Self.transientScreens).state
        let settled = transient.resolvedForRestore(on: Self.normalScreens).state
        #expect(abs(settled.originX - original.originX) < Self.tol)
        #expect(abs(settled.originY - original.originY) < Self.tol)
    }

    @Test("アンカー復元: 意図的に画面外へはみ出した配置をクランプしない")
    func anchoredRestoreDoesNotClampIntentionalOverflow() {
        let original = Self.largePortraitState(anchor: Self.portraitAnchor)
        let resolution = original.resolvedForRestore(on: Self.normalScreens)
        #expect(resolution.anchor == .matched)
        #expect(abs(resolution.state.originX - original.originX) < Self.tol)
        #expect(abs(resolution.state.originY - original.originY) < Self.tol)
    }

    @Test("アンカー復元: ディスプレイ未接続なら displayMissing を返しグローバル座標で仮配置する")
    func anchoredRestoreReportsMissingDisplay() {
        let screens = [Self.normalScreens[0]]
        let state = Self.makeState(windowId: 1, originX: -1000, originY: 500)
            .withPosition(originX: -1000, originY: 500, displayAnchor: Self.portraitAnchor)
        let resolution = state.resolvedForRestore(on: screens)
        #expect(resolution.anchor == .displayMissing)
        // 見えない位置なのでメイン画面中央へ退避
        #expect(resolution.wasAdjusted)
        #expect(abs(resolution.state.originX - (1504 - 150)) < Self.tol)
    }

    // MARK: - Persistence

    @Test("preservingPosition: 位置とアンカーだけ意図した値を使い、他の属性は現在値を保つ")
    func preservingPositionMergesOnlyPosition() {
        let current = Self.makeState(windowId: 1, originX: 1354, originY: 546, opacity: 0.5)
        let intended = Self.makeState(windowId: 1, originX: -1300, originY: 1400)
            .withPosition(originX: -1300, originY: 1400, displayAnchor: Self.portraitAnchor)
        let merged = current.preservingPosition(of: intended)
        #expect(abs(merged.originX - -1300) < Self.tol)
        #expect(abs(merged.originY - 1400) < Self.tol)
        #expect(merged.displayAnchor == Self.portraitAnchor)
        #expect(abs(merged.opacityLevel - 0.5) < Self.tol)
    }

    @Test("persistableStates: 一時退避中のウィンドウだけ意図した位置で保存する")
    func persistableStatesUsesIntendedPositions() {
        let current = [
            Self.makeState(windowId: 1, originX: 1354, originY: 546),
            Self.makeState(windowId: 2, originX: 10, originY: 20),
        ]
        let intended = [1: Self.makeState(windowId: 1, originX: -1300, originY: 1400)]
        #expect(AppDelegate.persistableStates(current: current, intendedPositions: [:]) == current)
        let result = AppDelegate.persistableStates(current: current, intendedPositions: intended)
        #expect(abs(result[0].originX - -1300) < Self.tol)
        #expect(abs(result[1].originX - 10) < Self.tol)
        #expect(result.map(\.windowId) == [1, 2])
    }

    @Test(
        "isScreenConfigurationSettling: 復元中・画面構成変更直後は保存を見送る",
        arguments: [
            (nil as TimeInterval?, false, false),
            (nil, true, true),
            (3, false, true),
            (10, false, false),
            (60, false, false),
        ]
    )
    func screenConfigurationSettling(secondsSinceChange: TimeInterval?, isRestoring: Bool, expected: Bool) {
        let now = Date()
        let result = AppDelegate.isScreenConfigurationSettling(
            now: now,
            lastScreenChangeAt: secondsSinceChange.map { now.addingTimeInterval(-$0) },
            settleInterval: 10,
            isRestoring: isRestoring
        )
        #expect(result == expected)
    }

    // MARK: - Terminate

    @Test("terminateReply: 通常の終了要求はキャンセルする")
    func terminateReplyCancelsOrdinaryQuit() {
        #expect(AppDelegate.terminateReply(shouldTerminate: false, isInstallingUpdate: false, quitReason: nil) == .terminateCancel)
        #expect(
            AppDelegate.terminateReply(
                shouldTerminate: false, isInstallingUpdate: false, quitReason: OSType(kAEQuitApplication)
            ) == .terminateCancel
        )
    }

    @Test(
        "terminateReply: ログアウト・再起動・システム終了では終了を許可する（状態が保存される）",
        arguments: [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown]
    )
    func terminateReplyAllowsSystemQuit(reason: UInt32) {
        let reply = AppDelegate.terminateReply(
            shouldTerminate: false, isInstallingUpdate: false, quitReason: OSType(reason)
        )
        #expect(reply == .terminateNow)
    }

    @Test("terminateReply: willPowerOff の直後は終了理由が取れない終了要求も許可する")
    func terminateReplyAllowsQuitRightAfterPowerOff() {
        let requestedAt = Date()
        let reply = AppDelegate.terminateReply(
            shouldTerminate: false, isInstallingUpdate: false, quitReason: nil,
            powerOffRequestedAt: requestedAt, now: requestedAt.addingTimeInterval(1)
        )
        #expect(reply == .terminateNow)
    }

    @Test("terminateReply: ログアウトがキャンセルされた後は終了ガードが元に戻る")
    func terminateReplyCancelsLongAfterCancelledPowerOff() {
        let requestedAt = Date()
        let oneHour: TimeInterval = 3600
        let reply = AppDelegate.terminateReply(
            shouldTerminate: false, isInstallingUpdate: false, quitReason: OSType(kAEQuitApplication),
            powerOffRequestedAt: requestedAt, now: requestedAt.addingTimeInterval(oneHour)
        )
        #expect(reply == .terminateCancel)
    }

    @Test("terminateReply: 明示的な終了・アップデート中は従来どおり終了する")
    func terminateReplyAllowsExplicitQuit() {
        #expect(AppDelegate.terminateReply(shouldTerminate: true, isInstallingUpdate: false, quitReason: nil) == .terminateNow)
        #expect(AppDelegate.terminateReply(shouldTerminate: false, isInstallingUpdate: true, quitReason: nil) == .terminateNow)
    }

    // MARK: - Pending / Launch Context

    @Test("restorableEntries: アンカーの UUID が接続されたら displayID が変わっていても復元対象になる")
    func restorableEntriesMatchesByAnchorUUID() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = ScreenRestorationManager(baseDirectory: directory)
        let state = Self.largePortraitState(anchor: Self.portraitAnchor)
        manager.addPending(
            windowId: 145, originalState: state, displayID: AppConstants.unknownDisplayID
        )
        #expect(manager.restorableEntries(screens: [Self.normalScreens[0]]).isEmpty)
        let matches = manager.restorableEntries(screens: Self.normalScreens)
        #expect(matches.map { $0.entry.windowId } == [145])
        #expect(matches.first?.screen.displayUUID == Self.portraitAnchor.displayUUID)
        #expect(manager.isPending(windowId: 145))
        #expect(!manager.isPending(windowId: 1))
    }

    @Test("userGeometryTriggers: 位置・大きさが変わる操作だけが自動復元の対象から外す契機になる")
    func userGeometryTriggersCoverGeometryChangesOnly() {
        let triggers = AppDelegate.userGeometryTriggers
        for trigger: AppConstants.SnapshotTrigger in [.position, .size, .reset, .crop, .rotation] {
            #expect(triggers.contains(trigger))
        }
        for trigger: AppConstants.SnapshotTrigger in [.launch, .opacity, .flip, .ghost, .hidden, .zorder, .windowAdd] {
            #expect(!triggers.contains(trigger))
        }
    }

    @Test("LaunchRestorationContext: 手動で動かしたウィンドウを外し、空になったら非アクティブになる")
    func launchContextRelease() {
        var context = LaunchRestorationContext()
        context.states = [1: Self.makeState(windowId: 1, originX: 0, originY: 0),
                          2: Self.makeState(windowId: 2, originX: 0, originY: 0)]
        #expect(context.isActive)
        context.release(windowId: 1)
        #expect(context.isActive)
        #expect(context.states.keys.sorted() == [2])
        context.release(windowId: 2)
        #expect(!context.isActive)
    }

    @Test("LaunchRestorationContext: アンカーのディスプレイが未接続のウィンドウだけを返す")
    func launchContextWindowIdsWithMissingDisplay() {
        var context = LaunchRestorationContext()
        let mainAnchor = DisplayAnchor(displayUUID: Self.mainUUID, screenFrame: Self.normalScreens[0].frame)
        context.states = [
            145: Self.largePortraitState(anchor: Self.portraitAnchor),
            2: Self.makeState(windowId: 2, originX: 100, originY: 100)
                .withPosition(originX: 100, originY: 100, displayAnchor: mainAnchor),
        ]
        #expect(context.windowIdsWithMissingDisplay(on: Self.normalScreens).isEmpty)
        #expect(context.windowIdsWithMissingDisplay(on: [Self.normalScreens[0]]) == [145])
        #expect(context.windowIdsWithMissingDisplay(on: [Self.normalScreens[1]]) == [2])
    }
}
