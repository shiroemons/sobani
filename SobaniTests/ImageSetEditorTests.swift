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
    @Test func imageSetTemplatesApplyOnceAndUndoKeepsThePictureEdit() async throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        let editor = ImageSetEditor(model: model, set: set)
        editor.set.items[0].name = "朝の白ねこ"
        let button = ScheduleTemplateButton(
            schedule: set.schedule, items: set.items, preferred: set.items[1].id, images: images, apply: editor.applySchedule
        )
        let sheet = ManagementPanelTestHost(button.editor(), size: CGSize(width: 604, height: 410))
        defer { sheet.panel.close() }
        #expect(editor.set.schedule == set.schedule)
        try sheet.confirmSetDialog()
        try await sheet.waitForLayout { editor.set.schedule.mode == .times }
        #expect(images.sets[set.id]?.schedule == editor.set.schedule)
        #expect(model.setSection == 1)
        editor.undo()
        #expect(images.sets[set.id]?.schedule == set.schedule)
        #expect(editor.set.items.first?.name == "朝の白ねこ")
        editor.undo()
        #expect(editor.set == set)
    }

    @Test func imageSetTemplatePreviewsDoNotChangeTheScheduleUntilApplied() throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        let editor = ImageSetEditor(model: model, set: set)
        for kind in ScheduleTemplateDraft.Kind.allCases {
            var draft = ScheduleTemplateDraft(items: set.items, preferred: nil)
            draft.kind = kind
            draft.slots[0].minute = 720
            let preview = ScheduleTemplateView(schedule: set.schedule, draft: draft, images: images, apply: editor.applySchedule)
            let host = ManagementPanelTestHost(preview, size: CGSize(width: 604, height: 410))
            host.panel.close()
            #expect(editor.set == set)
            #expect(images.sets[set.id] == set)
        }
    }

    @Test func imageSetScheduleControlsKeepValidDatesAndPriorities() throws {
        let set = try makeCats()
        @Bindable var model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: set)
        let plan = $editor.set.schedule
        let screen = SetScheduleView(schedule: plan, items: set.items, images: images)
        screen.add(.period)
        screen.add(.weekly)
        screen.move([1], to: 0)
        let row = ExceptionRow(rule: plan.exceptions[0], items: set.items, images: images, schedule: plan)
        row.weekday(1).wrappedValue = false
        row.weekday(3).present()
        #expect(row.weekday(3).wrappedValue)
        #expect(editor.set.schedule.exceptions[0].weekdays == [3, 7])
        row.move(1)
        #expect(editor.set.schedule.exceptions.first?.kind == .period)
        let start = editor.set.schedule.anchor.date
        plan.exceptions[0].endDay.date.wrappedValue = start.addingTimeInterval(86400)
        plan.exceptions[0].startDay.date.wrappedValue = start.addingTimeInterval(259200)
        let period = editor.set.schedule.exceptions[0]
        #expect(period.startDay == period.endDay)
        #expect(period.isValid)
        row.remove()
        #expect(editor.set.schedule.exceptions.first?.kind == .weekly)
        editor.set.schedule.times = []
        screen.addTime()
        screen.addTime()
        #expect(editor.set.schedule.times.map(\.minute) == [60, 120])
        let clock = MinutePicker(label: "開始", minute: plan.times[1].minute)
        clock.time.wrappedValue = ScheduleDay.clockTime(60, on: start)
        #expect(ImageSchedule.minute(of: clock.time.wrappedValue) == 60)
        plan.mode.wrappedValue = .times
        let slots = editor.set.schedule.times
        editor.set.schedule.exceptions = []
        #expect(editor.set.schedule.slot(at: clock.time.wrappedValue).rule == slots[1].id)
        screen.removeTime(slots[0].id)
        #expect(editor.set.schedule.times == [slots[1]])
        plan.interval.wrappedValue = 0
        #expect(editor.set.schedule.interval == 1)
        let toggle = $model.selectedSetID.hasOverride(default: set.id)
        toggle.present()
        #expect(toggle.wrappedValue)
        toggle.wrappedValue = false
        #expect(model.selectedSetID == nil)
        editor.flush()
    }

    @Test(arguments: [4, 5, 6])
    func imageSetCalendarFitsTheLastWeekAboveItsCaption(rows: Int) {
        let available: CGFloat = 270
        let height = SetCalendarView.dayCellHeight(in: available, rows: rows)
        #expect(height >= 32)
        #expect(24 + (height + 4) * CGFloat(rows) <= available)
    }

    @Test func imageSetCalendarKeepsTimeColumnAlignedAcrossHours() {
        func width(at hour: Int) -> CGFloat {
            let time = ScheduleDay.clockTime(hour * 60, on: Date(timeIntervalSinceReferenceDate: 0))
            let label = SetCalendarView.eventTime(time).environment(\.locale, Locale(identifier: "ja_JP"))
            return NSHostingController(rootView: label).sizeThatFits(in: CGSize(width: 180, height: 40)).width
        }
        let noon = width(at: 12)
        #expect(noon > 0)
        #expect(abs(width(at: 7) - noon) <= 1)
        #expect(abs(width(at: 0) - noon) <= 1)
    }

    @Test func imageSetEmptyCalendarStillNavigatesDays() async throws {
        let set = ImageSet(name: "空")
        let cursor = SetCalendarCursor()
        let host = ManagementPanelTestHost(SetCalendarView(set: set, images: images, cursor: cursor))
        defer { host.panel.close() }
        try await host.waitForLayout { !cursor.events.isEmpty }
        cursor.weekly = true
        cursor.move(1)
        try await host.waitForLayout { cursor.events.first == ScheduleDay(date: cursor.date).date }
        #expect(set.selection(at: cursor.date) == nil)
    }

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

    @Test func imageSetPositionAndSizeFieldsShareColumns() throws {
        let size = CGSize(width: 6000, height: 4000)
        let editor = PictureFields(adjustment: .constant(PictureAdjustment()), canvas: size, size: size)
        let host = ManagementPanelTestHost(editor, size: CGSize(width: 224, height: 320))
        defer { host.panel.close() }
        let fields = host.view.descendants(of: NSTextField.self)
        func frame(_ title: String) throws -> CGRect {
            let field = try #require(fields.first { $0.placeholderString == title })
            return field.convert(field.bounds, to: host.view)
        }

        for (upperTitle, lowerTitle) in [("X", "幅"), ("Y", "高さ"), ("倍率", "回転")] {
            let upper = try frame(upperTitle)
            let lower = try frame(lowerTitle)
            #expect(abs(upper.minX - lower.minX) <= 1)
            #expect(abs(upper.maxX - lower.maxX) <= 1)
            #expect(upper.maxY < lower.minY)
        }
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

    @Test func imageSetSidebarResetsTheEditorOnlyWhenSelectionChanges() throws {
        let cats = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        let selection = ImageSetsView(model: model).selection
        selection.wrappedValue = cats.id
        model.selectedPictures = [cats.items[0].id]
        model.setSection = 2
        selection.wrappedValue = cats.id
        #expect(selection.wrappedValue == cats.id)
        #expect(model.selectedPictures == [cats.items[0].id])
        #expect(model.setSection == 2)
        selection.wrappedValue = nil
        #expect(model.selectedSetID == nil)
        #expect(model.selectedPictures.isEmpty)
        #expect(model.setSection == 0)
    }

    @Test(arguments: [false, true])
    func imageSetHeaderAlignsNameAndActionsWithOrWithoutWindows(inUse: Bool) throws {
        let set = inUse ? try makeCats() : ImageSet(name: "新しいセット")
        if inUse { session.addSetWindow(set) }
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(
            ImageSetDetail(model: model, set: set),
            size: CGSize(width: 670, height: 760)
        )
        defer {
            host.panel.close()
            model.setPanelVisible(false)
        }
        let name = try #require(host.view.descendants(of: NSTextField.self).first { $0.stringValue == set.name })
        let menu = try #require(host.view.descendants(of: NSPopUpButton.self).first)
        let fieldFrame = name.convert(name.bounds, to: host.view)
        let menuFrame = menu.convert(menu.bounds, to: host.view)
        #expect(fieldFrame.maxX < menuFrame.minX)
        #expect(abs(fieldFrame.midY - menuFrame.midY) <= 1)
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
        table.selectRowIndexes(IndexSet(integersIn: 0..<2), byExtendingSelection: false)
        try await host.waitForLayout { table.numberOfSelectedRows == 2 }
        try host.confirmSetDialog()
        try await host.waitForLayout { editor.set.items.count == 3 }
        #expect(editor.set.items[0] == cats.items[0])
        #expect(Set(editor.set.items.map(\.file)) == Set(cats.items.map(\.file)))
        editor.flush()
    }

    @Test func imageSetChooserRecoversFromNoAvailableImagesAndEmptySearchResults() async throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let editor = ImageSetEditor(model: model, set: set)
        let host = ManagementPanelTestHost(editor.chooser(), size: CGSize(width: 490, height: 510))
        defer {
            host.panel.close()
            model.setPanelVisible(false)
        }
        let list = try #require(host.view.descendants(of: NSTableView.self).first)
        #expect(list.numberOfRows == 0)
        let image = try #require(images.registerPNGData(try createTestPNGData(), name: "茶ねこ"))
        model.refreshRegisteredImageNames()
        try await host.waitForLayout { list.numberOfRows == 1 }

        let search = try #require(host.view.descendants(of: NSTextField.self).first { $0.isEditable })
        host.panel.makeFirstResponder(search)
        let text = try #require(search.currentEditor() as? NSTextView)
        text.insertText("白ねこ", replacementRange: text.selectedRange())
        try await host.waitForLayout { list.numberOfRows == 0 }
        text.selectAll(nil)
        text.insertText("茶", replacementRange: text.selectedRange())
        try await host.waitForLayout { list.numberOfRows == 1 }
        list.selectRowIndexes([0], byExtendingSelection: false)
        try await host.waitForLayout { list.numberOfSelectedRows == 1 }
        try host.confirmSetDialog()
        try await host.waitForLayout { editor.set.items.last?.file == image }
    }

    @Test func imageSetScheduleEditingAndCandidateLists() throws {
        let cats = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        @Bindable var editor = ImageSetEditor(model: model, set: cats)
        var schedule = ImageSchedule(mode: .interval)
        var annual = ScheduleException(kind: .annual)
        let previous = annual.startDay
        annual.startDay = ScheduleDay(date: previous.date.addingTimeInterval(172800))
        #expect(annual.endDay == annual.startDay)
        annual.allDay = false
        #expect(!annual.allDay)
        annual.start = 1200
        annual.end = 420
        let weekend = ScheduleException(weekdays: [])
        schedule.exceptions = [weekend, annual]
        schedule.moveException(annual.id, by: -1)
        #expect(schedule.exceptions.first == annual)
        let plan = ManagementPanelTestHost(SetScheduleView(schedule: .constant(schedule), items: cats.items, images: images))
        defer { plan.panel.close() }
        schedule.removeException(weekend.id)
        #expect(schedule.exceptions == [annual])
        let count = schedule.times.count
        schedule.addTime()
        #expect(schedule.times.count == count + 1)
        schedule.removeTime(schedule.times[0].id)
        #expect(schedule.times.count == count)
        schedule.mode = .times
        schedule.times[1].minute = schedule.times[0].minute
        let times = ManagementPanelTestHost(SetScheduleView(schedule: .constant(schedule), items: [], images: images))
        defer { times.panel.close() }
        let picker = SelectionPicker(value: $editor.set.schedule.selection, items: cats.items, images: images)
        picker.choose(cats.items[0].id)
        picker.choose(cats.items[1].id)
        picker.choose(cats.items[0].id)
        #expect(editor.set.schedule.selection.ids == [cats.items[1].id])
        let host = ManagementPanelTestHost(picker.choices())
        defer { host.panel.close() }
        editor.set.schedule.selection.order = .fixed
        picker.choose(cats.items[2].id)
        let fixed = ManagementPanelTestHost(picker.choices())
        defer { fixed.panel.close() }
        #expect(editor.set.schedule.selection.ids == [cats.items[2].id])
        editor.flush()
    }

    @Test func imageSetWindowSheetKeepsTheSameSizeForLongSetNames() throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        let options = try #require(window.playback)
        func size(for set: ImageSet) -> CGSize {
            let sheet = WindowScheduleSheet(window: window, set: set, options: options)
            let host = NSHostingController(rootView: sheet)
            return host.sizeThatFits(in: CGSize(width: 680, height: 650))
        }

        var renamed = set
        renamed.name = String(repeating: "お気に入りのねこ", count: 24)
        #expect(size(for: renamed) == size(for: set))
    }

    @Test func imageSetWindowSheetAppliesOnlyToTheChosenWindow() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        session.addSetWindow(set)
        let left = try #require(session.zOrderedWindows.first)
        let right = try #require(session.zOrderedWindows.last)
        let shared = try #require(left.playback)
        let linked = ManagementPanelTestHost(SetWindowControls(window: left, set: set, options: shared).editor())
        defer { linked.panel.close() }
        var options = shared
        options.transition = SetTransition(style: .slide)
        options.customSchedule = ImageSchedule(mode: .interval)
        options.independentSeed = 2
        let panel = WindowScheduleSheet(window: left, set: set, options: options)
        let host = ManagementPanelTestHost(panel, size: CGSize(width: 680, height: 650))
        defer { host.panel.close() }
        try host.confirmSetDialog()
        try await host.waitForLayout { left.playback == options }
        #expect(right.playback == shared)
        #expect(images.sets[set.id] == set)
    }

    @Test func imageSetWindowPickerTracksOnlyWindowsUsingTheEditedSet() async throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let editor = ImageSetEditor(model: model, set: set)
        #expect(editor.scopeLabel == "このセットに自動保存")
        let empty = ManagementPanelTestHost(SetWindowPicker(model: model, set: set, request: .init(windowID: nil)))
        empty.panel.close()
        session.addSetWindow(set)
        let right = try #require(session.zOrderedWindows.first)
        editor.openWindowSettings()
        #expect(model.setWindowRequest?.windowID == right.windowId)
        let single = ManagementPanelTestHost(editor.windowPicker(try #require(model.setWindowRequest)))
        single.panel.close()
        model.setWindowRequest = nil
        session.addSetWindow(set)
        let left = try #require(session.zOrderedWindows.first)
        var other = set
        other.id = UUID()
        try #require(images.sets.put(other))
        session.addSetWindow(other)
        model.triggerRefresh()
        #expect(editor.windows.map(\.id) == [left.windowId, right.windowId])
        #expect(editor.scopeLabel.contains("2つのウィンドウ"))
        model.setSection = 1
        #expect(editor.scopeLabel.contains("2 / 2 ウィンドウが連動"))
        left.configureSet(.init(setID: set.id, customSchedule: ImageSchedule(mode: .times)))
        model.triggerRefresh()
        #expect(editor.scopeLabel.contains("1 / 2 ウィンドウが連動"))
        model.setSection = 2
        #expect(editor.scopeLabel.contains("プレビュー"))
        editor.openWindowSettings()
        let request = try #require(model.setWindowRequest)
        #expect(request.windowID == nil)
        let picker = editor.windowPicker(request)
        let host = ManagementPanelTestHost(picker)
        defer { host.panel.close() }
        let row = picker.row(window: left, info: try #require(editor.windows.first))
        let otherRow = picker.row(window: right, info: try #require(editor.windows.last))
        otherRow.highlight(true)
        row.highlight(true)
        otherRow.highlight(false)
        #expect(left.window.contentView?.layer?.borderWidth == 3)
        #expect(right.window.contentView?.layer?.borderWidth == 0)
        row.highlight(false)
        #expect(left.window.contentView?.layer?.borderWidth == 0)
        row.select()
        #expect(request.windowID == left.windowId)
        try await host.waitForLayout { model.highlightedSetWindow === left }
        model.setPanelVisible(false)
        #expect(model.setWindowRequest == nil)
        #expect(left.window.contentView?.layer?.borderWidth == 0)
    }

    @Test func imageSetManualPreviewSurvivesTransitionChangesOnlyUntilTheNextSlot() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        window.nextPicture()
        let now = Date()
        var draft = try #require(window.playback)
        let manual = try #require(window.displayedPicture)
        draft.transition = SetTransition(style: .slide)
        let preview = try #require(window.setForecast(in: set, at: now, settings: draft))
        #expect(preview.current.picture == manual)
        #expect(preview.current.reason.title == "手動で表示中")
        let host = ManagementPanelTestHost(WindowScheduleSheet(window: window, set: set, options: draft))
        defer { host.panel.close() }
        try host.confirmSetDialog()
        try await host.waitForLayout { window.playback == draft }
        #expect(window.displayedPicture == manual)
        let next = try #require(preview.next)
        let future = try #require(window.setForecast(in: set, at: next.date, settings: draft))
        #expect(future.current.reason.title == next.reason.title)
        window.refreshSet(at: next.date, animated: false)
        #expect(window.displayedPicture == next.picture)
        #expect(window.manualSlot == nil)
    }

    @Test func imageSetWindowSettingsRespectManualSelectionPauseAndChangingSets() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        window.nextPicture()
        let common = try #require(window.playback)
        let controls = SetWindowControls(window: window, set: set, options: common)
        #expect(controls.forecast(at: Date())?.current.picture == window.displayedPicture)
        #expect(controls.forecast(at: Date())?.current.reason.title == "手動で表示中")
        let options = SetPlayback(setID: set.id, independentSeed: 2, customSchedule: ImageSchedule(mode: .times))
        let preview = try #require(window.setForecast(in: set, at: Date(), settings: options))
        #expect(preview.current.reason.title != "手動で表示中")
        #expect(preview.current.picture == set.selection(at: preview.current.date, playback: options))
        let custom = WindowScheduleSheet(window: window, set: set, options: options)
        let host = ManagementPanelTestHost(custom, size: CGSize(width: 680, height: 650))
        defer { host.panel.close() }
        window.toggleSetPause()
        let paused = try #require(window.playback?.paused)
        let forecast = try #require(window.setForecast(in: set, at: Date(), settings: options))
        #expect(forecast.current.picture.id == paused)
        #expect(forecast.current.reason.title == "一時停止中")
        #expect(forecast.next == nil)
        try host.confirmSetDialog()
        try await host.waitForLayout { window.playback?.customSchedule == options.customSchedule }
        let applied = try #require(window.playback)
        #expect(applied.paused == paused)
        let reset = applied.sharedSettings
        #expect(reset == SetPlayback(setID: set.id, paused: paused))
        let shared = WindowScheduleSheet(window: window, set: set, options: reset)
        let resetHost = ManagementPanelTestHost(shared)
        defer { resetHost.panel.close() }
        try resetHost.confirmSetDialog()
        try await resetHost.waitForLayout { window.playback == reset }
        #expect(window.displayedPicture?.id == paused)
        #expect(window.selectRegisteredImage(named: set.items[0].file))
        #expect(window.setForecast(in: set, at: Date(), settings: options) == nil)
        try host.confirmSetDialog()
        #expect(window.playback == nil)
    }

    @Test func imageSetTemplateForOneWindowStaysInTheSheetUntilConfirmed() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        var draft = SetPlayback(setID: set.id, independentSeed: 1, customSchedule: set.schedule)
        let button = ScheduleTemplateButton(
            schedule: set.schedule, items: set.items, preferred: nil,
            images: images, playback: draft, apply: { draft.customSchedule = $0 }
        )
        let template = ManagementPanelTestHost(button.editor(), size: CGSize(width: 604, height: 410))
        defer { template.panel.close() }
        try template.confirmSetDialog()
        try await template.waitForLayout { draft.customSchedule?.mode == .times }
        #expect(window.playback?.customSchedule == nil)
        let panel = ManagementPanelTestHost(WindowScheduleSheet(window: window, set: set, options: draft))
        defer { panel.panel.close() }
        try panel.confirmSetDialog()
        try await panel.waitForLayout { window.playback == draft }
        #expect(images.sets[set.id] == set)
    }

    @Test func imageSetCalendarPlaysOneDayWithoutChangingTheWindow() async throws {
        var cats = try makeCats()
        session.addSetWindow(cats)
        let window = try #require(session.zOrderedWindows.first)
        let original = window.displayedPicture
        let cursor = SetCalendarCursor()
        let day = cats.schedule.anchor.date
        cursor.now()
        cursor.select(day)
        cursor.move(1)
        #expect(cursor.date > day)
        cursor.toggle()
        #expect(cursor.playing)
        cursor.previewDate.wrappedValue = day
        #expect(cursor.previewDate.wrappedValue == day)
        #expect(!cursor.playing)
        cursor.weekly = true
        cursor.move(-1)
        #expect(ScheduleDay(date: cursor.date).number == cats.schedule.anchor.number - 7)
        cursor.move(1)
        cats.schedule.exceptions = [ScheduleException(title: "誕生日", kind: .period), ScheduleException(kind: .annual)]
        let calendar = SetCalendarView(set: cats, images: images, cursor: cursor)
        let host = ManagementPanelTestHost(calendar)
        defer { host.panel.close() }
        try await host.waitForLayout { cursor.events == [day] }
        cursor.toggle()
        try await host.waitForLayout { !cursor.playing }
        #expect(cursor.date == day)
        cursor.next()
        #expect(cursor.date > day)
        cursor.previous()
        #expect(cursor.date == day)
        cursor.previous()
        #expect(cursor.date < day)
        #expect(window.displayedPicture == original)
    }

    @Test func imageSetForecastReservesSpaceForTomorrowEvenWithLongNames() throws {
        var set = try makeCats()
        let day = set.schedule.anchor.date
        let tomorrow = ScheduleDay(date: try #require(ScheduleDay.calendar.date(byAdding: .day, value: 1, to: day)))
        let title = String(repeating: "長い名前の写真", count: 8)
        for index in set.items.indices { set.items[index].name = title }
        set.schedule.minute = 720
        set.schedule.exceptions = [
            ScheduleException(title: title, kind: .annual, startDay: tomorrow, endDay: tomorrow, start: 1080)
        ]
        func measure(at minute: Int, width: CGFloat) throws -> CGSize {
            let forecast = try #require(SetForecast(set: set, at: ScheduleDay.clockTime(minute, on: day)))
            let host = NSHostingController(rootView: SetForecastView(forecast: forecast, images: images))
            return host.sizeThatFits(in: CGSize(width: width, height: 200))
        }

        // 正午を過ぎたら、同じ切り替え時刻に「明日」を添える幅が必要になる。
        let morning = try measure(at: 600, width: 0)
        let afternoon = try measure(at: 840, width: 0)
        #expect(afternoon.width > morning.width)
        let compact = try measure(at: 840, width: 360)
        #expect(compact.width <= 360)
        #expect(compact.height == (try measure(at: 840, width: 800).height))
    }

    @Test func imageSetForecastShowsSpecialDaysWithoutSwitchingTheEditorSelection() async throws {
        var set = try makeCats()
        let today = set.schedule.anchor.date
        let date = ScheduleDay.clockTime(600, on: today)
        let tomorrow = ScheduleDay(date: try #require(ScheduleDay.calendar.date(byAdding: .day, value: 1, to: today)))
        set.schedule.mode = .times
        set.schedule.exceptions = [ScheduleException(title: "誕生日", kind: .annual, startDay: tomorrow, endDay: tomorrow)]
        let forecast = try #require(SetForecast(set: set, at: date))
        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedPictures = [set.items[2].id]
        let panel = ManagementPanelTestHost(ImageSetDetail(model: model, set: set))
        defer { panel.panel.close() }
        let host = NSHostingController(rootView: SetForecastView(forecast: forecast, images: images).adaptive)
        let wide = host.sizeThatFits(in: CGSize(width: 520, height: 200))
        let narrow = host.sizeThatFits(in: CGSize(width: 188, height: 200))
        #expect(narrow.width <= 188)
        #expect(narrow.height > wide.height)
        try await panel.waitForLayout { !panel.view.descendants(of: RotationDialView.self).isEmpty }
        #expect(forecast.tomorrow?.displayTitle == "誕生日")
        #expect(forecast.current.picture.id == set.items[0].id)
        #expect(forecast.next?.picture.id == set.items[1].id)
        #expect(model.selectedPictures == [set.items[2].id])
    }
}
