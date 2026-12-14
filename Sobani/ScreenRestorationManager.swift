import AppKit
import os.log

// MARK: - Pending Restoration

/// モニター切断・スリープ復帰で元の位置へ戻せなかったウィンドウの、意図した位置の記録。
///
/// 旧形式の JSON に含まれる退避先の座標（`adjustedOriginX` / `adjustedOriginY`）は使われていなかったため
/// 保持しない（デコード時は無視される）。
struct PendingRestoration: Codable, Sendable, Equatable {
    let windowId: Int
    let originalState: WindowState
    let displayID: CGDirectDisplayID
    /// 期限判定の起点。スリープしていた時間は `ScreenRestorationManager.resumeExpiry()` で後ろへずらす
    var createdAt: Date
    // 本体の保存ファイルには元の位置が入るため、終了中に期限が切れた場合の退避先を別に残す。
    var fallbackOrigin: CGPoint?
    let preSleepScreenFrame: NSRect?

    private enum CodingKeys: String, CodingKey {
        case windowId, originalState, displayID, createdAt, fallbackOrigin
        case screenFrameX, screenFrameY, screenFrameWidth, screenFrameHeight
    }

    init(
        windowId: Int, originalState: WindowState, displayID: CGDirectDisplayID, createdAt: Date,
        preSleepScreenFrame: NSRect? = nil
    ) {
        self.windowId = windowId
        self.originalState = originalState
        self.displayID = displayID
        self.createdAt = createdAt
        self.preSleepScreenFrame = preSleepScreenFrame
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windowId = try container.decode(Int.self, forKey: .windowId)
        originalState = try container.decode(WindowState.self, forKey: .originalState)
        displayID = try container.decode(CGDirectDisplayID.self, forKey: .displayID)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        fallbackOrigin = try container.decodeIfPresent(CGPoint.self, forKey: .fallbackOrigin)
        if let x = try container.decodeIfPresent(CGFloat.self, forKey: .screenFrameX),
           let y = try container.decodeIfPresent(CGFloat.self, forKey: .screenFrameY),
           let w = try container.decodeIfPresent(CGFloat.self, forKey: .screenFrameWidth),
           let h = try container.decodeIfPresent(CGFloat.self, forKey: .screenFrameHeight) {
            preSleepScreenFrame = NSRect(x: x, y: y, width: w, height: h)
        } else {
            preSleepScreenFrame = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windowId, forKey: .windowId)
        try container.encode(originalState, forKey: .originalState)
        try container.encode(displayID, forKey: .displayID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(fallbackOrigin, forKey: .fallbackOrigin)
        try container.encodeIfPresent(preSleepScreenFrame?.origin.x, forKey: .screenFrameX)
        try container.encodeIfPresent(preSleepScreenFrame?.origin.y, forKey: .screenFrameY)
        try container.encodeIfPresent(preSleepScreenFrame?.size.width, forKey: .screenFrameWidth)
        try container.encodeIfPresent(preSleepScreenFrame?.size.height, forKey: .screenFrameHeight)
    }
}

// MARK: - Screen Restoration Manager

@MainActor
final class ScreenRestorationManager {
    /// ペンディングエントリの有効期限（秒）。モニターが戻らないまま期限を過ぎたエントリは復元せず破棄する
    static let defaultTimeout: TimeInterval = 300

    private let logger = Logger(category: "ScreenRestorationManager")
    private(set) var pendingRestorations: [PendingRestoration] = []
    private var savedPending: [PendingRestoration]?
    private var initialPending: [PendingRestoration] = []
    private let timeout: TimeInterval
    /// スリープ開始時刻（スリープ中の経過時間を期限に含めないため）
    private var expirySuspendedAt: Date?
    let pendingFileURL: URL?
    var currentDate: @Sendable () -> Date = { Date() }

    init(timeout: TimeInterval = ScreenRestorationManager.defaultTimeout, baseDirectory: URL? = nil) {
        self.timeout = timeout
        if let appDir = AppSupportDirectory.url(baseDirectory: baseDirectory, logger: logger) {
            self.pendingFileURL = appDir.appendingPathComponent("pending_restorations.json")
        } else {
            self.pendingFileURL = nil
        }
    }

    var hasPending: Bool {
        return !pendingRestorations.isEmpty
    }

    func addPending(
        windowId: Int, originalState: WindowState, displayID: CGDirectDisplayID,
        preSleepScreenFrame: NSRect? = nil
    ) {
        var createdAt: Date?
        pendingRestorations.removeAll { entry in
            guard entry.windowId == windowId else { return false }
            createdAt = createdAt ?? entry.createdAt
            return true
        }
        // 非有限値が 1 つでもあると JSON エンコードが失敗し、キュー全体が保存されなくなるため補正しておく
        let entry = PendingRestoration(
            windowId: windowId,
            originalState: originalState.sanitizedForPersistence(),
            displayID: displayID,
            createdAt: createdAt ?? currentDate(),
            preSleepScreenFrame: preSleepScreenFrame
        )
        pendingRestorations.append(entry)
    }

    func isPending(windowId: Int) -> Bool {
        pendingRestorations.contains { $0.windowId == windowId }
    }

    func removePending(windowId: Int) {
        pendingRestorations.removeAll { $0.windowId == windowId }
    }

    func removePending(windowIds: Set<Int>) {
        pendingRestorations.removeAll { windowIds.contains($0.windowId) }
    }

    func clearAllPending() {
        pendingRestorations.removeAll()
        expirySuspendedAt = nil
    }

    func purgeExpired() {
        // スリープ中は停止時刻を基準に判定し、resumeExpiry() 前の誤期限切れを防ぐ
        let referenceDate = expirySuspendedAt ?? currentDate()
        pendingRestorations.removeAll { referenceDate.timeIntervalSince($0.createdAt) > timeout }
    }

    /// スリープ開始時に呼ぶ。`resumeExpiry()` までの経過時間は期限に含めない。
    func suspendExpiry() {
        guard expirySuspendedAt == nil else { return }
        expirySuspendedAt = currentDate()
    }

    /// スリープ復帰時に呼ぶ。スリープしていた時間だけ各エントリの期限の起点を後ろへずらす。
    func resumeExpiry() {
        guard let suspendedAt = expirySuspendedAt else { return }
        expirySuspendedAt = nil
        let suspendedDuration = currentDate().timeIntervalSince(suspendedAt)
        guard suspendedDuration > 0 else { return }
        for index in pendingRestorations.indices where pendingRestorations[index].createdAt <= suspendedAt {
            pendingRestorations[index].createdAt += suspendedDuration
        }
        // 「保存せずに終了」で戻す起動時の保留期限にもスリープ時間を含めない。
        for index in initialPending.indices {
            initialPending[index].createdAt += suspendedDuration
        }
    }

    /// 期限切れを除去したうえで、指定のスクリーン構成で元の位置へ復元できるエントリを返す。
    func restorableEntries(screens: [ScreenInfo]) -> [(entry: PendingRestoration, screen: ScreenInfo)] {
        purgeExpired()
        return pendingRestorations.compactMap { entry in
            let state = entry.originalState
            // アンカーがあるときは、同じ位置に接続された別のモニターでは復元しない。
            if let uuid = state.displayAnchor?.displayUUID {
                return screens.first { $0.displayUUID == uuid }.map { (entry, $0) }
            }
            let search = ScreenRestorationUtils.PendingScreenSearch(
                displayID: entry.displayID, savedScreenFrame: entry.preSleepScreenFrame,
                originalRect: state.displayFrame, unknownDisplayID: AppConstants.unknownDisplayID
            )
            return ScreenRestorationUtils.findTargetScreenForPending(
                search, availableScreens: screens, tolerance: AppConstants.screenMatchTolerance
            ).map { (entry, $0) }
        }
    }

    @discardableResult
    func savePending(restoringInitial: Bool = false) -> Bool {
        // 起動時の本体は退避前の位置を持つ。期限切れでも次回の loadPending が退避先を必要とする。
        if !restoringInitial { purgeExpired() }
        let entries = restoringInitial ? initialPending : pendingRestorations
        guard savedPending != entries else { return true }
        guard let url = pendingFileURL, JSONPersistence.save(
            entries, to: url, logger: logger,
            errorMessage: "Failed to save pending restorations"
        ) else { return false }
        savedPending = entries
        return true
    }

    func recordFallbackOrigins(_ current: [WindowState]) {
        guard !pendingRestorations.isEmpty else { return }
        let origins = Dictionary(current.lazy.map { ($0.windowId, $0.frame.origin) }, uniquingKeysWith: { first, _ in first })
        for index in pendingRestorations.indices {
            let id = pendingRestorations[index].windowId
            if let origin = origins[id], origin.x.isFinite, origin.y.isFinite {
                pendingRestorations[index].fallbackOrigin = origin
            }
        }
    }

    @discardableResult
    func loadPending(matching states: [WindowState]? = nil, screens: [ScreenInfo] = ScreenInfo.current()) -> [WindowState] {
        guard let url = pendingFileURL else { return states ?? [] }
        guard let loaded = JSONPersistence.load(
            [PendingRestoration].self,
            from: url,
            logger: logger,
            notFoundMessage: "No pending restorations found",
            errorMessage: "Failed to decode pending restorations"
        ) else { return states ?? [] }
        pendingRestorations = loaded
        savedPending = loaded
        if let states, !loaded.isEmpty {
            // 配置と退避情報は別ファイル。保存の途中で終了した場合は、新しい配置を優先する。
            let byID = Dictionary(grouping: states.indices, by: { states[$0].windowId })
            pendingRestorations.removeAll { entry in
                guard let matches = byID[entry.windowId], matches.count == 1, let index = matches.first else { return true }
                let state = states[index]
                return state.hasDifferentOrigin(from: entry.originalState)
                    || state.displayAnchor != entry.originalState.displayAnchor
            }
        }
        let matched = pendingRestorations
        purgeExpired()
        initialPending = pendingRestorations
        guard let states, matched.count != pendingRestorations.count else { return states ?? [] }
        // 同じ ID が重複した旧データでは有効な保留を優先する。
        var expiredIndices = Dictionary(matched.indices.lazy.map { (matched[$0].windowId, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in pendingRestorations { expiredIndices.removeValue(forKey: entry.windowId) }
        return states.map { state in
            guard let index = expiredIndices[state.windowId] else { return state }
            let expired = matched[index]
            // 旧形式は退避先がないため、元の座標が画面外なら現在のメイン画面へ移す。
            let origin = expired.fallbackOrigin ?? state.frame.origin
            return state.withPosition(originX: origin.x, originY: origin.y, displayAnchor: nil)
                .adjustedToVisibleArea(on: screens)
        }
    }
}
