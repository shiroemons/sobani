import CoreGraphics
import Foundation
import Testing
@testable import Sobani

/// 保留中のウィンドウ復元エントリの追加・削除・期限切れパージ、JSON永続化のラウンドトリップ、後方互換性、スリープ前画面フレームを検証するテスト
@Suite @MainActor final class ScreenRestorationManagerTests {
    let manager: ScreenRestorationManager
    let tempDirectory: URL
    let ioManager: ScreenRestorationManager
    private static let singleScreen = [
        ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080), displayID: 1, isMain: true)
    ]

    init() throws {
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("SobaniTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        manager = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        ioManager = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeState(windowId: Int = 1, originX: CGFloat = 100, originY: CGFloat = 200) -> WindowState {
        WindowState(imageName: "テスト", originX: originX, originY: originY, width: 300, height: 400, isFlippedHorizontally: false, windowId: windowId)
    }

    // MARK: - addPending

    /// 保留エントリが正しく追加されることを検証
    @Test func addPending() {
        let state = makeState()
        manager.addPending(windowId: 1, originalState: state, displayID: 0)
        #expect(manager.pendingRestorations.count == 1)
        #expect(manager.pendingRestorations[0].windowId == 1)
        #expect(manager.pendingRestorations[0].originalState == state)
    }

    /// 同じwindowIdのエントリが上書きされることを検証
    @Test func addPendingOverwritesSameWindowId() {
        let state1 = makeState(windowId: 1, originX: 100)
        let state2 = makeState(windowId: 1, originX: 999)
        manager.addPending(windowId: 1, originalState: state1, displayID: 0)
        manager.addPending(windowId: 1, originalState: state2, displayID: 0)
        #expect(manager.pendingRestorations.count == 1)
        #expect(manager.pendingRestorations[0].originalState.originX == 999)
    }

    // MARK: - removePending

    /// 保留エントリが正しく削除されることを検証
    @Test func removePending() {
        let state = makeState()
        manager.addPending(windowId: 1, originalState: state, displayID: 0)
        manager.removePending(windowId: 1)
        #expect(manager.pendingRestorations.isEmpty)
    }

    /// 存在しないwindowIdの削除でクラッシュしないことを検証
    @Test func removePendingNonExistentDoesNotCrash() {
        manager.removePending(windowId: 999)
        #expect(manager.pendingRestorations.isEmpty)
    }

    // MARK: - hasPending

    /// 空の場合にhasPendingがfalseを返すことを検証
    @Test func hasPendingWhenEmpty() {
        #expect(!manager.hasPending)
    }

    /// エントリがある場合にhasPendingがtrueを返すことを検証
    @Test func hasPendingWhenNotEmpty() {
        let state = makeState()
        manager.addPending(windowId: 1, originalState: state, displayID: 0)
        #expect(manager.hasPending)
    }

    // MARK: - suspendExpiry / resumeExpiry

    /// スリープしていた時間が期限に含まれないことを検証
    @Test func resumeExpiryExcludesSuspendedDuration() {
        let baseDate = Date()
        manager.currentDate = { baseDate }
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 0)

        // 100 秒後にスリープし、1000 秒後に復帰（スリープ 900 秒）
        manager.currentDate = { baseDate.addingTimeInterval(100) }
        manager.suspendExpiry()
        manager.currentDate = { baseDate.addingTimeInterval(1000) }
        manager.resumeExpiry()

        // 起きていた時間は 100 + 199 = 299 秒 → 期限内
        manager.currentDate = { baseDate.addingTimeInterval(1199) }
        manager.purgeExpired()
        #expect(manager.isPending(windowId: 1))

        // 起きていた時間が 301 秒 → 期限切れ
        manager.currentDate = { baseDate.addingTimeInterval(1201) }
        manager.purgeExpired()
        #expect(!manager.hasPending)
    }

    /// suspendExpiry なしの resumeExpiry は何もしないことを検証
    @Test func resumeExpiryWithoutSuspendDoesNothing() throws {
        let baseDate = Date()
        manager.currentDate = { baseDate }
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 0)
        manager.currentDate = { baseDate.addingTimeInterval(500) }
        manager.resumeExpiry()
        let entry = try #require(manager.pendingRestorations.first)
        #expect(abs(entry.createdAt.timeIntervalSince(baseDate)) < AppConstants.floatingPointTolerance)
    }

    // MARK: - purgeExpired

    /// タイムアウト境界値でエントリの保持・パージが正しく動作することを検証
    @Test(arguments: [(0.0, true), (299.0, true), (300.0, true), (301.0, false), (600.0, false)])
    func purgeExpiredBoundary(elapsed: Double, shouldKeep: Bool) {
        let baseDate = Date()
        manager.currentDate = { baseDate }
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 0)

        manager.currentDate = { baseDate.addingTimeInterval(elapsed) }
        manager.purgeExpired()

        if shouldKeep {
            #expect(manager.pendingRestorations.count == 1)
        } else {
            #expect(manager.pendingRestorations.isEmpty)
        }
    }

    // MARK: - restorableEntries

    /// 一致するスクリーンがない場合に空配列が返されることを検証
    @Test func restorableEntriesReturnsEmptyWhenNoMatchingScreen() {
        // displayID: 999999 は実際のモニターに対応しないため、接続中スクリーンに一致しない
        let state1 = makeState(windowId: 1, originX: 100)
        let state2 = makeState(windowId: 2, originX: 200)
        manager.addPending(windowId: 1, originalState: state1, displayID: 999999)
        manager.addPending(windowId: 2, originalState: state2, displayID: 999999)
        // displayID: 999999 は実スクリーンと一致しないため空になる
        #expect(manager.restorableEntries(screens: Self.singleScreen).isEmpty)
    }

    /// restorableEntriesが期限切れエントリをパージすることを検証
    @Test func restorableEntriesCallsPurgeExpired() {
        let baseDate = Date()
        manager.currentDate = { baseDate }
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 0)
        manager.currentDate = { baseDate.addingTimeInterval(301) }
        let results = manager.restorableEntries(screens: Self.singleScreen)
        #expect(results.isEmpty)
        #expect(manager.pendingRestorations.isEmpty)
    }

    /// 実スクリーンに存在しないdisplayIDで空が返されることを検証
    @Test func restorableEntriesWithKnownDisplayIDNotMatching() {
        // displayID が非0で実スクリーンに存在しない場合は空
        let state = makeState(windowId: 1, originX: 100, originY: 200)
        manager.addPending(windowId: 1, originalState: state, displayID: 999999)
        #expect(manager.restorableEntries(screens: Self.singleScreen).isEmpty)
    }

    /// displayID 0かつ画面外位置で復元対象にならないことを検証
    @Test func restorableEntriesWithZeroDisplayIDAndInvisiblePosition() {
        // displayID: 0（スリープなし切断）かつ画面外の位置 → 空（元の位置がまだ不可視）
        let state = makeState(windowId: 1, originX: -99999, originY: -99999)
        manager.addPending(windowId: 1, originalState: state, displayID: 0)
        // 元の位置が不可視のため、復元対象にならない
        #expect(manager.restorableEntries(screens: Self.singleScreen).isEmpty)
    }

    // MARK: - Persistence

    @Test func pendingTargetsRespectVisibilityAndMatchReconnectedScreenByFrame() {
        let screens = Self.singleScreen
        manager.addPending(windowId: 1, originalState: makeState(originX: 1919), displayID: 0)
        manager.addPending(windowId: 2, originalState: makeState(windowId: 2), displayID: 42, preSleepScreenFrame: screens[0].frame)
        manager.addPending(windowId: 3, originalState: makeState(windowId: 3), displayID: 0)
        let matches = manager.restorableEntries(screens: screens)
        #expect(matches.map { $0.entry.windowId } == [2, 3])
        #expect(matches.map { $0.screen.displayID } == [1, 1])
        manager.removePending(windowIds: [2, 3])
        #expect(manager.pendingRestorations.map(\.windowId) == [1])
    }

    @Test func expiredWhileClosedDoesNotQueueMissingDisplayAgain() {
        let start = Date()
        manager.currentDate = { start }
        var original = makeState(originX: 2500)
        original.displayAnchor = DisplayAnchor(displayUUID: "external", screenFrame: Self.singleScreen[0].frame)
        manager.addPending(windowId: 1, originalState: original, displayID: 42)
        manager.recordFallbackOrigins([makeState(originX: 350)])
        manager.savePending()

        ioManager.currentDate = { start.addingTimeInterval(301) }
        let screens = Self.singleScreen
        let states = ioManager.loadPending(matching: [original], screens: screens)
        #expect(states == [makeState(originX: 350)])
        let delegate = AppDelegate()
        delegate.restoreWindows(states, screens: screens)
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        #expect(!delegate.screenRestorationManager.hasPending)
        #expect(!delegate.launchContext.isActive)
    }

    @Test func resumingPendingDoesNotRestartExpiry() {
        let start = Date()
        manager.currentDate = { start }
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        manager.savePending()
        ioManager.currentDate = { start.addingTimeInterval(200) }
        ioManager.loadPending()
        ioManager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        ioManager.currentDate = { start.addingTimeInterval(301) }
        ioManager.savePending()
        #expect(!ioManager.hasPending)
        manager.loadPending()
        #expect(!manager.hasPending)
    }

    @Test func manualMoveCancelsPendingAndWakeRestoration() {
        let delegate = AppDelegate()
        delegate.screenRestorationManager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        delegate.wakeContext.states[1] = makeState()
        delegate.screenSnapshot.states[1] = makeState()
        #expect(delegate.wakeContext.isRestoring)
        delegate.wakeContext.isActive = true
        delegate.releaseAutomaticRestoration(windowId: 1)
        #expect(!delegate.wakeContext.isRestoring)
        #expect(delegate.screenSnapshot.states[1] == nil)
        #expect(!delegate.screenRestorationManager.hasPending)
    }

    @Test func launchIgnoresStaleQueueAfterInterruptedSave() {
        for id in 1...3 {
            manager.addPending(windowId: id, originalState: makeState(windowId: id), displayID: 42)
        }
        manager.savePending()
        ioManager.loadPending(matching: [makeState(windowId: 1, originX: 999), makeState(windowId: 2)])
        #expect(ioManager.pendingRestorations.map(\.windowId) == [2])
    }

    @Test func onlyExpiredUnambiguousWindowsUseFallbackAtLaunch() throws {
        let start = Date()
        let first = makeState(windowId: 1, originX: 2300)
        let second = makeState(windowId: 2, originX: 2400)
        let duplicate = makeState(windowId: 3, originX: 2500)
        manager.currentDate = { start }
        manager.addPending(windowId: 1, originalState: first, displayID: 42)
        manager.addPending(windowId: 3, originalState: duplicate, displayID: 42)
        manager.currentDate = { start.addingTimeInterval(100) }
        manager.addPending(windowId: 2, originalState: second, displayID: 42)
        let fallback = makeState(windowId: 1, originX: 350)
        manager.recordFallbackOrigins([fallback, makeState(windowId: 2), makeState(windowId: 3)])
        try #require(manager.savePending())

        ioManager.currentDate = { start.addingTimeInterval(301) }
        let states = ioManager.loadPending(matching: [second, duplicate, first, duplicate], screens: Self.singleScreen)
        #expect(states == [second, duplicate, fallback, duplicate])
        #expect(ioManager.pendingRestorations.map(\.windowId) == [2])
    }

    /// 保留ファイルのURLがpending_restorations.jsonであることを検証
    @Test func pendingFileURL() {
        let url = ioManager.pendingFileURL
        #expect(url != nil)
        #expect(url?.lastPathComponent == "pending_restorations.json")
    }

    /// 保存と読み込みのラウンドトリップが正しく動作することを検証
    @Test func saveAndLoadRoundTrip() {
        let state = makeState(windowId: 1, originX: 100, originY: 200)
        ioManager.addPending(windowId: 1, originalState: state, displayID: 42)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations.count == 1)
        let entry = loader.pendingRestorations[0]
        #expect(entry.windowId == 1)
        #expect(entry.originalState == state)
        #expect(entry.displayID == 42)
    }

    /// 複数エントリの保存と読み込みが正しく動作することを検証
    @Test func saveAndLoadMultipleEntries() {
        let state1 = makeState(windowId: 1, originX: 100)
        let state2 = makeState(windowId: 2, originX: 200)
        ioManager.addPending(windowId: 1, originalState: state1, displayID: 10)
        ioManager.addPending(windowId: 2, originalState: state2, displayID: 20)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations.count == 2)
    }

    /// ファイル未存在時に空キューで読み込めることを検証
    @Test func loadPendingWhenFileDoesNotExist() {
        // ファイルなしでクラッシュせず、空キューになる
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations.isEmpty)
    }

    /// 破損JSONで空キューが返されクラッシュしないことを検証
    @Test func loadPendingWithCorruptedJSON() throws {
        let url = try #require(ioManager.pendingFileURL)
        try Data("not valid json".utf8).write(to: url, options: .atomic)

        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations.isEmpty)
    }

    /// 読み込み時に期限切れエントリがパージされることを検証
    @Test func loadPendingPurgesExpiredEntries() {
        let baseDate = Date()
        ioManager.currentDate = { baseDate }
        let state = makeState(windowId: 1)
        ioManager.addPending(windowId: 1, originalState: state, displayID: 0)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.currentDate = { baseDate.addingTimeInterval(301) }
        loader.loadPending()
        #expect(loader.pendingRestorations.isEmpty)
    }

    /// 起動時のaddPendingが読み込み済みエントリを上書きすることを検証
    @Test func startupEntryOverwritesLoadedEntry() {
        // 起動時のaddPendingが読み込んだエントリを上書きする
        let stateOld = makeState(windowId: 1, originX: 100)
        ioManager.addPending(windowId: 1, originalState: stateOld, displayID: 0)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        // 起動時に新しいエントリで上書き
        let stateNew = makeState(windowId: 1, originX: 999)
        loader.addPending(windowId: 1, originalState: stateNew, displayID: 0)

        #expect(loader.pendingRestorations.count == 1)
        #expect(loader.pendingRestorations[0].originalState.originX == 999)
    }

}

extension WindowSessionTests {
    @Test func duplicatePendingEntriesRestoreTheFirstPositionOnly() throws {
        let screen = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), displayID: 1, isMain: true)
        session.restoreWindows([state()], screens: [screen], images: images)
        let window = try #require(session.imageWindow(forWindowId: 1))
        let manager = session.screenRestorationManager
        let file = try #require(manager.pendingFileURL)
        let entries = [250, 500].map { x in
            PendingRestoration(windowId: 1, originalState: state(x: CGFloat(x)), displayID: 1, createdAt: Date())
        }
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        manager.loadPending()
        session.attemptPendingRestorations(screens: [screen])
        #expect(window.imageFrameInScreen.origin == entries[0].originalState.frame.origin)
        #expect(!manager.hasPending)
    }

    @Test func unnamedScreensKeepSeparateFramesAcrossWake() throws {
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let left = ScreenInfo(frame: frame, displayID: nil, isMain: true)
        let right = ScreenInfo(frame: frame.offsetBy(dx: 1200, dy: 0), displayID: nil, isMain: false)
        let states = [state(), state(id: 2, x: 1300)]
        session.restoreWindows(states, screens: [left, right], images: images)
        let first = try #require(session.imageWindow(forWindowId: 1))
        let second = try #require(session.imageWindow(forWindowId: 2))
        session.prepareForSleep(screens: [left, right])
        #expect(session.wakeContext.capturedDisplayIDs == [AppConstants.unknownDisplayID])
        second.setImageOrigin(CGPoint(x: 250, y: 100))
        session.handleDidWake()
        session.attemptWakeRestoration(screens: [right, left])
        #expect(first.imageFrameInScreen.origin == states[0].frame.origin)
        #expect(second.imageFrameInScreen.origin == states[1].frame.origin)
    }

    @Test func wakeRestoresByAnchorWhenTheDisplayNumberIsMissing() throws {
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let before = ScreenInfo(frame: frame, displayID: 1, isMain: true, displayUUID: "main")
        let shifted = ScreenInfo(frame: frame.offsetBy(dx: 1200, dy: 0), displayID: 2, isMain: true, displayUUID: "main")
        session.restoreWindows([state()], screens: [before], images: images)
        let window = try #require(session.imageWindow(forWindowId: 1))
        let origin = window.imageFrameInScreen.origin
        session.prepareForSleep(screens: [before])
        session.wakeContext.displayIDs.removeAll()
        session.handleDidWake()
        session.attemptWakeRestoration(screens: [shifted])
        #expect(window.imageFrameInScreen.origin == CGPoint(x: origin.x + 1200, y: origin.y))
        #expect(!session.screenRestorationManager.hasPending)
    }

    @Test func wakeCompletionFinishesExpiredLaunchRestoration() throws {
        let screen = ScreenInfo(
            frame: NSRect(x: 0, y: 0, width: 1200, height: 900),
            displayID: 1, isMain: true, displayUUID: "main"
        )
        var tracked = state()
        tracked.displayAnchor = DisplayAnchor(screen: screen)
        session.restoreWindows([tracked, state(id: 2, x: 250)], screens: [screen], images: images)
        let window = try #require(session.imageWindow(forWindowId: 1))
        let timer = try #require(session.launchRestoreTimer)
        session.prepareForSleep(screens: [screen])
        session.processScreenChange(screens: [screen])
        window.setImageOrigin(CGPoint(x: 400, y: 100))
        timer.fire()
        try #require(!timer.isValid)
        try #require(session.launchContext.isActive)
        try #require(session.wakeContext.states[2] != nil)

        for _ in 0...AppConstants.wakeRetryCountThreshold {
            session.attemptWakeRestoration(screens: [screen])
        }

        #expect(!session.wakeContext.isRestoring)
        #expect(!session.launchContext.isActive)
        #expect(session.launchRestoreTimer == nil)
        #expect(window.imageFrameInScreen.origin == tracked.frame.origin)
        #expect(session.screenSnapshot.states[1]?.frame.origin == tracked.frame.origin)
    }

    @Test func removingLastSleepingWindowFinishesExpiredLaunchRestoration() throws {
        let screens = ScreenInfo.current()
        let screen = try #require(screens.first { $0.displayUUID != nil })
        let tracked = state().withPosition(
            originX: screen.frame.minX + 100, originY: screen.frame.minY + 100, displayAnchor: DisplayAnchor(screen: screen)
        )
        let manual = state(id: 2).withPosition(
            originX: tracked.originX + 150, originY: tracked.originY, displayAnchor: nil
        )
        session.restoreWindows([tracked, manual], screens: screens, images: images)
        let movedWindow = try #require(session.imageWindow(forWindowId: 2))
        let timer = try #require(session.launchRestoreTimer)
        session.startWindowMonitoring()
        session.prepareForSleep(screens: screens)
        timer.fire()
        try #require(!timer.isValid)
        try #require(session.launchContext.isActive)
        try #require(session.wakeContext.states[2] != nil)

        let newOrigin = CGPoint(x: manual.originX + 150, y: manual.originY)
        movedWindow.setPositionAndSize(origin: newOrigin, size: movedWindow.imageFrameInScreen.size)

        #expect(!session.wakeContext.isRestoring)
        #expect(!session.launchContext.isActive)
        #expect(session.launchRestoreTimer == nil)
        #expect(movedWindow.imageFrameInScreen.origin == newOrigin)
        #expect(session.screenSnapshot.states[2]?.frame.origin == newOrigin)
    }

    @Test func snapshotUpdateDuringWakeKeepsLastStableSnapshot() throws {
        session.restoreWindows([state()], images: images)
        let window = try #require(session.imageWindow(forWindowId: 1))
        session.startWindowMonitoring()
        session.updateScreenSnapshot()
        let stable = try #require(session.screenSnapshot.states[1])
        session.handleWillSleep()
        session.handleDidWake()
        window.toggleFlip()
        try #require(session.snapshotDebouncer.isPending)
        try #require(!session.pendingSnapshotTriggers.isEmpty)

        session.snapshotDebouncer.flush()

        #expect(session.wakeContext.isRestoring)
        #expect(session.pendingSnapshotTriggers.isEmpty)
        #expect(session.screenSnapshot.states[1] == stable)

        for _ in 0...AppConstants.wakeRetryCountThreshold {
            session.screenChangeDebouncer.flush()
        }

        #expect(!session.wakeContext.isRestoring)
        #expect(session.screenSnapshot.states[1]?.isFlippedHorizontally == true)
    }
}

extension ScreenRestorationManagerTests {
    @Test func unavailablePendingDirectoryPreservesSuppliedStates() throws {
        let file = tempDirectory.appendingPathComponent("occupied")
        try Data().write(to: file)
        let unavailable = ScreenRestorationManager(baseDirectory: file)
        #expect(unavailable.loadPending().isEmpty)
        let states = [makeState()]
        #expect(unavailable.loadPending(matching: states) == states)
        #expect(!unavailable.savePending())
    }

    @Test func duplicateFallbackPositionsKeepTheFirstOrigin() throws {
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        manager.recordFallbackOrigins([makeState(originX: 250), makeState(originX: 500)])
        let pending = try #require(manager.pendingRestorations.first)
        #expect(pending.fallbackOrigin == CGPoint(x: 250, y: 200))
    }

    @Test func expiredLegacyEntriesWithoutFallbackUseTheVisibleAreaOnce() throws {
        let file = try #require(manager.pendingFileURL)
        let state = makeState(originX: 3200)
        let entry = PendingRestoration(windowId: 1, originalState: state, displayID: 42, createdAt: .distantPast)
        try JSONEncoder().encode([entry, entry]).write(to: file, options: .atomic)
        let result = manager.loadPending(matching: [state], screens: Self.singleScreen)
        try #require(result.count == 1)
        #expect(Self.singleScreen[0].frame.contains(result[0].frame))
        #expect(!manager.hasPending)
    }

    /// 空キューの保存で既存の保留情報が空配列に置き換わることを検証
    @Test func saveEmptyQueueProducesEmptyFile() throws {
        let url = try #require(ioManager.pendingFileURL)
        ioManager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        try #require(ioManager.savePending())
        ioManager.clearAllPending()
        try #require(ioManager.savePending())
        let entries = try JSONDecoder().decode([PendingRestoration].self, from: Data(contentsOf: url))
        #expect(entries.isEmpty)
    }

    @Test func failedPendingWriteCanBeRetriedWithFallbackOrigin() throws {
        let url = try #require(manager.pendingFileURL)
        manager.addPending(windowId: 1, originalState: makeState(), displayID: 42)
        manager.recordFallbackOrigins([makeState(originX: 350)])
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(!manager.savePending())
        try FileManager.default.removeItem(at: url)
        #expect(manager.savePending())
        #expect(manager.savePending())
        ioManager.loadPending()
        #expect(ioManager.pendingRestorations.first?.fallbackOrigin == CGPoint(x: 350, y: 200))
    }

    @Test(arguments: [299.0, 301.0])
    func quittingWithoutSavingUsesInitialFallbackAndExcludesSleep(awakeSeconds: TimeInterval) throws {
        let start = Date()
        manager.currentDate = { start }
        var original = makeState(originX: 2500)
        original.displayAnchor = DisplayAnchor(displayUUID: "external", screenFrame: Self.singleScreen[0].frame)
        manager.addPending(windowId: 1, originalState: original, displayID: 42)
        manager.recordFallbackOrigins([makeState(originX: 350)])
        try #require(manager.savePending())
        ioManager.currentDate = { start }
        let initial = ioManager.loadPending(matching: [original], screens: Self.singleScreen)
        ioManager.clearAllPending()
        try #require(ioManager.savePending())
        ioManager.suspendExpiry()
        ioManager.currentDate = { start.addingTimeInterval(600) }
        ioManager.resumeExpiry()
        let quit = start.addingTimeInterval(600 + awakeSeconds)
        ioManager.currentDate = { quit }
        try #require(ioManager.savePending(restoringInitial: true))

        manager.currentDate = { quit }
        let restored = manager.loadPending(matching: initial, screens: Self.singleScreen)
        #expect(restored == (awakeSeconds > 300 ? [makeState(originX: 350)] : [original]))
        #expect(manager.hasPending == (awakeSeconds <= 300))
    }

    /// displayIDが保存・読み込みで保持されることを検証
    @Test func displayIDPreservedAcrossSaveLoad() {
        let displayID: CGDirectDisplayID = 1234567890
        let state = makeState(windowId: 1)
        ioManager.addPending(windowId: 1, originalState: state, displayID: displayID)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations[0].displayID == displayID)
    }

    // MARK: - preSleepScreenFrame

    /// スリープ前画面フレーム付きでエントリが追加されることを検証
    @Test func addPendingWithScreenFrame() {
        let state = makeState()
        let frame = NSRect(x: 1920, y: 0, width: 2560, height: 1440)
        manager.addPending(windowId: 1, originalState: state, displayID: 42, preSleepScreenFrame: frame)
        #expect(manager.pendingRestorations.count == 1)
        #expect(manager.pendingRestorations[0].preSleepScreenFrame == frame)
    }

    /// スリープ前画面フレーム省略時にnilがデフォルトになることを検証
    @Test func addPendingWithoutScreenFrameDefaultsToNil() {
        let state = makeState()
        manager.addPending(windowId: 1, originalState: state, displayID: 42)
        #expect(manager.pendingRestorations[0].preSleepScreenFrame == nil)
    }

    /// スリープ前画面フレームが保存・読み込みで保持されることを検証
    @Test func screenFramePreservedAcrossSaveLoad() {
        let state = makeState(windowId: 1)
        let frame = NSRect(x: 1920, y: 0, width: 2560, height: 1440)
        ioManager.addPending(windowId: 1, originalState: state, displayID: 42, preSleepScreenFrame: frame)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations[0].preSleepScreenFrame == frame)
    }

    /// nilのスリープ前画面フレームが保存・読み込みで保持されることを検証
    @Test func nilScreenFramePreservedAcrossSaveLoad() {
        let state = makeState(windowId: 1)
        ioManager.addPending(windowId: 1, originalState: state, displayID: 42)
        ioManager.savePending()
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        #expect(loader.pendingRestorations[0].preSleepScreenFrame == nil)
    }

    /// screenFrameフィールドなしの旧フォーマットJSONが読み込めることを検証
    @Test func loadPendingBackwardCompatibilityWithoutScreenFrame() throws {
        // 古いフォーマット（screenFrame フィールドなし）のJSONを読み込めることを確認。
        // 旧フォーマットにある adjustedOriginX / adjustedOriginY は現在使わないため無視される
        let createdAt = Date().timeIntervalSinceReferenceDate
        let oldFormatJSON = """
        [{
          "windowId": 1,
          "originalState": {
            "imageName": "テスト", "originX": 100, "originY": 200,
            "width": 300, "height": 400, "isFlippedHorizontally": false, "windowId": 1
          },
          "displayID": 42, "adjustedOriginX": 50, "adjustedOriginY": 60, "createdAt": \(createdAt)
        }]
        """
        let url = try #require(ioManager.pendingFileURL)
        try Data(oldFormatJSON.utf8).write(to: url, options: .atomic)
        let loader = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        loader.loadPending()
        try #require(loader.pendingRestorations.count == 1)
        let restored = try #require(loader.pendingRestorations.first)
        #expect(restored.preSleepScreenFrame == nil)
        #expect(restored.originalState.originX == 100)
        #expect(restored.originalState.originY == 200)
    }

    /// suspendExpiry中はスリープ経過でpurgeExpiredが誤破棄しないことを検証
    @Test func suspendExpiryProtectsFromPurgeBeforeResume() {
        let baseDate = Date()
        let sut = ScreenRestorationManager(timeout: 300, baseDirectory: tempDirectory)
        sut.currentDate = { baseDate }

        sut.addPending(windowId: 1, originalState: makeState(windowId: 1), displayID: 10)
        sut.currentDate = { baseDate.addingTimeInterval(100) }
        sut.suspendExpiry()

        // 500秒スリープ後に resumeExpiry より先に purgeExpired が走っても期限切れにしない
        let wakeDate = baseDate.addingTimeInterval(600)
        sut.currentDate = { wakeDate }
        sut.purgeExpired()
        #expect(sut.pendingRestorations.count == 1)

        // スリープ中に新規追加されたエントリは resumeExpiry で未来時刻にシフトされない
        sut.addPending(windowId: 2, originalState: makeState(windowId: 2), displayID: 20)
        sut.resumeExpiry()
        #expect(sut.pendingRestorations.count == 2)
        let entry2 = sut.pendingRestorations.first { $0.windowId == 2 }
        #expect(entry2?.createdAt == wakeDate)
    }
}
