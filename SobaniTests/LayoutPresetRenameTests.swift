import Foundation
import Testing
@testable import Sobani

/// レイアウトプリセットのリネーム機能を検証するテスト
extension LayoutPresetManagerTests {

    // MARK: - Rename Tests

    @Test(arguments: [false, true])
    func lockedSourceRollsBackRename(targetExists: Bool) throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        let sourceURL = directory.appendingPathComponent("Source.json")
        let targetURL = directory.appendingPathComponent("Target.json")
        try #require(presetManager.savePreset(name: "Source", states: [makeState(originX: 10)]))
        if targetExists {
            try #require(presetManager.savePreset(name: "Target", states: [makeState(originX: 20)]))
        }
        let previous = presetManager.loadPresets()
        let targetData = targetExists ? try Data(contentsOf: targetURL) : nil
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: sourceURL.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: sourceURL.path) }

        #expect(!presetManager.deletePreset(named: "Source"))
        #expect(!presetManager.renamePreset(from: "Source", to: "Target"))
        #expect(presetManager.loadPresets() == previous)
        if let targetData {
            #expect(try Data(contentsOf: targetURL) == targetData)
        } else {
            #expect(!FileManager.default.fileExists(atPath: targetURL.path))
        }
    }

    @Test func corruptRenameTargetPreservesBothFiles() throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        let targetURL = directory.appendingPathComponent("Target.json")
        let bytes = Data("invalid".utf8)
        try bytes.write(to: targetURL)
        try #require(presetManager.savePreset(name: "Source", states: [makeState()]))
        let source = try #require(presetManager.loadPreset(named: "Source"))

        #expect(!presetManager.renamePreset(source, to: "Target"))
        #expect(presetManager.loadPreset(named: "Source") == source)
        #expect(try Data(contentsOf: targetURL) == bytes)
    }

    @Test func failedRollbackNotifiesWithActualDirectoryContents() async throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        let manager = LayoutPresetManager(layoutsDirectoryURL: directory) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        try #require(manager.savePreset(name: "Source", states: [makeState()]))
        await confirmation("ロールバック後の一覧を通知する", expectedCount: 1) { confirm in
            let observer = NotificationCenter.default.addObserver(
                forName: AppConstants.layoutPresetsDidChange, object: manager, queue: nil
            ) { _ in
                MainActor.assumeIsolated {
                    #expect(Set(manager.loadPresets().map(\.name)) == ["Source", "Target"])
                }
                confirm()
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            #expect(!manager.renamePreset(from: "Source", to: "Target"))
        }
    }

    @Test func unavailableStorageRejectsChanges() {
        let manager = LayoutPresetManager(layoutsDirectoryURL: nil)
        #expect(!manager.savePreset(name: "Work", states: [makeState()]))
        #expect(manager.loadPreset(named: "Work") == nil)
        #expect(manager.loadPresets().isEmpty)
    }

    @Test func missingDirectoryCanBeRetriedAfterRecovery() throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        try FileManager.default.removeItem(at: directory)
        #expect(!presetManager.savePreset(name: "Work", states: [makeState()]))
        #expect(presetManager.loadPresets().isEmpty)
        let writer = LayoutPresetManager(baseDirectory: tempDirectory)
        try #require(writer.savePreset(name: "Work", states: [makeState()]))
        #expect(presetManager.loadPresets().map(\.name) == ["Work"])
    }

    /// プリセットのリネームが正しく動作しcreatedAtが保持されることを検証
    @Test func renamePresetSuccess() throws {
        let states = [makeState(imageName: "rename.png", originX: 42)]
        presetManager.savePreset(name: "OldName", states: states)

        let oldPreset = try #require(presetManager.loadPreset(named: "OldName"))
        let result = presetManager.renamePreset(from: "OldName", to: "NewName")

        #expect(result)
        #expect(presetManager.loadPreset(named: "OldName") == nil)

        let renamed = try #require(presetManager.loadPreset(named: "NewName"))
        #expect(renamed.name == "NewName")
        #expect(renamed.states == states)
        #expect(renamed.createdAt == oldPreset.createdAt)
    }

    /// 存在しないプリセットのリネームでfalseが返されることを検証
    @Test func renameNonExistentPreset() {
        let result = presetManager.renamePreset(from: "DoesNotExist", to: "NewName")
        #expect(!result)
    }

    /// 同名へのリネームが成功し内容が保持されることを検証
    @Test func renameSameName() throws {
        let states = [makeState(imageName: "same.png")]
        presetManager.savePreset(name: "SameName", states: states)

        let result = presetManager.renamePreset(from: "SameName", to: "SameName")
        #expect(result)

        let loaded = try #require(presetManager.loadPreset(named: "SameName"))
        #expect(loaded.name == "SameName")
        #expect(loaded.states == states)
    }

    /// リネームで既存プリセットが上書きされることを検証
    @Test func renameOverwritesExisting() throws {
        presetManager.savePreset(name: "Source", states: [makeState(originX: 100)])
        presetManager.savePreset(name: "Target", states: [makeState(originX: 200)])

        let result = presetManager.renamePreset(from: "Source", to: "Target")
        #expect(result)

        #expect(presetManager.loadPreset(named: "Source") == nil)
        let target = try #require(presetManager.loadPreset(named: "Target"))
        #expect(target.states == [makeState(originX: 100)])
    }

    /// Unicode文字を含む名前へのリネームが正しく動作することを検証
    @Test func renameWithSpecialCharacters() throws {
        let states = [makeState(imageName: "special.png")]
        presetManager.savePreset(name: "Normal", states: states)

        let result = presetManager.renamePreset(from: "Normal", to: "特殊文字レイアウト")
        #expect(result)

        #expect(presetManager.loadPreset(named: "Normal") == nil)
        let renamed = try #require(presetManager.loadPreset(named: "特殊文字レイアウト"))
        #expect(renamed.states == states)
    }

    /// 大文字小文字だけのリネームでプリセットが消えないことを検証（大文字小文字を区別しない APFS 対策）
    @Test func renameCaseOnlyKeepsPreset() throws {
        let states = [makeState(imageName: "case.png")]
        presetManager.savePreset(name: "Work", states: states)

        let result = presetManager.renamePreset(from: "Work", to: "work")
        #expect(result)

        let presets = presetManager.loadPresets()
        #expect(presets.count == 1)
        let renamed = try #require(presets.first)
        #expect(renamed.name == "work")
        #expect(renamed.states == states)
    }

    /// リネームの変更通知は1回だけで、旧ファイルの削除後に送られることを検証
    /// （新旧両方のファイルがある途中の状態で一覧を読み直させない）
    @Test func renamePostsSingleNotificationAfterRemovingOldFile() async throws {
        let manager = presetManager
        manager.savePreset(name: "OldName", states: [makeState()])

        await confirmation("layoutPresetsDidChange is posted once", expectedCount: 1) { confirm in
            let observer = NotificationCenter.default.addObserver(
                forName: AppConstants.layoutPresetsDidChange, object: manager, queue: nil
            ) { _ in
                MainActor.assumeIsolated {
                    #expect(!manager.presetExists(named: "OldName"))
                    #expect(manager.presetExists(named: "NewName"))
                }
                confirm()
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            #expect(manager.renamePreset(from: "OldName", to: "NewName"))
        }
    }

    /// 自分自身を除外した重複判定が、別プリセットとの衝突だけを検出することを検証
    @Test func presetExistsExcludingSelf() {
        presetManager.savePreset(name: "Work", states: [makeState()])
        presetManager.savePreset(name: "Home", states: [makeState()])

        #expect(presetManager.presetExists(named: "Home", excluding: "Work"))
        #expect(!presetManager.presetExists(named: "Work", excluding: "Work"))
        #expect(!presetManager.presetExists(named: "New", excluding: "Work"))
        #expect(presetManager.presetExists(named: "Work", excluding: nil))
    }

    /// プリセット名の正規化（前後空白の除去・空文字の拒否）を検証
    @Test(arguments: [
        ("  Work  ", "Work"), ("\nWork\t", "Work"), ("Work Space", "Work Space"),
    ])
    func normalizedNameTrimsWhitespace(input: String, expected: String) {
        #expect(LayoutPresetManager.normalizedName(input) == expected)
    }

    @Test(arguments: ["", "   ", "\n\t"])
    func normalizedNameRejectsBlank(input: String) {
        #expect(LayoutPresetManager.normalizedName(input) == nil)
    }
}
