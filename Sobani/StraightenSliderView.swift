import Cocoa

/// iPhone風ルーラーダイヤル（-45°〜+45°）
/// 固定の黄色い中央インジケーターに対してルーラーがスクロールする
@MainActor
final class StraightenSliderView: NSView {

    // MARK: - Properties

    /// 現在の角度。外部からの同期（Undo 等）でも値をそのまま保持し、0° スナップはドラッグ・慣性の終了時だけ行う
    var angle: CGFloat = 0 {
        didSet {
            let oldAngle = oldValue
            angle = CropGeometry.clampStraightenAngle(angle)
            if !suppressesFadeTrail {
                detectCrossedTicks(from: oldAngle, to: angle)
            }
            needsDisplay = true
        }
    }

    var onAngleChanged: ((CGFloat) -> Void)?
    /// 1 回の操作（ドラッグ・慣性・スクロール）が終わったときに呼ばれる（履歴記録用）
    var onDragEnded: (() -> Void)?
    private var isDragging = false
    private var dragStartAngle: CGFloat = 0
    private var dragStartX: CGFloat = 0
    private let scrollEndDebouncer = Debouncer(delay: Debouncer.scrollEndSettleDelay)

    // Inertia
    private var inertiaVelocity: CGFloat = 0
    private var inertiaTimer: Timer?
    private var lastDragTime: TimeInterval = 0
    private var lastDragAngle: CGFloat = 0
    /// ドラッグを止めてからこの時間以上経って離した場合は慣性を付けない（止めた後の古い速度を使わない）
    private static let inertiaReleaseTimeout: TimeInterval = 0.05
    /// 1 フレームあたりの慣性速度上限（度）
    private static let maxInertiaVelocity: CGFloat = 5.0
    private static let minDragTimeDelta: TimeInterval = 0.001

    // Fade trail
    private var fadingTicks: [Int: TimeInterval] = [:]
    private var fadeTimer: Timer?
    private var suppressesFadeTrail = false
    private static let tickLabelFont = NSFont.monospacedDigitSystemFont(
        ofSize: tickLabelFontSize, weight: .regular
    )

    // MARK: - Constants

    private static let majorTickHeight: CGFloat = 14
    private static let minorTickHeight: CGFloat = 10
    private static let normalTickHeight: CGFloat = 6
    private static let majorTickWidth: CGFloat = 1.0
    private static let minorTickWidth: CGFloat = 0.75
    private static let normalTickWidth: CGFloat = 0.5
    private static let tickLabelFontSize: CGFloat = 8
    private static let tickLabelSpacing: CGFloat = 2
    private static let tickLabelAreaHeight: CGFloat = 12
    /// 慣性中に 0° へ吸着させる速度の上限（最小速度に対する倍率）
    private static let zeroSnapVelocityFactor: CGFloat = 3

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let centerX = bounds.midX
        // ルーラー目盛りエリアの垂直中心（下部に度数ラベル）
        let tickLabelHeight = Self.tickLabelAreaHeight
        let tickAreaHeight = bounds.height - tickLabelHeight
        let tickAreaMidY = tickLabelHeight + tickAreaHeight / 2

        drawTicks(context: context, centerX: centerX, centerY: tickAreaMidY)
        drawCenterIndicator(context: context, centerX: centerX, centerY: tickAreaMidY)
    }

    private func drawTicks(context: CGContext, centerX: CGFloat, centerY: CGFloat) {
        let tickSpacing = AppConstants.cropEditorRulerTickSpacing
        // 現在の角度に対応するルーラーオフセット（角度が増えるとルーラーは左へ）
        let rulerOffset = -angle * tickSpacing

        // クリッピング領域を設定してビュー外の目盛りを非表示に
        context.saveGState()
        context.clip(to: bounds)

        let minAngle = Int(AppConstants.straightenMinAngle)
        let maxAngle = Int(AppConstants.straightenMaxAngle)
        let now = CACurrentMediaTime()
        // システム色は外観に追従させ、色空間の変換は目盛りごとに繰り返さない。
        let colors = fadingTicks.isEmpty ? nil : TickColors()

        for tickDeg in minAngle...maxAngle {
            let tickX = centerX + CGFloat(tickDeg) * tickSpacing + rulerOffset

            // ビューの範囲外は描画しない（パフォーマンス最適化）
            guard tickX >= bounds.minX - tickSpacing, tickX <= bounds.maxX + tickSpacing else {
                continue
            }

            let isMajor = tickDeg.isMultiple(of: AppConstants.straightenMajorTickInterval)
            let isMinor = tickDeg.isMultiple(of: AppConstants.straightenMinorTickInterval)

            var tickHeight = isMajor ? Self.majorTickHeight : isMinor ? Self.minorTickHeight : Self.normalTickHeight
            var lineWidth = isMajor ? Self.majorTickWidth : isMinor ? Self.minorTickWidth : Self.normalTickWidth
            var tickColor = NSColor.secondaryLabelColor
            if let colors, let fadeStart = fadingTicks[tickDeg] {
                let progress = min(CGFloat(now - fadeStart) / AppConstants.straightenFadeDuration, 1)
                tickHeight = AppConstants.straightenFadeHighlightHeight
                    - (AppConstants.straightenFadeHighlightHeight - tickHeight) * progress
                lineWidth = AppConstants.straightenFadeHighlightWidth
                    - (AppConstants.straightenFadeHighlightWidth - lineWidth) * progress
                tickColor = colors.blended(progress: progress)
            }

            context.setStrokeColor(tickColor.cgColor)
            context.setLineWidth(lineWidth)
            context.move(to: CGPoint(x: tickX, y: centerY - tickHeight / 2))
            context.addLine(to: CGPoint(x: tickX, y: centerY + tickHeight / 2))
            context.strokePath()

            // 主目盛り（15°ごと）と0°に角度ラベルを描画
            if isMajor {
                let labelText = "\(tickDeg)°"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: Self.tickLabelFont,
                    .foregroundColor: tickColor
                ]
                let attrString = NSAttributedString(string: labelText, attributes: attrs)
                let size = attrString.size()
                let drawPoint = NSPoint(
                    x: tickX - size.width / 2,
                    y: centerY - tickHeight / 2 - size.height - Self.tickLabelSpacing
                )
                attrString.draw(at: drawPoint)
            }
        }

        context.restoreGState()
    }

    private func drawCenterIndicator(context: CGContext, centerX: CGFloat, centerY: CGFloat) {
        // iPhone風: 他のティックより長い黄色バーで現在位置を示す
        let barHeight = AppConstants.straightenFadeHighlightHeight
        let barWidth = AppConstants.straightenFadeHighlightWidth

        context.saveGState()
        context.setStrokeColor(NSColor.systemYellow.cgColor)
        context.setLineWidth(barWidth)
        context.move(to: CGPoint(x: centerX, y: centerY - barHeight / 2))
        context.addLine(to: CGPoint(x: centerX, y: centerY + barHeight / 2))
        context.strokePath()
        context.restoreGState()
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        scrollEndDebouncer.flush()
        stopInertia()
        let point = convert(event.locationInWindow, from: nil)
        isDragging = true
        dragStartAngle = angle
        dragStartX = point.x
        lastDragTime = event.timestamp
        lastDragAngle = angle
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        let deltaX = point.x - dragStartX
        // ドラッグ方向と角度変化の関係: 左ドラッグ → 角度増加（ルーラーが左にスクロール）
        let deltaAngle = -deltaX / AppConstants.cropEditorRulerTickSpacing
        angle = dragStartAngle + deltaAngle

        // 慣性用の速度計算（高ポーリング環境で 1ms 未満の連続イベントが来ても更新できるよう閾値未満時は基準時刻を保つ）
        let currentTime = event.timestamp
        let timeDelta = currentTime - lastDragTime
        if timeDelta >= Self.minDragTimeDelta {
            let rawVelocity = (angle - lastDragAngle) / CGFloat(timeDelta)
                * CGFloat(AppConstants.straightenInertiaFrameInterval)
            inertiaVelocity = max(-Self.maxInertiaVelocity, min(Self.maxInertiaVelocity, rawVelocity))
            lastDragTime = currentTime
            lastDragAngle = angle
        } else if timeDelta < 0 {
            // 新しい時刻基準で速度を測り直すまで、以前の速度で慣性を開始しない。
            inertiaVelocity = 0
            lastDragTime = currentTime
            lastDragAngle = angle
        }

        onAngleChanged?(angle)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        if !(0...Self.inertiaReleaseTimeout).contains(event.timestamp - lastDragTime) {
            inertiaVelocity = 0
        }
        if !startInertiaIfNeeded() {
            snapToZeroAndNotifyIfNeeded()
            onDragEnded?()
        }
    }

    /// ホイール・トラックパッドで角度を変える。0° 付近でもスナップせず、操作が落ち着いたら履歴に記録する
    override func scrollWheel(with event: NSEvent) {
        guard !isDragging else { return }
        let lines = event.verticalScrollLines
        let delta = lines * AppConstants.straightenScrollSensitivity
        guard delta.isFinite, abs(delta) >= AppConstants.normalizedTolerance else { return }
        stopInertia()
        angle -= delta
        // 通知先が操作中（isInteracting）と判定できるよう、通知より先に終了待ちを予約する
        scrollEndDebouncer.schedule { [weak self] in
            self?.onDragEnded?()
        }
        onAngleChanged?(angle)
    }

    // MARK: - Lifecycle

    isolated deinit {
        inertiaTimer?.invalidate()
        fadeTimer?.invalidate()
    }

    // MARK: - Public

    /// ドラッグ・慣性・スクロールのいずれかの操作中か（操作の終わりには `onDragEnded` が呼ばれる）
    var isInteracting: Bool {
        isDragging || inertiaTimer != nil || scrollEndDebouncer.isPending
    }

    /// プログラムからの角度設定（フェードトレイルを起動しない）
    func setAngleSilently(_ newAngle: CGFloat) {
        suppressesFadeTrail = true
        angle = newAngle
        suppressesFadeTrail = false
    }

    /// 別の編集に移る前に進行中の操作を確定し、以降のドラッグイベントを無視する
    func commitPendingInteraction() {
        scrollEndDebouncer.flush()
        stopInertia(notify: true)
        if isDragging {
            isDragging = false
            snapToZeroAndNotifyIfNeeded()
            onDragEnded?()
        }
    }

    /// 進行中の操作とフェードを通知なしで停止する（Undo/Redo・破棄用）
    func cancelPendingInteraction() {
        isDragging = false
        scrollEndDebouncer.cancel()
        stopInertia(notify: false)
        stopFadeTrail()
    }

    func stopTimers() {
        cancelPendingInteraction()
    }

    func reset() {
        commitPendingInteraction()
        setAngleSilently(0)
        stopFadeTrail()
        onAngleChanged?(0)
    }

    // MARK: - Inertia

    @discardableResult
    private func startInertiaIfNeeded() -> Bool {
        guard abs(inertiaVelocity) >= AppConstants.straightenInertiaMinVelocity
        else { return false }
        let timer = Timer(
            timeInterval: AppConstants.straightenInertiaFrameInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateInertia()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        inertiaTimer = timer
        return true
    }

    private func updateInertia() {
        inertiaVelocity *= AppConstants.straightenInertiaDecayRate
        let nextAngle = angle + inertiaVelocity
        let speed = abs(inertiaVelocity)
        let shouldSnap = abs(nextAngle) <= AppConstants.straightenZeroSnapThreshold
            && speed < AppConstants.straightenInertiaMinVelocity * Self.zeroSnapVelocityFactor
        angle = shouldSnap ? 0 : nextAngle
        let tolerance = AppConstants.floatingPointTolerance
        let reachedLimit = angle <= AppConstants.straightenMinAngle + tolerance
            || angle >= AppConstants.straightenMaxAngle - tolerance
        onAngleChanged?(angle)
        if shouldSnap || reachedLimit || speed < AppConstants.straightenInertiaMinVelocity {
            stopInertia()
        }
    }

    private func stopInertia(notify: Bool = true) {
        let wasRunning = inertiaTimer != nil
        inertiaTimer?.invalidate()
        inertiaTimer = nil
        inertiaVelocity = 0
        if wasRunning, notify {
            onDragEnded?()
        }
    }
}

// MARK: - Fade Trail & Snap

extension StraightenSliderView {

    // MARK: - Fade Trail

    private func detectCrossedTicks(from oldAngle: CGFloat, to newAngle: CGFloat) {
        guard !GeometryUtils.isApproximatelyEqual(oldAngle, newAngle) else { return }
        let minDeg = Int(floor(min(oldAngle, newAngle)))
        let maxDeg = Int(ceil(max(oldAngle, newAngle)))
        guard minDeg <= maxDeg else { return }
        let now = CACurrentMediaTime()
        for deg in minDeg...maxDeg {
            let degF = CGFloat(deg)
            if (oldAngle < degF && degF <= newAngle)
                || (newAngle < degF && degF <= oldAngle)
                || GeometryUtils.isApproximatelyEqual(degF, oldAngle) {
                fadingTicks[deg] = now
            }
        }
        startFadeTimerIfNeeded()
    }

    struct TickColors {
        private let primary: NSColor?
        private let secondary: NSColor

        init(primary: NSColor = .labelColor, secondary: NSColor = .secondaryLabelColor) {
            // パターン色などは補間できないため、通常の目盛り色を維持する。
            let converted = secondary.usingColorSpace(.sRGB)
            self.secondary = converted ?? secondary
            self.primary = converted == nil ? nil : primary.usingColorSpace(.sRGB)
        }

        func blended(progress: CGFloat) -> NSColor {
            primary?.blended(withFraction: progress, of: secondary) ?? secondary
        }
    }

    private func startFadeTimerIfNeeded() {
        guard fadeTimer == nil, !fadingTicks.isEmpty else { return }
        let timer = Timer(
            timeInterval: AppConstants.straightenInertiaFrameInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateFade()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func updateFade() {
        let now = CACurrentMediaTime()
        for (tick, start) in fadingTicks where now - start >= Double(AppConstants.straightenFadeDuration) {
            fadingTicks.removeValue(forKey: tick)
        }
        if fadingTicks.isEmpty {
            fadeTimer?.invalidate()
            fadeTimer = nil
        }
        needsDisplay = true
    }

    func stopFadeTrail() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        fadingTicks.removeAll()
    }

    // MARK: - Snap

    /// 0° 付近なら 0° に吸着させて通知する（ドラッグ・慣性の終了時のみ呼ぶ）
    /// - Returns: スナップして通知した場合 true
    @discardableResult
    private func snapToZeroAndNotifyIfNeeded() -> Bool {
        guard abs(angle) <= AppConstants.straightenZeroSnapThreshold,
              !GeometryUtils.isApproximatelyZero(angle) else {
            return false
        }
        angle = 0
        onAngleChanged?(angle)
        return true
    }
}
