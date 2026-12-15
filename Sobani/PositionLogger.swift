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
    private static let newline = UInt8(ascii: "\n")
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

    private var fileState: (size: UInt64, count: Int)?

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
            .split(separator: Self.newline)
            .compactMap { line in
                try? Self.lineDecoder.decode(LogEntry.self, from: line)
            }
    }

    // MARK: - Management

    func clearAll() throws {
        guard let url = logFileURL else { throw CocoaError(.fileWriteUnknown) }
        do {
            // 記録先がディレクトリやリンクに置き換わっていても、その内容を巻き込まない。
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // 確認中に外部で削除された場合も、次の追記で古い行数を使わない。
        }
        fileState = nil
        logger.info("Position log cleared")
    }

    // MARK: - Export

    enum ExportFormat: String, CaseIterable {
        case jsonl
        case json
    }

    /// JSON 配列の生成中に全行分の画面・ウィンドウ情報をデコード済みのまま保持しない。
    private struct ExportEntries: Encodable {
        let lines: [Data]
        let decoder: JSONDecoder

        func validate(onEntry: ((LogEntry) throws -> Void)? = nil) throws {
            for line in lines {
                let entry = try decoder.decode(LogEntry.self, from: line)
                try onEntry?(entry)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.unkeyedContainer()
            try validate { try container.encode($0) }
        }
    }

    /// 閲覧時に読み飛ばす破損行も、エクスポート時は保存先を上書きする前に検出する。
    func export(_ format: ExportFormat, to destination: URL) throws {
        guard let url = logFileURL else { throw CocoaError(.fileReadUnknown) }
        guard !url.resolvingSymlinksInPath().isSameFile(as: destination.resolvingSymlinksInPath()) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let entries = ExportEntries(lines: data.split(separator: Self.newline), decoder: Self.lineDecoder)
        switch format {
        case .jsonl:
            try entries.validate()
            try data.write(to: destination, options: .atomic)
        case .json:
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
        lineData.append(Self.newline)

        do {
            if FileManager.default.fileExists(atPath: url.path) {
                // 旧 API（seekToEndOfFile / write(_:)）はディスクフル等で捕捉できない例外を投げて
                // クラッシュするため、throws 版を使う
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                let end = try handle.seekToEnd()
                let previousCount: Int
                if let fileState, fileState.size == end {
                    previousCount = fileState.count
                } else {
                    // 再起動や書き込み中断の後は、改行のない末尾に新しい記録を連結しない。
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    previousCount = data.split(separator: Self.newline).count
                    if !data.isEmpty, data.last != Self.newline {
                        lineData.insert(Self.newline, at: lineData.startIndex)
                    }
                }
                try handle.write(contentsOf: lineData)
                fileState = (end + UInt64(lineData.count), previousCount + 1)
            } else {
                try lineData.write(to: url, options: .atomic)
                fileState = (UInt64(lineData.count), 1)
            }
        } catch {
            fileState = nil
            logger.error("Failed to append position log: \(error.localizedDescription)")
            return
        }

        trimIfNeeded()
    }

    private func trimIfNeeded() {
        guard let count = fileState?.count, count > Self.maxEntries, let url = logFileURL else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let kept = data.split(separator: Self.newline).suffix(Self.trimTarget)
            // 末尾の連続領域をそのまま書き出し、全行分のバッファを再構築しない。
            guard let first = kept.first else { return }
            let trimmed = data[first.startIndex...]
            try trimmed.write(to: url, options: .atomic)
            fileState = (UInt64(trimmed.count), kept.count)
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

    var orderedContext: [(key: String, value: String)] {
        context?.sorted { $0.key < $1.key } ?? []
    }

    var summary: String { summary(orderedContext: orderedContext) }

    func summary(orderedContext: [(key: String, value: String)]) -> String {
        var parts = orderedContext.map { "\($0.key)=\($0.value)" }
        if let screens {
            parts.append("screens=\(screens.count)")
        }
        return parts.isEmpty ? "-" : parts.joined(separator: " ")
    }
}
