import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Sobani

extension ManagementPanelTestHost {
    func confirmSetDialog() throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        panel.makeFirstResponder(view)
        panel.sendEvent(event)
    }
}

extension WindowSessionTests {
    @Test func imageSetCanvasDragsAndNumericEntryChangeTheSameAdjustment() async throws {
        let set = try makeCats()
        let image = try #require(images.registeredImage(named: set.items[0].file)?.image)
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let adjustment = $editor.set.items[0].adjustment
        let canvas = PictureCanvas(image: image, canvas: set.canvas, adjustment: adjustment)
        let host = ManagementPanelTestHost(canvas.frame(width: 428, height: 428), size: CGSize(width: 428, height: 428))
        defer { host.panel.close() }
        let target = try #require(host.view.descendants(of: PictureDragView.self).first)
        #expect(!target.mouseDownCanMoveWindow)
        #expect(target.bounds.width == 424)
        func drag(from offset: CGSize, to end: CGSize) throws {
            let point = CGPoint(x: target.bounds.midX + offset.width, y: target.bounds.midY + offset.height)
            let hit = host.view.hitTest(target.convert(point, to: host.view.superview))
            #expect(hit === target)
            func event(_ type: NSEvent.EventType, at offset: CGSize) throws -> NSEvent {
                let local = CGPoint(x: target.bounds.midX + offset.width, y: target.bounds.midY + offset.height)
                return try #require(NSEvent.mouseEvent(
                    with: type, location: target.convert(local, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
            }
            target.mouseDown(with: try event(.leftMouseDown, at: offset))
            target.mouseDragged(with: try event(.leftMouseDragged, at: end))
        }
        try drag(from: .zero, to: CGSize(width: 60, height: 20))
        #expect(abs(adjustment.wrappedValue.offset.x - 0.15) < 0.001)
        adjustment.wrappedValue = PictureAdjustment(scale: 0.5)
        let radius = (target.bounds.width - 2 * PictureDragView.inset) / 4
        let corner = CGSize(width: radius, height: radius)
        let end = CGSize(width: radius + 40, height: radius + 40)
        try drag(from: corner, to: end)
        #expect(abs(adjustment.wrappedValue.scale - 0.7) < 0.001)
        let field = SetNumberField(title: "回転", value: adjustment.angle, range: -360...360)
        let input = ManagementPanelTestHost(field)
        defer { input.panel.close() }
        let control = try #require(input.view.descendants(of: NSTextField.self).first { $0.isEditable })
        input.panel.makeFirstResponder(control)
        try await input.waitForLayout { control.currentEditor() != nil }
        let text = try #require(control.currentEditor() as? NSTextView)
        text.selectAll(nil)
        text.insertText("35", replacementRange: text.selectedRange())
        try input.confirmSetDialog()
        try await input.waitForLayout { adjustment.wrappedValue.angle == 35 }
        editor.flush()
    }

    @Test func imageSetDragUsesTheInitialPositionAndRotatedCorners() {
        var change = PictureAdjustment(angle: 90)
        var drag = PictureDrag()
        let size = CGSize(width: 200, height: 100)
        drag.move(&change, by: CGSize(width: 30, height: 10), in: size)
        drag.move(&change, by: CGSize(width: 50, height: -50), in: size)
        #expect(change.offset == CGPoint(x: 0.25, y: -0.5))
        drag = PictureDrag()
        let corner = CGPoint(x: 1, y: 1)
        drag.resize(&change, by: CGSize(width: -50, height: 100), from: corner, size: size)
        #expect(abs(change.scale - 2) < 0.0001)
        #expect(change.offset == CGPoint(x: 0.25, y: -0.5))
    }

    @Test func imageSetSizeInputPreservesAspectRatioAndCanBeUndone() throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let pictures = SetPictureEditor(set: $editor.set, model: model)
        let item = pictures.binding(set.items[0])
        let shape = CGSize(width: 100, height: 200)
        let fields = PictureFields(adjustment: item.adjustment, canvas: set.canvas, size: shape)
        let width = SetNumberField(title: "幅", value: fields.factor(item.adjustment.scale, 200), range: 1...24000)
        #expect(width.commit("300") == "300")
        #expect(width.commit("abc") == "300")
        let frame = item.wrappedValue.adjustment.frame(for: shape, in: set.canvas)
        #expect(frame.size == CGSize(width: 300, height: 600))
        editor.flush()
        #expect(images.sets[set.id]?.items.first?.adjustment.scale == 1.5)
        pictures.fit()
        #expect(editor.set == set)
        editor.undo()
        #expect(item.wrappedValue.adjustment.scale == 1.5)
        #expect(editor.set.items[1] == set.items[1])
    }

    @Test func imageSetMultiSelectionAlignsAndCopiesWithoutAffectingOtherPictures() async throws {
        var set = try makeCats()
        set.items[1].adjustment = PictureAdjustment(offset: CGPoint(x: 0, y: 0.1), scale: 0.5, opacity: 0.6)
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let pictures = SetPictureEditor(set: $editor.set, model: model)
        pictures.select(set.items[1], extending: true)
        #expect(model.selectedPictures.count == 2)
        #expect(pictures.current == set.items[1])
        let preview = SetAlignmentPreview()
        let alignment = try #require(pictures.alignmentEditor(preview: preview))
        let host = ManagementPanelTestHost(alignment, size: CGSize(width: 620, height: 560))
        defer { host.panel.close() }
        try await host.waitForLayout { preview.samples.count == 2 }
        try host.confirmSetDialog()
        try await host.waitForLayout { editor.set.items[0].adjustment.scale == 0.5 }
        let aligned = editor.set.items[0].adjustment
        #expect(abs(aligned.offset.y - 0.1) < 0.001)
        #expect(aligned.opacity == 1)
        #expect(editor.set.items[2] == set.items[2])
        let copy = SetAlignmentPreview()
        copy.copying = true
        let copySheet = try #require(pictures.alignmentEditor(preview: copy))
        let copyHost = ManagementPanelTestHost(copySheet, size: CGSize(width: 620, height: 560))
        defer { copyHost.panel.close() }
        try await copyHost.waitForLayout { copy.samples.count == 2 }
        try copyHost.confirmSetDialog()
        try await copyHost.waitForLayout { editor.set.items[0].adjustment == copySheet.items[1].adjustment }
        editor.flush()
        #expect(images.sets[set.id]?.items.last == set.items.last)
    }

    @Test func imageSetReorderingRemovalAndExclusionPreserveRegisteredImages() throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let pictures = SetPictureEditor(set: $editor.set, model: model)
        let first = set.items[0]
        let provider = pictures.dragProvider(for: first)()
        #expect(!provider.registeredTypeIdentifiers.isEmpty)
        #expect(pictures.drop(on: set.items[2])([first.id.uuidString], .zero))
        #expect(editor.set.items.last == first)
        pictures.pick(first)
        pictures.select(set.items[1], extending: true)
        pictures.select(set.items[1], extending: true)
        #expect(model.selectedPictures == [first.id])
        pictures.include(false)
        #expect(editor.set.active.count == 2)
        let host = ManagementPanelTestHost(pictures)
        defer { host.panel.close() }
        let removed = pictures.binding(first)
        pictures.removeSelection()
        #expect(removed.wrappedValue.id == first.id)
        #expect(editor.set.items.count == 2)
        #expect(model.selectedPictures.isEmpty)
        #expect(images.registeredImageNames().count == 3)
        pictures.selectAll()
        #expect(pictures.alignmentEditor() != nil)
        pictures.reset()
        pictures.include(false)
        editor.flush()
        let detail = ManagementPanelTestHost(ImageSetDetail(model: model, set: editor.set))
        defer { detail.panel.close() }
        #expect(images.sets[set.id]?.active.isEmpty == true)
    }

    @Test func imageSetCropAndBackgroundRemovalPreserveTheSource() async throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let pictures = SetPictureEditor(set: $editor.set, model: model)
        let item = pictures.binding(set.items[0])
        let tools = SetPictureTools(item: item, model: model)
        let host = ManagementPanelTestHost(SetInspector(item: item, canvas: set.canvas, model: model, tools: tools))
        model.presentingWindow = host.panel
        defer {
            tools.close()
            host.panel.close()
        }
        tools.editCrop()
        let crop = try #require(tools.editor)
        crop.applyHistoryState(CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        crop.doneTapped()
        let saved = item.wrappedValue.adjustment.crop
        #expect(!saved.isEffectivelyEqual(to: .full))
        tools.editCrop()
        let reopened = try #require(tools.editor)
        reopened.resetTapped()
        reopened.cancelTapped()
        #expect(tools.editor == nil)
        #expect(item.wrappedValue.adjustment.crop == saved)
        let file = set.items[0].file
        tools.accept(.failure(.cancelled), file: file)
        #expect(images.sets.error == nil)
        tools.accept(.failure(.noForegroundDetected), file: file)
        #expect(images.sets.error == BackgroundRemovalError.noForegroundDetected.localizedDescription)
        tools.accept(.success(BackgroundRemovalResult(image: NSImage(), pngData: Data())), file: file)
        #expect(images.sets.error == L("background_removal.error.save_failed"))
        model.backgroundRemovalManager = BackgroundRemovalManager { image, _ in
            CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        tools.removeBackground()
        host.view.layoutSubtreeIfNeeded()
        try await host.waitForLayout { tools.removal == nil }
        #expect(item.wrappedValue.file != file)
        #expect(images.registeredFile(named: file) != nil)
        #expect(images.registeredImageNames().count == 4)
        editor.flush()
    }

    @Test func imageSetCreationSelectionUndoAndFileDialogs() async throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let list = ImageSetsView(model: model)
        let host = ManagementPanelTestHost(list)
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        model.setSearch = "ねこ"
        list.create()
        let set = try #require(images.sets[model.selectedSetID])
        model.setSearch = "新しい"
        let empty = ManagementPanelTestHost(ImageSetDetail(model: model, set: set))
        defer { empty.panel.close() }
        try await host.waitForLayout { host.view.descendants(of: NSTableView.self).first?.numberOfRows == 1 }
        model.setSearch = ""
        #expect(model.setSearch.isEmpty)
        let original = directory.appendingPathComponent("ねこ.png")
        try createTestPNGData().write(to: original)
        let editor = ImageSetEditor(model: model, set: set)
        model.presentFileDialog = { _, _ in [original] }
        setDialogAction(editor.openFiles)()
        try await host.waitForLayout { !editor.set.items.isEmpty }
        editor.saveBeforeQuit(Notification(name: NSApplication.willTerminateNotification))
        let first = try #require(images.sets[set.id]?.items.first)
        #expect(first.file == original.lastPathComponent)
        #expect(model.selectedPictures == [first.id])
        #expect(editor.drop([original]))
        #expect(editor.set.items.count == 2)
        #expect(editor.canUndo)
        editor.undo()
        #expect(editor.set.items == [first])
        editor.show()
        #expect(session.zOrderedWindows.first?.currentSet == editor.set)
        editor.duplicate()
        let copy = try #require(images.sets[model.selectedSetID])
        #expect(copy.id != set.id)
        #expect(copy.items == [first])
        let settings = ManagementPanelTestHost(editor.canvasSettings())
        defer { settings.panel.close() }
        let target = directory.appendingPathComponent("外出先.sobaniset")
        model.presentFileDialog = { _, _ in [target] }
        await editor.export()
        await list.load()
        let imported = try #require(images.sets[model.selectedSetID])
        #expect(imported.items.count == 1)
        #expect(imported.items.first?.file != first.file)
        editor.delete()
        #expect(images.sets[set.id] == nil)
        #expect(images.sets[model.selectedSetID] == copy)
        #expect(images.registeredFile(named: first.file) != nil)
    }

    @Test func imageSetDialogErrorsLeaveTheOriginalSetIntact() async throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(Text("テスト"))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        model.presentingWindow = host.panel
        model.presentFileDialog = { [directory] _, _ in [directory] }
        let list = ImageSetsView(model: model)
        let editor = ImageSetEditor(model: model, set: set)
        await list.load()
        #expect(images.sets.error?.contains("読み込めません") == true)
        #expect(list.showingError.wrappedValue)
        let message = try #require(images.sets.error)
        #expect(list.errorMessage() == Text(verbatim: message))
        list.showingError.wrappedValue = false
        #expect(images.sets.error == nil)
        #expect(list.errorMessage() == Text(verbatim: ""))
        editor.set.name = ""
        await editor.export()
        editor.undo()
        #expect(images.sets.error?.contains("書き出せません") == true)
        #expect(editor.drop([directory.appendingPathComponent("ない画像.png")]))
        #expect(images.sets.error?.contains("ない画像.png") == true)
        #expect(images.sets[set.id] == set)
    }

    @Test func imageSetChooserAddsOnlyPreviouslyUnusedPictures() async throws {
        let cats = try makeCats()
        var set = cats
        set.items = Array(cats.items.prefix(1))
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let editor = ImageSetEditor(model: model, set: set)
        let chooser = editor.chooser()
        #expect(chooser.matches("黒ねこ").count == 1)
        let host = ManagementPanelTestHost(chooser, size: CGSize(width: 490, height: 510))
        defer {
            host.panel.close()
            model.setPanelVisible(false)
        }
        let table = try #require(host.view.descendants(of: NSTableView.self).first)
        try await host.waitForLayout { table.numberOfRows == 2 }
        try host.clickRow(0, in: table)
        try await host.waitForLayout { table.selectedRow == 0 }
        try host.confirmSetDialog()
        try await host.waitForLayout { editor.set.items.count == 2 }
        #expect(editor.set.items[1].file != cats.items[0].file)
        editor.flush()
    }
}
