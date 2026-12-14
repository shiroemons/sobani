import AppKit
import Foundation
import Testing
@testable import Sobani

/// PositionLogger の記録・読み込み・クリア・エクスポート動作を検証するテスト
@Suite(.serialized)
@MainActor final class PositionLoggerTests {
    let tempDir: URL
    let positionLogger: PositionLogger
    private let hadSavedEnabled: Bool
    private let savedEnabled: Bool

    init() throws {
        hadSavedEnabled = UserDefaults.standard.object(forKey: AppConstants.positionLogEnabledKey) != nil
        savedEnabled = UserDefaults.standard.bool(forKey: AppConstants.positionLogEnabledKey)
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PositionLoggerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        positionLogger = PositionLogger(baseDirectory: tempDir)
        positionLogger.isEnabled = false
    }

    deinit {
        if hadSavedEnabled {
            UserDefaults.standard.set(savedEnabled, forKey: AppConstants.positionLogEnabledKey)
        } else {
            UserDefaults.standard.removeObject(forKey: AppConstants.positionLogEnabledKey)
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - isEnabled

    @Test func rotatedSnapshotSeparatesWindowAndImageSize() {
        let state = WindowState(
            imageName: "test", originX: 0, originY: 0, width: 200, height: 100,
            isFlippedHorizontally: false, rotationAngle: 90
        )
        let snapshot = positionLogger.windowSnapshot(from: state)
        #expect(abs(snapshot.width - 100) < 0.001)
        #expect(abs(snapshot.height - 200) < 0.001)
        #expect(snapshot.imageWidth == 200)
        #expect(snapshot.imageHeight == 100)
    }

    @Test func logDisabledDoesNotRecord() {
        positionLogger.isEnabled = false
        positionLogger.log(event: "test")
        #expect(positionLogger.loadEntries().isEmpty)
    }

    @Test func logEnabledRecords() {
        positionLogger.isEnabled = true
        positionLogger.log(event: "test.event", context: ["key": "value"])
        let entries = positionLogger.loadEntries()
        #expect(entries.count == 1)
        #expect(entries[0].event == "test.event")
        #expect(entries[0].context?["key"] == "value")
    }

    // MARK: - 複数エントリ

    @Test func appendsMultipleEntries() {
        positionLogger.isEnabled = true
        positionLogger.log(event: "first")
        positionLogger.log(event: "second")
        positionLogger.log(event: "third")
        let entries = positionLogger.loadEntries()
        #expect(entries.count == 3)
        #expect(entries[0].event == "first")
        #expect(entries[2].event == "third")
    }

    // MARK: - clearAll

    @Test func clearRemovesAllEntries() {
        positionLogger.isEnabled = true
        positionLogger.log(event: "test")
        positionLogger.clearAll()
        #expect(positionLogger.loadEntries().isEmpty)
    }

    // MARK: - 件数保持

    @Test func entriesRetainedWithinLimit() {
        positionLogger.isEnabled = true
        for index in 0..<5 {
            positionLogger.log(event: "entry.\(index)")
        }
        #expect(positionLogger.loadEntries().count == 5)
    }

    // MARK: - Export

    @Test func exportAsJSONLReturnsValidData() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "export.test")
        let data = positionLogger.exportAsJSONL()
        #expect(!data.isEmpty)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("export.test"))
    }

    @Test func exportAsJSONReturnsValidArray() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "json.test")
        let data = positionLogger.exportAsJSON()
        #expect(!data.isEmpty)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = try decoder.decode([PositionLogger.LogEntry].self, from: data)
        #expect(entries.count == 1)
        #expect(entries[0].event == "json.test")
    }

    // MARK: - スナップショット付きログ

    @Test func logWithScreenSnapshots() throws {
        positionLogger.isEnabled = true
        let screens = [
            PositionLogger.ScreenSnapshot(
                displayID: 1, originX: 0, originY: 0,
                width: 1920, height: 1080, isMain: true
            )
        ]
        positionLogger.log(event: "screen.test", screens: screens)
        let entries = positionLogger.loadEntries()
        #expect(entries.count == 1)
        let savedScreens = try #require(entries[0].screens)
        #expect(savedScreens.count == 1)
        #expect(savedScreens[0].displayID == 1)
        #expect(savedScreens[0].width == 1920)
    }

    @Test func logWithWindowSnapshots() throws {
        positionLogger.isEnabled = true
        let windows = [
            PositionLogger.WindowSnapshot(
                windowId: 1, originX: 100, originY: 200,
                width: 800, height: 600,
                imageWidth: 800, imageHeight: 600, displayID: 1
            )
        ]
        positionLogger.log(event: "window.test", windows: windows)
        let entries = positionLogger.loadEntries()
        let savedWindows = try #require(entries[0].windows)
        #expect(savedWindows[0].windowId == 1)
        #expect(savedWindows[0].originX == 100)
    }

    // MARK: - 空ファイル

    @Test func loadEntriesFromEmptyReturnsEmpty() {
        #expect(positionLogger.loadEntries().isEmpty)
    }

    // MARK: - 書き込み失敗

    /// ログファイルに書き込めない場合もクラッシュせず、既存のエントリが保たれることを検証
    @Test func appendFailureDoesNotCrash() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "first")
        let logURL = tempDir.appendingPathComponent("position_log.jsonl")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: logURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: logURL.path) }

        positionLogger.log(event: "second")

        #expect(positionLogger.loadEntries().map(\.event) == ["first"])
    }

    // MARK: - スナップショット変換

    @Test func screenSnapshotsFromScreenInfo() {
        let screens = [
            ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080), displayID: 7, isMain: true),
            ScreenInfo(frame: NSRect(x: 1920, y: 0, width: 1280, height: 800), displayID: 9, isMain: false),
        ]
        let snapshots = PositionLogger.screenSnapshots(from: screens)
        #expect(snapshots.map(\.displayID) == [7, 9])
        #expect(snapshots.map(\.isMain) == [true, false])
        #expect(abs(snapshots[1].originX - 1920) < AppConstants.floatingPointTolerance)
        #expect(abs(snapshots[1].width - 1280) < AppConstants.floatingPointTolerance)
    }

    // MARK: - summary

    /// summaryのコンテキストがキー順に並ぶことを検証
    @Test func summaryListsContextSortedByKey() {
        let entry = PositionLogger.LogEntry(
            id: UUID(), timestamp: Date(), event: "test",
            screens: nil, windows: nil,
            context: ["zeta": "3", "alpha": "1", "mid": "2"]
        )
        #expect(entry.summary == "alpha=1 mid=2 zeta=3")
    }

    /// 上限（maxEntries）超過時に末尾 trimTarget 件へ生行トリミングされることを検証
    @Test func trimsEntriesWhenExceedingMaxEntries() {
        positionLogger.isEnabled = true
        let total = PositionLogger.maxEntries + 1
        for idx in 0..<total {
            positionLogger.log(event: "e\(idx)")
        }
        let entries = positionLogger.loadEntries()
        #expect(entries.count == PositionLogger.trimTarget)
        #expect(entries.first?.event == "e\(total - PositionLogger.trimTarget)")
        #expect(entries.last?.event == "e\(total - 1)")
    }
}
