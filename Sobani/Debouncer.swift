import Foundation

/// 呼ぶたびに待ち時間を延長し、最後の呼び出しから `delay` 秒後に 1 回だけ処理を実行する。
///
/// Timer を 1 本だけ使い回し、`fireDate` を後ろへずらす（イベントごとに Timer や Task を作らない）。
@MainActor
final class Debouncer {
    private let delay: TimeInterval
    private let mode: RunLoop.Mode
    private var timer: Timer?
    private var action: (() -> Void)?

    init(delay: TimeInterval, mode: RunLoop.Mode = .common) {
        self.delay = delay
        self.mode = mode
    }

    /// 実行待ちの処理があるか
    var isPending: Bool { action != nil }

    /// `action` を予約する（すでに予約があれば置き換えて待ち時間を延長する）。
    /// - Parameter delay: 今回だけ待ち時間を変える場合に指定する。
    func schedule(after delay: TimeInterval? = nil, _ action: @escaping () -> Void) {
        self.action = action
        let interval = delay ?? self.delay
        if let timer, timer.isValid {
            timer.fireDate = Date().addingTimeInterval(interval)
            return
        }
        let timer = Timer(timeInterval: interval, repeats: false) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                self?.flush()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: mode)
    }

    /// 実行待ちの処理があれば今すぐ実行する
    func flush() {
        timer?.invalidate()
        timer = nil
        let pending = action
        action = nil
        pending?()
    }

    /// 実行待ちの処理を実行せずに破棄する
    func cancel() {
        timer?.invalidate()
        timer = nil
        action = nil
    }
}
