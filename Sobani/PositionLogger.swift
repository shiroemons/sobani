import Cocoa
import os.log

/// 画面位置変更のデバッグログを JSONL 形式で記録するマネージャ。
///
/// 管理パネルのログタブでオン/オフを切り替え、有効時のみ記録する。
/// JSONL（1行1JSON）で追記し、最大 1000 エントリを保持する。
@MainActor
final class PositionLogger {
    static let shared = PositionLogger()
    private let logger = Logger(category: "PositionLogger")
    private let appSupportURL: URL?
    static let maxEntries = 1000
    static let trimTarget = 900
    private static let logFileName = "position_log.jsonl"
    private static let lineEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private static let lineDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private lazy var entryCount: Int = {
        guard let url = logFileURL, let data = try? Data(contentsOf: url) else { return 0 }
        return data.split(separator: UInt8(ascii: "\n")).count
    }()

    /// テスト DI 用。プロダクションコードでは `shared` を使用すること。
    init(baseDirectory: URL? = nil) {
        self.appSupportURL = AppSupportDirectory.url(baseDirectory: baseDirectory, logger: logger)
    }

    var isEnabled: Bool {
        get { PositionLogSettings.isEnabled }
        set { PositionLogSettings.isEnabled = newValue }
    }

    // MARK: - Data Types

    struct LogEntry: Codable, Identifiable, Sendable {
        let id: UUID
        let timestamp: Date
        let event: String
        let screens: [ScreenSnapshot]?
        let windows: [WindowSnapshot]?
        let context: [String: String]?
    }

    struct ScreenSnapshot: Codable, Sendable {
        let displayID: UInt32
        let originX: CGFloat
        let originY: CGFloat
        let width: CGFloat
        let height: CGFloat
        let isMain: Bool
    }

    struct WindowSnapshot: Codable, Sendable {
        let windowId: Int
        let originX: CGFloat
        let originY: CGFloat
        let width: CGFloat
        let height: CGFloat
        let imageWidth: CGFloat
        let imageHeight: CGFloat
        let displayID: UInt32?
    }

    // MARK: - Logging

    func log(
        event: String,
        screens: [ScreenSnapshot]? = nil,
        windows: [WindowSnapshot]? = nil,
        context: [String: String]? = nil
    ) {
        guard isEnabled else { return }
        let entry = LogEntry(
            id: UUID(),
            timestamp: Date(),
            event: event,
            screens: screens,
            windows: windows,
            context: context
        )
        appendEntry(entry)
    }

    // MARK: - Reading

    func loadEntries() -> [LogEntry] {
        guard let url = logFileURL,
              let data = try? Data(contentsOf: url) else { return [] }
        return data
            .split(separator: UInt8(ascii: "\n"))
            .compactMap { line in
                try? Self.lineDecoder.decode(LogEntry.self, from: Data(line))
            }
    }

    // MARK: - Management

    func clearAll() {
        guard let url = logFileURL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                logger.error("Failed to clear position log: \(error.localizedDescription)")
                return
            }
        }
        entryCount = 0
        logger.info("Position log cleared")
    }

    // MARK: - Export

    func exportAsJSONL() -> Data {
        guard let url = logFileURL,
              let data = try? Data(contentsOf: url) else { return Data() }
        return data
    }

    func exportAsJSON() -> Data {
        let entries = loadEntries()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(entries)) ?? Data()
    }

    // MARK: - Snapshot Helpers

    /// 現在のスクリーン状態をスナップショットとして返す。
    func currentScreenSnapshots() -> [ScreenSnapshot] {
        Self.screenSnapshots(from: ScreenInfo.current())
    }

    /// スクリーン情報をログ用のスナップショットに変換する。
    nonisolated static func screenSnapshots(from screens: [ScreenInfo]) -> [ScreenSnapshot] {
        screens.map { screen in
            ScreenSnapshot(
                displayID: screen.displayID,
                originX: screen.frame.origin.x,
                originY: screen.frame.origin.y,
                width: screen.frame.size.width,
                height: screen.frame.size.height,
                isMain: screen.isMain
            )
        }
    }

    /// WindowState からスナップショットを生成する（復元時・保存時に使用）。
    func windowSnapshot(from state: WindowState, displayID: UInt32? = nil) -> WindowSnapshot {
        let bounds = state.displayFrame
        return WindowSnapshot(
            windowId: state.windowId,
            originX: bounds.origin.x,
            originY: bounds.origin.y,
            width: bounds.width,
            height: bounds.height,
            imageWidth: state.width,
            imageHeight: state.height,
            displayID: displayID
        )
    }

    /// ImageWindow からスナップショットを生成する（実行時に使用）。
    func windowSnapshot(from imageWindow: ImageWindow) -> WindowSnapshot {
        let frame = imageWindow.window.frame
        let imageFrame = imageWindow.imageView.frame
        let screen = NSScreen.screen(containing: frame)
        return WindowSnapshot(
            windowId: imageWindow.windowId,
            originX: frame.origin.x,
            originY: frame.origin.y,
            width: frame.size.width,
            height: frame.size.height,
            imageWidth: imageFrame.width,
            imageHeight: imageFrame.height,
            displayID: screen?.displayID
        )
    }

    // MARK: - Private

    private var logFileURL: URL? {
        appSupportURL?.appendingPathComponent(Self.logFileName)
    }

    private func appendEntry(_ entry: LogEntry) {
        guard let url = logFileURL else { return }
        guard var lineData = try? Self.lineEncoder.encode(entry) else { return }
        lineData.append(UInt8(ascii: "\n"))
        let previousCount = entryCount

        do {
            if FileManager.default.fileExists(atPath: url.path) {
                // 旧 API（seekToEndOfFile / write(_:)）はディスクフル等で捕捉できない例外を投げて
                // クラッシュするため、throws 版を使う
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: lineData)
            } else {
                try lineData.write(to: url, options: .atomic)
            }
        } catch {
            logger.error("Failed to append position log: \(error.localizedDescription)")
            return
        }

        entryCount = previousCount + 1
        trimIfNeeded()
    }

    private func trimIfNeeded() {
        guard entryCount > Self.maxEntries, let url = logFileURL else { return }
        guard let data = try? Data(contentsOf: url) else { return }
        let newline = UInt8(ascii: "\n")
        // JSON デコード/再エンコードを行わず生行単位で末尾を保持する
        let lines = data.split(separator: newline, omittingEmptySubsequences: true)
        let kept = Array(lines.suffix(Self.trimTarget))
        var trimmed = Data()
        for line in kept {
            trimmed.append(line)
            trimmed.append(newline)
        }
        do {
            try trimmed.write(to: url, options: .atomic)
            entryCount = kept.count
        } catch {
            logger.error("Failed to trim position log: \(error.localizedDescription)")
        }
    }
}

// MARK: - LogEntry Summary

extension PositionLogger.LogEntry {
    var summary: String {
        var parts: [String] = []
        if let ctx = context {
            // Dictionary の列挙順は不定のため、キー順に並べて表示を安定させる
            parts.append(contentsOf: ctx.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
        }
        if let screens = screens {
            parts.append("screens=\(screens.count)")
        }
        return parts.isEmpty ? "-" : parts.joined(separator: " ")
    }
}
