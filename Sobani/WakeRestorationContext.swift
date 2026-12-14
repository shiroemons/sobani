import Cocoa

/// スリープ復帰時のウィンドウ復元に必要な状態を集約する構造体
struct WakeRestorationContext: Sendable {
    var states: [Int: WindowState] = [:]
    var displayIDs: [Int: CGDirectDisplayID] = [:]
    var screenFrames: [CGDirectDisplayID: NSRect] = [:]
    var windowOrigins: [Int: NSPoint] = [:]
    var isActive: Bool = false
    var retryCount: Int = 0
    var isRestoring: Bool { isActive || !states.isEmpty }

    mutating func clear() {
        self = Self()
    }

    @MainActor mutating func capture(_ window: ImageWindow, screens: [ScreenInfo]) {
        let frame = window.window.frame
        guard let index = ScreenRestorationUtils.indexOfLargestOverlap(for: frame, in: screens.map(\.frame)) else { return }
        let screen = screens[index]
        states[window.windowId] = WindowStateManager.captureState(from: window, screens: screens)
        windowOrigins[window.windowId] = frame.origin
        displayIDs[window.windowId] = screen.displayID
        screenFrames[screen.displayID] = screen.frame
    }

    /// ユーザーが動かしたウィンドウを復元対象から外す（以後のリトライでユーザーの操作を戻さない）
    mutating func release(windowId: Int) {
        states[windowId] = nil
        windowOrigins[windowId] = nil
        if let id = displayIDs.removeValue(forKey: windowId), !displayIDs.values.contains(id) {
            screenFrames[id] = nil
        }
        if states.isEmpty { clear() }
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
        states.filter { $0.value.resolvedForRestore(on: screens).anchor == .displayMissing }
            .keys
            .sorted()
    }
}
