import Cocoa

/// スリープ復帰時のウィンドウ復元に必要な状態を集約する構造体
struct WakeRestorationContext: Sendable {
    var states: [Int: WindowState] = [:]
    var displayIDs: [Int: CGDirectDisplayID] = [:]
    var screenFrames: [CGDirectDisplayID: NSRect] = [:]
    private var unidentifiedFrames: [Int: NSRect] = [:]
    var windowOrigins: [Int: NSPoint] = [:]
    var isActive: Bool = false
    var retryCount: Int = 0
    var isRestoring: Bool { isActive || !states.isEmpty }

    var capturedDisplayIDs: Set<CGDirectDisplayID> {
        var ids = Set(screenFrames.keys)
        if !unidentifiedFrames.isEmpty { ids.insert(AppConstants.unknownDisplayID) }
        return ids
    }

    func displayID(for windowId: Int) -> CGDirectDisplayID {
        displayIDs[windowId] ?? AppConstants.unknownDisplayID
    }

    struct DisplayResolution {
        let id: CGDirectDisplayID
        let frame: NSRect?
        let target: ScreenInfo?
    }

    func screenFrame(for windowId: Int, displayID: CGDirectDisplayID) -> NSRect? {
        displayID == AppConstants.unknownDisplayID ? unidentifiedFrames[windowId] : screenFrames[displayID]
    }

    func resolveDisplay(for state: WindowState, on screens: [ScreenInfo]) -> DisplayResolution {
        let id = displayID(for: state.windowId)
        let frame = state.displayAnchor?.screenFrame ?? screenFrame(for: state.windowId, displayID: id)
        let target = ScreenRestorationUtils.findTargetScreen(
            savedDisplayID: id, savedDisplayUUID: state.displayAnchor?.displayUUID,
            savedScreenFrame: frame, availableScreens: screens, tolerance: AppConstants.screenMatchTolerance
        )
        return DisplayResolution(id: id, frame: frame, target: target)
    }

    enum NextStep {
        case retry
        case finish
        case queueMissing
    }

    mutating func recordAttempt(restoredAll: Bool) -> NextStep {
        retryCount += 1
        if restoredAll {
            // macOS が後から再配置することがあるため、成功時にも数回は再適用する。
            return retryCount <= AppConstants.wakeRetryCountThreshold ? .retry : .finish
        }
        return retryCount < AppConstants.wakeRetryMaxAttempts ? .retry : .queueMissing
    }

    mutating func clear() {
        self = Self()
    }

    @MainActor mutating func capture(_ window: ImageWindow, screens: [ScreenInfo]) {
        let frame = window.window.frame
        guard let index = ScreenRestorationUtils.indexOfLargestOverlap(for: frame, in: screens.lazy.map(\.frame)) else { return }
        let screen = screens[index]
        states[window.windowId] = WindowStateManager.captureState(from: window, displayAnchor: DisplayAnchor(screen: screen))
        windowOrigins[window.windowId] = frame.origin
        displayIDs[window.windowId] = screen.displayID
        // 画面番号が不明なモニター同士で同じ辞書の項目を上書きしない。
        if screen.displayID == AppConstants.unknownDisplayID {
            unidentifiedFrames[window.windowId] = screen.frame
        } else {
            screenFrames[screen.displayID] = screen.frame
        }
    }

    /// ユーザーが動かしたウィンドウを復元対象から外す（以後のリトライでユーザーの操作を戻さない）
    mutating func release(windowId: Int) {
        states[windowId] = nil
        windowOrigins[windowId] = nil
        unidentifiedFrames[windowId] = nil
        if let id = displayIDs.removeValue(forKey: windowId), !displayIDs.values.contains(id) {
            screenFrames[id] = nil
        }
    }
}

/// 起動直後のディスプレイ構成変化に追従してアンカー復元を再試行するための状態。
///
/// ログイン直後はディスプレイの認識順でプライマリディスプレイ（グローバル座標の原点）が
/// 一時的に変わることがあり、起動時に一度配置しただけでは位置がずれる。
struct LaunchRestorationContext: Sendable {
    /// windowId → 意図した位置（アンカー付きの保存状態）
    var states: [Int: WindowState] = [:]

    /// 追従対象のウィンドウが残っている間はアクティブ
    var isActive: Bool { !states.isEmpty }

    mutating func clear() {
        self = Self()
    }

    /// ユーザーが手動で動かしたウィンドウは以後の再適用対象から外す
    mutating func release(windowId: Int) {
        states[windowId] = nil
    }

    /// アンカーのディスプレイが接続されておらず、位置を再適用できないウィンドウの ID（昇順）
    func windowIdsWithMissingDisplay(on screens: [ScreenInfo]) -> [Int] {
        let connected = Set(screens.compactMap(\.displayUUID))
        return states.compactMap { id, state -> Int? in
            guard let uuid = state.displayAnchor?.displayUUID, !connected.contains(uuid) else { return nil }
            return id
        }.sorted()
    }
}
