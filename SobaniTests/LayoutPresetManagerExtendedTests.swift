import Foundation
import Testing
@testable import Sobani

/// レイアウトプリセットの複数WindowState保存・プロパティ保持・削除後の存在確認を検証するテスト
extension LayoutPresetManagerTests {

    // MARK: - Multiple States Tests

    @Test func panelCreatesAndRestoresLayoutsUsingThePreviewImageStore() throws {
        let images = ImageManager(baseDirectory: tempDirectory)
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(
            appDelegate: delegate, presetManager: presetManager, imageManager: images
        )
        defer {
            model.setPanelVisible(false)
            delegate.teardownStatePersistenceObservers()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 60)
        let name = try #require(images.registerImage(source, name: UUID().uuidString))
        defer { CroppedImageHelper.invalidateCache(forImageNamed: name) }
        let url = try #require(images.registeredImageURL(named: name))
        try #require(images.setCustomDefault(from: url))
        let custom = try #require(images.defaultImage())
        model.selectedTab = .layouts
        model.createNewLayout(name: "  New  ")
        let created = try #require(presetManager.loadPreset(named: "New"))
        let initial = try #require(created.states.first)
        #expect(initial.width == 2 * initial.height)
        #expect(delegate.zOrderedWindows.first?.imageView.image === custom)

        var state = makeState(imageName: name, width: 60, height: 60)
        state.cropRect = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        try #require(model.savePreset(name: "Cropped", states: [state]))
        model.setPanelVisible(true)
        let selected = try #require(model.presetBrowser.presets.first { $0.name == "Cropped" })
        model.presetBrowser.select(selected)
        let preview = try #require(model.presetBrowser.previews.first)
        let pixels = try #require(images.image(named: name))
        try #require(model.applyLayout(selected))
        let restored = try #require(delegate.zOrderedWindows.first)
        #expect(restored.displayName == name)
        #expect(restored.displayName == preview.displayName)
        #expect(restored.imageView.originalImage === pixels)
        #expect(restored.imageView.cropRect == state.cropRect)
        #expect(restored.imageView.image?.size == preview.image?.size)
    }

    @Test func panelAppliesLatestContentsButKeepsWindowsAfterNameReuse() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager)
        defer {
            delegate.persistDebouncer.cancel()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        try #require(model.savePreset(name: "Work", states: [makeState()]))
        let selection = try #require(presetManager.loadPreset(named: "Work"))
        try #require(presetManager.updatePreset(selection, states: [makeState(opacityLevel: 0.5)]))
        #expect(!presetManager.updatePreset(selection, states: []))
        try #require(model.applyLayout(selection))
        let window = try #require(delegate.zOrderedWindows.first)
        #expect(window.imageView.opacityLevel == 0.5)
        try #require(presetManager.deletePreset(selection) != nil)
        #expect(!model.applyLayout(selection))
        try #require(model.savePreset(name: "Work", states: [makeState()]))
        #expect(!model.applyLayout(selection))
        #expect(delegate.zOrderedWindows.first === window)
    }

    @Test func panelDoesNotOverwriteAnotherLayoutOnSaveOrRename() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager)
        let original = [makeState(originX: 10)]
        let other = [makeState(originX: 20)]
        #expect(!model.savePreset(name: "Work", states: []))
        try #require(model.savePreset(name: "Work", states: original))
        try #require(model.savePreset(name: "Home", states: other))
        let selection = try #require(presetManager.loadPreset(named: "Work"))
        #expect(!model.savePreset(name: "Work", states: other))
        #expect(!model.renamePreset(selection, to: "Home"))
        #expect(presetManager.loadPreset(named: "Home")?.states == other)
        #expect(model.renamePreset(selection, to: "Office"))
        #expect(presetManager.loadPreset(named: "Office")?.states == original)
        #expect(!model.renamePreset(selection, to: "Old"))
    }

    @Test func selectionTracksRenameButNeverSwitchesToADuplicateOrReplacement() {
        let selected = LayoutPreset(name: "First", createdAt: Date(), states: [])
        var renamed = selected
        renamed.name = "Second"
        let replacement = LayoutPreset(name: selected.name, createdAt: Date(), states: [])
        #expect(selected.selectionAfterReload(from: [selected], to: [renamed]) == renamed)
        #expect(selected.selectionAfterReload(from: [selected], to: [replacement]) == nil)
        #expect(selected.selectionAfterReload(from: [selected, renamed], to: [renamed]) == nil)
        #expect(selected.selectionAfterReload(from: [selected], to: [renamed, selected]) == selected)
        #expect(selected.selectionAfterReload(from: [selected], to: []) == nil)
    }

    @Test func countsAliasesOnlyWhenTheyReferToTheRegisteredFile() throws {
        let manager = ImageManager(baseDirectory: tempDirectory)
        let data = try createTestPNGData()
        let name = try #require(manager.registerPNGData(data, name: "Cat.png"))
        let alias = try #require(manager.registeredImageURL(named: "cat.png"))
        let sameFile = FileManager.default.fileExists(atPath: alias.path)
        #expect(presetManager.savePreset(name: "Cat", states: [makeState(imageName: "cat.png")]))
        #expect(presetManager.countPresets(using: name, in: manager) == (sameFile ? 1 : 0))
    }

    @Test func frontToBackPresentationPreservesStorageOrderWithLegacyIDs() throws {
        let states = ["C", "B", "A"].map { makeState(imageName: $0) }
        #expect(presetManager.savePreset(name: "Layers", states: states))
        let preset = try #require(presetManager.loadPreset(named: "Layers"))
        #expect(preset.frontToBackStates.map(\.imageName) == ["A", "B", "C"])
        #expect(preset.states == states)
    }

    @Test func legacyPresetRetainsIDAcrossLoads() throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        let json = #"{"name":"Legacy","createdAt":"2026-01-01T00:00:00Z","states":[]}"#
        try Data(json.utf8).write(to: directory.appendingPathComponent("Legacy.json"))
        let preset = try #require(presetManager.loadPreset(named: "Legacy"))
        #expect(presetManager.loadPresets().first?.id == preset.id)
    }

    @Test func countsEachReferencingLayoutOnce() {
        let image = makeState(imageName: "cat.png")
        #expect(presetManager.savePreset(name: "A", states: [image, image]))
        #expect(presetManager.savePreset(name: "B", states: [image]))
        #expect(presetManager.countPresets(using: "cat.png") == 2)
        #expect(presetManager.countPresets(using: "dog.png") == 0)
    }

    @Test func undoDoesNotOverwriteReusedName() throws {
        #expect(presetManager.savePreset(name: "Work/Home", states: [makeState()]))
        let original = try #require(presetManager.loadPreset(named: "Work/Home"))
        #expect(!presetManager.savePreset(name: "Work:Home", states: []))
        #expect(presetManager.loadPreset(named: "Work:Home") == nil)
        #expect(presetManager.deletePreset(named: original.name))
        #expect(!presetManager.deletePreset(named: original.name))
        #expect(presetManager.savePreset(name: "Work_Home", states: []))
        #expect(!presetManager.restorePreset(original))
        #expect(!presetManager.updatePreset(original, states: [makeState()]))
        #expect(presetManager.loadPreset(named: "Work_Home")?.states.isEmpty == true)
    }

    @Test func staleSelectionCannotReplaceRecreatedLayout() throws {
        #expect(presetManager.savePreset(name: "Work", states: [makeState()]))
        let original = try #require(presetManager.loadPreset(named: "Work"))
        #expect(presetManager.savePreset(name: "Work", states: []))
        #expect(!presetManager.updatePreset(original, states: original.states))
        #expect(presetManager.deletePreset(original) == nil)
        #expect(!presetManager.renamePreset(original, to: "Other"))
        #expect(presetManager.loadPreset(named: "Work")?.states.isEmpty == true)
    }

    @Test func deletingUpdatedPresetRestoresLatestContentDespiteCopy() throws {
        let directory = try #require(presetManager.layoutsDirectoryURL)
        try #require(presetManager.savePreset(name: "Work", states: []))
        let selection = try #require(presetManager.loadPreset(named: "Work"))
        let copy = directory.appendingPathComponent("Work copy.json")
        try FileManager.default.copyItem(at: directory.appendingPathComponent("Work.json"), to: copy)
        let latest = [makeState(windowId: 7)]
        try #require(presetManager.updatePreset(selection, states: latest))
        let deleted = try #require(presetManager.deletePreset(selection))
        #expect(presetManager.loadPresets().isEmpty)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        #expect(presetManager.restorePreset(deleted))
        #expect(presetManager.loadPreset(named: selection.name)?.states == latest)
    }

    @Test func sameTimestampOrdersByName() {
        let date = Date()
        for name in ["B", "A"] {
            #expect(presetManager.restorePreset(LayoutPreset(name: name, createdAt: date, states: [])))
        }
        #expect(presetManager.loadPresets().map(\.name) == ["A", "B"])
    }

    @Test func escapeCancelsConfirmation() {
        #expect(AlertFactory.confirmation(messageText: "確認").buttons.last?.keyEquivalent == "\u{1b}")
    }

    /// 複数WindowStateを持つプリセットが正しく保存・読み込みされることを検証
    @Test func multipleStatesInPreset() {
        let states = [
            makeState(imageName: "img1.png", originX: 10, originY: 20, windowId: 1),
            makeState(imageName: "img2.png", originX: 30, originY: 40, windowId: 2),
            makeState(imageName: "img3.png", originX: 50, originY: 60, windowId: 3),
            makeState(imageName: "img4.png", originX: 70, originY: 80, windowId: 4),
            makeState(imageName: "img5.png", originX: 90, originY: 100, windowId: 5)
        ]
        presetManager.savePreset(name: "FiveWindows", states: states)

        let loaded = presetManager.loadPreset(named: "FiveWindows")
        #expect(loaded != nil)
        #expect(loaded?.states.count == 5)
        #expect(loaded?.states == states)
    }

    /// WindowStateの全プロパティ(反転・回転・透過率・位置・サイズ)が保持されることを検証
    @Test func presetStatesPreserveWindowProperties() throws {
        let states = [
            makeState(
                imageName: "flipped.png",
                originX: 150,
                originY: 250,
                width: 500,
                height: 600,
                isFlippedHorizontally: true,
                rotationAngle: 45,
                opacityLevel: 0.7,
                windowId: 3
            ),
            makeState(
                imageName: "rotated.png",
                originX: 300,
                originY: 400,
                width: 200,
                height: 250,
                isFlippedHorizontally: false,
                rotationAngle: 180,
                opacityLevel: 0.5,
                windowId: 7
            )
        ]
        presetManager.savePreset(name: "PropertiesTest", states: states)

        let loaded = try #require(presetManager.loadPreset(named: "PropertiesTest"))
        let loadedStates = loaded.states

        #expect(loadedStates[0].imageName == "flipped.png")
        #expect(loadedStates[0].isFlippedHorizontally)
        #expect(abs(loadedStates[0].rotationAngle - 45) < AppConstants.floatingPointTolerance)
        #expect(abs(loadedStates[0].opacityLevel - 0.7) < AppConstants.floatingPointTolerance)
        #expect(loadedStates[0].windowId == 3)
        #expect(abs(loadedStates[0].originX - 150) < AppConstants.floatingPointTolerance)
        #expect(abs(loadedStates[0].originY - 250) < AppConstants.floatingPointTolerance)
        #expect(abs(loadedStates[0].width - 500) < AppConstants.floatingPointTolerance)
        #expect(abs(loadedStates[0].height - 600) < AppConstants.floatingPointTolerance)

        #expect(loadedStates[1].imageName == "rotated.png")
        #expect(!loadedStates[1].isFlippedHorizontally)
        #expect(abs(loadedStates[1].rotationAngle - 180) < AppConstants.floatingPointTolerance)
        #expect(abs(loadedStates[1].opacityLevel - 0.5) < AppConstants.floatingPointTolerance)
        #expect(loadedStates[1].windowId == 7)
    }

    // MARK: - Delete Then Exists Tests

    /// 削除後にpresetExistsがfalseを返すことを検証
    @Test func deleteThenPresetExistsFalse() {
        presetManager.savePreset(name: "WillBeDeleted", states: [makeState()])
        #expect(presetManager.presetExists(named: "WillBeDeleted"))

        presetManager.deletePreset(named: "WillBeDeleted")
        #expect(!presetManager.presetExists(named: "WillBeDeleted"))
    }

    // MARK: - Transform Version Migration Tests

    /// 旧形式のプリセットファイルでも反転ありの回転角が移行されることを検証
    @Test func legacyPresetFlippedRotationIsMigrated() throws {
        let layoutsDir = try #require(presetManager.layoutsDirectoryURL)
        let json = """
        {"id":"\(UUID().uuidString)","name":"Legacy","createdAt":"2026-01-01T00:00:00Z","states":[
          {"imageName":"a.png","originX":0,"originY":0,"width":100,"height":100,
           "isFlippedHorizontally":true,"rotationAngle":45}
        ]}
        """
        try json.write(to: layoutsDir.appendingPathComponent("Legacy.json"), atomically: true, encoding: .utf8)

        let preset = try #require(presetManager.loadPreset(named: "Legacy"))
        let state = try #require(preset.states.first)
        #expect(abs(state.rotationAngle - 315) < AppConstants.floatingPointTolerance)
    }

    // MARK: - Sanitization Tests

    /// 非有限値を含む状態でもプリセットを保存でき、値が補正されることを検証
    @Test func savePresetSanitizesNonFiniteValues() throws {
        let states = [
            makeState(imageName: "valid.png"),
            makeState(imageName: "nan.png", originX: .nan, width: .infinity, rotationAngle: .nan),
        ]
        presetManager.savePreset(name: "NaNPreset", states: states)

        let loaded = try #require(presetManager.loadPreset(named: "NaNPreset"))
        #expect(loaded.states.count == 2)
        #expect(loaded.states[0] == states[0])
        let sanitized = loaded.states[1]
        #expect(abs(sanitized.originX) < AppConstants.floatingPointTolerance)
        #expect(abs(sanitized.width - AppConstants.defaultWindowHeight) < AppConstants.floatingPointTolerance)
        #expect(abs(sanitized.rotationAngle) < AppConstants.floatingPointTolerance)
    }

}
