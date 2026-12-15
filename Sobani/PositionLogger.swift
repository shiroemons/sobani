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
    private let defaults: UserDefaults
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
    init(baseDirectory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appSupportURL = AppSupportDirectory.url(baseDirectory: baseDirectory, logger: logger)
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: AppConstants.positionLogEnabledKey) }
        set { defaults.set(newValue, forKey: AppConstants.positionLogEnabledKey) }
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

        var windowLabel: String { "#\(windowId)" }
        var frame: CGRect { CGRect(x: originX, y: originY, width: width, height: height) }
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
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return data
            .split(separator: UInt8(ascii: "\n"))
            .compactMap { line in
                try? Self.lineDecoder.decode(LogEntry.self, from: line)
            }
    }

    // MARK: - Management

    func clearAll() {
        guard let url = logFileURL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    logger.error("Refusing to clear a non-regular position log")
                    return
                }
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

    enum ExportFormat: String, CaseIterable {
        case jsonl
        case json
    }

    /// 閲覧時に読み飛ばす破損行も、エクスポート時は保存先を上書きする前に検出する。
    func export(_ format: ExportFormat, to destination: URL) throws {
        guard let url = logFileURL else { throw CocoaError(.fileReadUnknown) }
        guard !url.resolvingSymlinksInPath().isSameFile(as: destination.resolvingSymlinksInPath()) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let lines = data.split(separator: UInt8(ascii: "\n"))
        switch format {
        case .jsonl:
            for line in lines {
                _ = try Self.lineDecoder.decode(LogEntry.self, from: line)
            }
            try data.write(to: destination, options: .atomic)
        case .json:
            let entries = try lines.map { try Self.lineDecoder.decode(LogEntry.self, from: $0) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(entries).write(to: destination, options: .atomic)
        }
    }

    // MARK: - Snapshot Helpers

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
    func windowSnapshot(from imageWindow: ImageWindow, screens: [ScreenInfo] = ScreenInfo.current()) -> WindowSnapshot {
        let frame = imageWindow.window.frame
        let imageFrame = imageWindow.imageView.frame
        let index = ScreenRestorationUtils.indexOfLargestOverlap(for: frame, in: screens.lazy.map(\.frame))
        return WindowSnapshot(
            windowId: imageWindow.windowId,
            originX: frame.origin.x,
            originY: frame.origin.y,
            width: frame.size.width,
            height: frame.size.height,
            imageWidth: imageFrame.width,
            imageHeight: imageFrame.height,
            displayID: index.map { screens[$0].displayID }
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
        let kept = lines.suffix(Self.trimTarget)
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
    var windowLabels: String? {
        guard let windows, !windows.isEmpty else { return nil }
        return windows.lazy.map(\.windowLabel).joined(separator: ", ")
    }

    func matches(event eventFilter: String?, query: String) -> Bool {
        if let eventFilter, event != eventFilter { return false }
        if query.isEmpty || event.lowercased().contains(query) { return true }
        if windows?.contains(where: { $0.windowLabel.contains(query) }) == true { return true }
        return context?.contains { key, value in
            key.lowercased().contains(query) || value.lowercased().contains(query)
        } == true
    }

    var summary: String {
        var parts: [String] = []
        if let ctx = context {
            // Dictionary の列挙順は不定のため、キー順に並べて表示を安定させる
            parts.append(contentsOf: ctx.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
        }
        if let screens {
            parts.append("screens=\(screens.count)")
        }
        return parts.isEmpty ? "-" : parts.joined(separator: " ")
    }
}
