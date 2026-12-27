import AppKit
import SwiftUI
import Testing
@testable import Sobani

private final class AcceptedOpenPanel: NSOpenPanel {
    var selected: [URL] = []
    override var urls: [URL] { selected }

    override func beginSheetModal(for window: NSWindow, completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void) {
        Task { @MainActor in handler(.OK) }
    }
}

private final class AcceptedSavePanel: NSSavePanel {
    var destination: URL?
    override var url: URL? { destination }

    override func beginSheetModal(for window: NSWindow, completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void) {
        Task { @MainActor in handler(.OK) }
    }
}

extension RegisteredImagePreviewTests {
    @Test func leavingTheRowRestoresThePlaceholderAndReleasesThePreview() throws {
        var hover = RegisteredImagePreviewState()
        let proposal = CGSize(width: 300, height: 300)
        weak var displayed: NSImage?
        try autoreleasepool {
            let host = NSHostingController(rootView: ImagePickerPreview(hover: hover))
            let placeholder = host.sizeThatFits(in: proposal)
            let image = try DraggableImageViewImageReplacementTests.makeImage(width: 320, height: 320)
            hover.update("photo.png", isVisible: true) { _ in image }
            displayed = image
            host.rootView = ImagePickerPreview(hover: hover)
            #expect(host.sizeThatFits(in: proposal) == CGSize(width: 150, height: 150))
            hover.update("photo.png", isVisible: false) { _ in
                Issue.record("退出時に画像が再読み込みされた")
                return nil
            }
            host.rootView = ImagePickerPreview(hover: hover)
            #expect(host.sizeThatFits(in: proposal) == placeholder)
        }
        #expect(hover.preview == nil)
        #expect(displayed == nil)
    }
}

extension ManagementPanelHostingTests {
    @Test func longImageNamesDoNotPushTheRestOfTheDetailsDown() {
        func height(for name: String) -> CGFloat {
            let labels = DetailInfoLabels(name: name, number: "ID 1", detail: "400 × 400 pt")
            let host = NSHostingController(rootView: labels)
            return host.sizeThatFits(in: CGSize(width: 200, height: 1000)).height
        }

        let title = "いつものねこ"
        #expect(height(for: String(repeating: title, count: 30)) <= height(for: title + "\n" + title))
    }

    @Test func cropOverlayUsesSquareBoundsForMissingDimensions() {
        let overlay = CropOverlayPreviewView(originalImage: NSImage(size: .zero), cropRect: .full)
        let host = NSHostingController(rootView: overlay)
        let size = host.sizeThatFits(in: CGSize(width: 250, height: 100))
        #expect(size == CGSize(width: 100, height: 100))
    }
}

extension ManagementPanelControllerTests {
    @Test func initialFrameFitsTheAvailableSpaceIncludingTheToolbar() {
        let toolbarHeight: CGFloat = 52
        func frameSize(width: CGFloat, height: CGFloat) -> CGSize {
            ManagementPanelController.initialFrameSize(
                available: CGSize(width: width, height: height),
                toolbarHeight: toolbarHeight
            )
        }

        let large = frameSize(width: 1600, height: 1000)
        #expect(large.width == AppConstants.managementPanelWidth)
        #expect(large.height - toolbarHeight == AppConstants.managementPanelHeight)
        #expect(frameSize(width: 1080, height: 660) == CGSize(width: 1048, height: 628))

        let smallest = frameSize(width: 1024, height: 630)
        let minimum = AppConstants.managementPanelMinimumContentSize
        #expect(smallest.width == minimum.width)
        #expect(smallest.height - toolbarHeight == minimum.height)
    }
}

extension WindowSessionTests {
    @Test func imageSetPanelFitsTheVisibleScreenAndKeepsTheChosenSizeOnReopen() async throws {
        let set = try makeCats()
        let controller = ManagementPanelController(appDelegate: session)
        controller.showSet(set.id, picture: set.items.first?.id)
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let view = try #require(panel.contentView)
        let host = ManagementPanelTestHost(panel: panel, view: view)
        try await host.waitForLayout { !view.descendants(of: PictureDragView.self).isEmpty }

        let available = panel.visibleScreenFrame.size
        let compact = panel.minSize
        #expect(panel.frame.width <= max(available.width, compact.width))
        #expect(panel.frame.height <= max(available.height, compact.height))
        panel.setFrame(CGRect(origin: panel.frame.origin, size: compact), display: true)
        view.layoutSubtreeIfNeeded()
        #expect(panel.frame.size == compact)
        let canvas = try #require(view.descendants(of: PictureDragView.self).first)
        #expect(panel.contentLayoutRect.contains(canvas.convert(canvas.bounds, to: nil)))

        let scale = try #require(view.descendants(of: NSTextField.self).first { $0.placeholderString == "倍率" })
        let inspector = try #require(scale.enclosingScrollView)
        let document = try #require(inspector.documentView)
        try await host.waitForLayout { inspector.contentSize.height < document.bounds.height && !scale.bounds.isEmpty }
        let center = scale.convert(scale.bounds, to: document).midY
        document.scroll(NSPoint(x: 0, y: center - inspector.contentSize.height / 2))
        try await host.waitForLayout {
            inspector.documentVisibleRect.minY > 0 && inspector.documentVisibleRect.contains(scale.convert(scale.bounds, to: document))
        }
        #expect(panel.contentLayoutRect.contains(inspector.convert(inspector.bounds, to: nil)))

        controller.close()
        controller.show()
        try await host.waitForLayout { !view.descendants(of: PictureDragView.self).isEmpty }
        #expect(panel.frame.size == compact)
    }

    @Test func openingTheLastPictureRevealsItsEntireThumbnail() async throws {
        var set = try makeCats()
        let file = try #require(set.items.last?.file)
        set.items = (1...12).map { SetPicture(file: file, name: "季節の写真 \($0)") }
        try #require(images.sets.put(set))
        let controller = ManagementPanelController(appDelegate: session)
        controller.showSet(set.id, picture: set.items.last?.id)
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let view = try #require(panel.contentView)
        let host = ManagementPanelTestHost(panel: panel, view: view)
        func lastThumbnailIsVisible() -> Bool {
            view.descendants(of: NSScrollView.self).contains { scroll in
                guard let document = scroll.documentView, document.bounds.width > scroll.contentSize.width else { return false }
                return scroll.documentVisibleRect.minX > 0 && document.bounds.maxX - scroll.documentVisibleRect.maxX <= 4
            }
        }
        try await host.waitForLayout(until: lastThumbnailIsVisible)
        panel.setFrame(CGRect(origin: panel.frame.origin, size: panel.minSize), display: true)
        try await host.waitForLayout(until: lastThumbnailIsVisible)
    }

    @Test func openingASetOutsideTheVisibleListRevealsItsRow() async throws {
        let set = try makeCats()
        let others = (1...22).map { ImageSet(name: "思い出 \($0)") }
        try #require(images.sets.save(others + [set]))
        let controller = ManagementPanelController(appDelegate: session)
        controller.showSet(set.id, picture: set.items.last?.id)
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let host = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let model = host.rootView.viewModel
        let parent = ManagementPanelTestHost(panel: panel, view: host.view)
        let table = try #require(host.view.descendants(of: NSTableView.self).first { $0.numberOfRows == others.count + 1 })
        func selectedRowIsVisible(_ row: Int) -> Bool {
            guard table.selectedRow == row, row < table.numberOfRows else { return false }
            let rect = table.rect(ofRow: row)
            return rect.minY >= table.visibleRect.minY && rect.maxY <= table.visibleRect.maxY
        }
        try await parent.waitForLayout { selectedRowIsVisible(others.count) }
        panel.setFrame(CGRect(origin: panel.frame.origin, size: panel.minSize), display: true)
        try await parent.waitForLayout { selectedRowIsVisible(others.count) }
        model.setSearch = "ねこ"
        try await parent.waitForLayout { table.numberOfRows == 1 && selectedRowIsVisible(0) }
        let list = ImageSetsView(model: model)
        list.clearSearch()
        try await parent.waitForLayout { selectedRowIsVisible(others.count) }
        controller.showSet(others[0].id, picture: nil)
        try await parent.waitForLayout { selectedRowIsVisible(0) }
        list.create()
        try await parent.waitForLayout { selectedRowIsVisible(others.count + 1) }
    }

    @Test func customScheduleFitsThePanelFromBothWindowSettingsButtons() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        var options = try #require(window.playback)
        options.customSchedule = ImageSchedule(mode: .times)
        options.transition = SetTransition(style: .slide)
        window.configureSet(options)
        let controller = ManagementPanelController(appDelegate: session)
        controller.showSet(set.id, picture: nil)
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let host = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let model = host.rootView.viewModel
        let controls = SetWindowControls(window: window, set: set, options: options, panel: panel)
        panel.setFrame(CGRect(origin: panel.frame.origin, size: panel.minSize), display: true)
        let available = panel.contentLayoutRect.size
        let details = NSHostingController(rootView: controls.editor())
        #expect(details.sizeThatFits(in: available).height <= available.height)

        let parent = ManagementPanelTestHost(panel: panel, view: host.view)
        model.setWindowRequest = .init(windowID: window.windowId)
        defer { model.setWindowRequest = nil }
        try await parent.waitForLayout {
            panel.attachedSheet?.contentView?.descendants(of: NSScrollView.self).isEmpty == false
        }
        let sheet = try #require(panel.attachedSheet)
        #expect(sheet.frame.height <= available.height)
        let form = try #require(sheet.contentView?.descendants(of: NSScrollView.self).first)
        #expect(form.contentSize.height > 100)
        #expect(try #require(form.documentView).bounds.height > form.contentSize.height)
    }

    @Test func managementSplitKeepsWindowControlsInsideBothPanes() throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        session.addSetWindow(try makeCats())
        model.setPanelVisible(true)
        model.selectedWindowIds = [try #require(model.windows.first?.id)]
        let host = ManagementPanelTestHost(
            WindowManagementView(viewModel: model).environment(\.panelGlass, .active),
            size: CGSize(width: 1000, height: 760)
        )
        defer {
            host.panel.close()
            model.setPanelVisible(false)
        }
        let split = try #require(host.view.descendants(of: NSSplitView.self).first)
        func minimumWidth(of content: some View) -> CGFloat {
            let root = content.modifier(PanelSurface()).environment(\.panelGlass, .active)
            let controller = NSHostingController(rootView: root)
            return controller.sizeThatFits(in: CGSize(width: 0, height: split.bounds.height)).width
        }

        let list = try #require(split.arrangedSubviews.first)
        split.setPosition(160, ofDividerAt: 0)
        host.view.layoutSubtreeIfNeeded()
        #expect(list.bounds.width >= minimumWidth(of: WindowListView(viewModel: model)))
        let detail = try #require(split.arrangedSubviews.last)
        split.setPosition(split.bounds.width - 160, ofDividerAt: 0)
        host.view.layoutSubtreeIfNeeded()
        #expect(detail.bounds.width >= minimumWidth(of: WindowDetailView(viewModel: model)))
    }

    @Test func windowListDistinguishesTwoWindowsShowingTheSamePicture() throws {
        let set = try makeCats()
        session.addSetWindow(set)
        session.addSetWindow(set)
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let windows = model.windows(using: set.id)
        try #require(windows.count == 2)
        #expect(windows[0].displayName == windows[1].displayName)
        #expect(windows[0].listSubtitle != windows[1].listSubtitle)
        for window in windows {
            #expect(window.listSubtitle.hasPrefix("ID \(window.id)"))
            #expect(window.listSubtitle.contains(window.subtitle))
        }
    }

    @Test func pendingMoveReleasesClosedImagesAndIgnoresHiddenLists() throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        weak var released: NSImage?
        let move = try autoreleasepool {
            let image = try DraggableImageViewImageReplacementTests.makeImage(width: 32, height: 32)
            released = image
            let first = session.makeImageWindow(image: image, displayName: "first.png", windowId: 1)
            let other = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
            let second = session.makeImageWindow(image: other, displayName: "second.png", windowId: 2)
            session.zOrderedWindows = [first, second]
            model.triggerRefresh()
            let move = model.moveHandler(for: model.windows)
            model.setPanelVisible(false)
            move(IndexSet(integer: 0), 2)
            #expect(session.zOrderedWindows.map(\.windowId) == [1, 2])
            model.deleteWindows(windowIds: [1])
            return move
        }
        #expect(released == nil)
        move(IndexSet(integer: 0), 2)
        #expect(session.zOrderedWindows.map(\.windowId) == [2])
    }

    @Test func detachedPanelCannotPrepareAnImageDeletion() throws {
        let name = try #require(images.registerPNGData(createTestPNGData(), name: "retained.png"))
        var owner: AppDelegate? = AppDelegate(presetManager: session.presetManager, imageManager: images)
        let model = try ManagementPanelViewModel(appDelegate: #require(owner))
        try #require(model.imageDeletion(named: name) != nil)
        owner = nil
        #expect(model.appDelegate == nil)
        #expect(model.imageDeletion(named: name) == nil)
        #expect(images.registeredImageNames() == [name])
    }

    @Test(arguments: [true, false])
    func emptyListAddsImageToTheRequestedDestination(createWindow: Bool) async throws {
        let source = directory.appendingPathComponent("new.png")
        try createTestPNGData().write(to: source)
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.selectedTab = createWindow ? .images : .registeredImages
        model.setPanelVisible(true)
        let host = createWindow
            ? ManagementPanelTestHost(WindowListView(viewModel: model))
            : ManagementPanelTestHost(RegisteredImagesView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        model.presentFileDialog = { _, _ in [source] }
        // 登録画像の一覧にはボタンの上にヒントがもう一行ある。
        let offset = CGSize(width: 0, height: createWindow ? 51 : 58)
        try host.send(.leftMouseDown, offset: offset)
        try host.send(.leftMouseUp, offset: offset)
        try await host.waitForLayout { model.registeredImageNames == ["new.png"] }
        #expect(session.zOrderedWindows.map(\.displayName) == (createWindow ? ["new.png"] : []))
    }

    @Test func defaultImageTabOnlyOpensThePickerFromItsChangeButton() async throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let source = directory.appendingPathComponent("chosen.png")
        try createTestPNGData().write(to: source)
        var requests = 0
        model.presentFileDialog = { [weak panel = host.panel] dialog, window in
            #expect(window === panel)
            #expect(dialog.message == L("dialog.select_default_image_message"))
            #expect((dialog as? NSOpenPanel)?.allowsMultipleSelection == false)
            requests += 1
            return [source]
        }
        let tabs = ManagementPanelViewModel.ManagementTab.allCases
        let row = try #require(tabs.firstIndex(of: .defaultImage))
        var sidebar: NSTableView?
        try await host.waitForLayout {
            sidebar = host.view.descendants(of: NSTableView.self).first {
                $0.numberOfRows == tabs.count + 1
            }
            return sidebar != nil
        }
        let list = try #require(sidebar)
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try await host.waitForLayout { host.panel.title == L("image.default") }
        #expect(model.activeTab == .defaultImage)
        #expect(requests == 0)
        #expect(!images.hasCustomDefault)

        let split = try #require(host.view.descendants(of: NSSplitView.self).first)
        let detail = try #require(split.arrangedSubviews.last)
        // SwiftUI のボタンが NSButton を持たない場合も、右パネルで唯一のフォーカス枠から押せる。
        let button = try #require(detail.descendants(of: NSView.self).first {
            !$0.bounds.isEmpty && $0.bounds.width < detail.bounds.width / 2
        })
        try host.click(button)
        try await host.waitForLayout { self.images.hasCustomDefault }
        #expect(requests == 1)
        #expect(model.selectedTab == .defaultImage)
        #expect(session.zOrderedWindows.isEmpty)
        #expect(model.registeredImageNames.isEmpty)
    }

    @Test func changingDefaultImageFromPanelPreservesItOnCancelOrFailure() async throws {
        session.restoreWindowSession(images: images)
        let window = try #require(session.zOrderedWindows.first)
        let source = directory.appendingPathComponent("chosen.png")
        try createTestPNGData().write(to: source)
        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedTab = .defaultImage
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        var alerts: [String] = []
        session.presentAlert = { alert in
            alerts.append(alert.messageText)
            return .alertFirstButtonReturn
        }
        model.presentFileDialog = { _, _ in [source] }
        await model.changeDefaultImage()
        #expect(images.hasCustomDefault)
        let updated = try #require(images.defaultImage())
        #expect(window.imageView.sourceImage === updated)
        #expect(model.registeredImageNames.isEmpty)
        #expect(session.zOrderedWindows.count == 1)

        model.presentFileDialog = { _, _ in [] }
        await model.changeDefaultImage()
        #expect(alerts.isEmpty)
        #expect(images.defaultImage() === updated)

        let missing = directory.appendingPathComponent("missing.png")
        model.presentFileDialog = { _, _ in [missing] }
        await model.changeDefaultImage()
        #expect(alerts == [L("image.error.load_failed")])
        #expect(images.defaultImage() === updated)
        #expect(window.imageView.sourceImage === updated)
    }

    @Test func acceptedSheetsReturnAllSelectedFilesOrOneDestination() async throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        model.setPanelVisible(true)
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let open = AcceptedOpenPanel()
        open.selected = ["first.png", "second.png"].map { directory.appendingPathComponent($0) }
        let selected = await model.runDialog(open)
        #expect(selected == open.selected)
        let save = AcceptedSavePanel()
        let destination = directory.appendingPathComponent("export.json")
        save.destination = destination
        let saved = await model.runDialog(save)
        #expect(saved == [destination])
        save.destination = nil
        let missing = await model.runDialog(save)
        #expect(missing.isEmpty)
    }

    @Test func closingPanelCancelsAttachedSaveDialog() async throws {
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        model.presentingWindow = host.panel
        let save = NSSavePanel()
        let request = Task { await model.runDialog(save) }
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { host.panel.attachedSheet != nil }
        host.panel.orderOut(nil)
        model.setPanelVisible(false)
        try await host.waitForLayout { host.panel.attachedSheet == nil }
        let urls = await request.value
        #expect(urls.isEmpty)
    }

    @Test func fileSelectionRequiresAVisiblePanelAndRejectsDuplicateSheets() async throws {
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let destination = directory.appendingPathComponent("export.json")
        var requests = 0
        model.presentFileDialog = { [weak model] _, window in
            requests += 1
            #expect(window === model?.presentingWindow)
            if requests == 1 {
                let nested = await model?.runDialog(NSOpenPanel())
                #expect(nested?.isEmpty == true)
                return []
            }
            return [destination]
        }
        let save = NSSavePanel()
        let hidden = await model.runDialog(save)
        #expect(hidden.isEmpty)
        #expect(requests == 0)
        model.setPanelVisible(true)
        let cancelled = await model.runDialog(save)
        #expect(cancelled.isEmpty)
        #expect(requests == 1)
        let selected = await model.runDialog(save)
        #expect(selected == [destination])
        #expect(requests == 2)
        model.presentFileDialog = { [weak model] _, _ in
            model?.setPanelVisible(false)
            model?.setPanelVisible(true)
            return [destination]
        }
        let stale = await model.runDialog(NSOpenPanel())
        #expect(stale.isEmpty)
    }

    @Test(arguments: [true, false])
    func addingMultipleFilesReportsOnlyFailedNames(createWindow: Bool) async throws {
        let first = directory.appendingPathComponent("first.png")
        let second = directory.appendingPathComponent("second.png")
        let missing = directory.appendingPathComponent("missing.png")
        let data = try createTestPNGData()
        try data.write(to: first)
        try data.write(to: second)
        _ = try #require(images.registerPNGData(data, name: "exists.png"))
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.selectedTab = .registeredImages
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(RegisteredImagesView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        var failures: [String] = []
        session.presentAlert = { alert in
            failures.append(alert.informativeText)
            return .alertFirstButtonReturn
        }
        model.presentFileDialog = { dialog, _ in
            #expect((dialog as? NSOpenPanel)?.allowsMultipleSelection == true)
            return [first, missing, second]
        }
        if createWindow {
            model.addImageFromFile()
        } else {
            let table = try #require(host.view.descendants(of: NSTableView.self).first)
            let list = try #require(table.enclosingScrollView)
            let frame = list.convert(list.bounds, to: host.view)
            let add = try #require(host.view.descendants(of: NSView.self).first {
                let button = $0.convert($0.bounds, to: host.view)
                return !button.isEmpty && button.minX > frame.midX && button.maxX <= frame.maxX && button.maxY <= frame.minY
            })
            try host.click(add)
        }
        try await host.waitForLayout { !failures.isEmpty }
        #expect(model.registeredImageNames == ["exists.png", "first.png", "second.png"])
        #expect(session.zOrderedWindows.count == (createWindow ? 2 : 0))
        #expect(failures.count == 1)
        #expect(failures.first?.contains("missing.png") == true)
        #expect(failures.first?.contains("first.png") == false)
        #expect(failures.first?.contains("second.png") == false)
    }

    @Test func cancellingImageSelectionDoesNotOpenWindowsOrReportAnError() async throws {
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        var requested = false
        model.presentFileDialog = { _, _ in
            requested = true
            return []
        }
        session.presentAlert = { _ in
            Issue.record("キャンセル時にエラーが表示された")
            return .alertFirstButtonReturn
        }
        model.addImageFromFile()
        try await host.waitForLayout { requested }
        #expect(session.zOrderedWindows.isEmpty)
        #expect(model.registeredImageNames.isEmpty)
    }

    enum PendingCloseAction: CaseIterable {
        case confirm
        case changeLayout
        case hidePanel
    }

    @Test(arguments: PendingCloseAction.allCases)
    func deleteKeyConfirmsClosingTheLastWindows(_ action: PendingCloseAction) async throws {
        try #require(session.stateManager.saveStates([state(id: 1), state(id: 2)]))
        session.restoreWindowSession(images: images)
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        model.selectedWindowIds = [1, 2]
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let table = try #require(host.view.descendants(of: NSTableView.self).first)
        try await host.waitForLayout { table.selectedRowIndexes.count == 2 }
        func pressDelete() async throws {
            try #require(host.panel.makeFirstResponder(table))
            try await host.waitForLayout { host.panel.firstResponder === table }
            await Task.yield()
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.panel.windowNumber,
                context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51
            ))
            if !host.panel.performKeyEquivalent(with: event) { host.panel.sendEvent(event) }
        }
        try await pressDelete()
        try await host.pressConfirmationButton(L("management.cancel"))
        #expect(model.selectedWindowIds == [1, 2])
        #expect(session.zOrderedWindows.count == 2)
        try await pressDelete()
        try await host.waitForLayout { host.panel.attachedSheet != nil }
        if action == .hidePanel {
            model.setPanelVisible(false)
            try await host.waitForLayout { host.panel.attachedSheet == nil }
            #expect(session.zOrderedWindows.count == 2)
            return
        }
        if action == .changeLayout {
            let layout = LayoutPreset(name: "Home", createdAt: Date(), states: [state(id: 1)])
            session.applyLayout(layout, images: images)
        }
        try await host.pressConfirmationButton(L("management.context.close"))
        #expect(session.zOrderedWindows.count == (action == .changeLayout ? 1 : 0))
        #expect(model.selectedWindowIds.isEmpty)
    }

    @Test(arguments: [true, false])
    func hidingWindowListDismissesTheImagePicker(glass: Bool) async throws {
        let name = try #require(images.registerPNGData(createTestPNGData(), name: "photo.png"))
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(
            WindowListView(viewModel: model)
                .environment(\.panelGlass, PanelGlass(enabled: glass, reduceTransparency: false))
        )
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        // ツールバー右端にある画像追加ボタンのフォーカス枠。
        let add = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minX > host.view.bounds.midX && frame.maxY < host.view.bounds.midY
        })
        try host.click(add)
        try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) == true }
        model.setPanelVisible(false)
        try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) != true }
        try #require(images.removeRegisteredImage(named: name))
        model.setPanelVisible(true)
        try await host.waitForLayout { model.registeredImageNames.isEmpty }
        #expect(host.panel.childWindows?.contains(where: { $0.isVisible }) != true)
        #expect(session.zOrderedWindows.isEmpty)
    }

    @Test func pickerClosesAndOpensOnlyTheChosenImage() async throws {
        let name = try #require(images.registerPNGData(createTestPNGData(), name: "photo.png"))
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        var presented = true
        let picker = RegisteredImagePicker(viewModel: model, isPresented: Binding(get: { presented }, set: { presented = $0 }))
        let host = ManagementPanelTestHost(picker)
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let scroll = try #require(host.view.descendants(of: NSScrollView.self).first)
        let document = try #require(scroll.documentView)
        try host.click(document)
        try await host.waitForLayout { !presented }
        #expect(session.zOrderedWindows.map(\.displayName) == [name])
    }

    @Test func newImageButtonClosesThePickerBeforeOpeningFileSelection() async throws {
        let name = try #require(images.registerPNGData(createTestPNGData(), name: "registered.png"))
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        var presented = true
        let picker = RegisteredImagePicker(viewModel: model, isPresented: Binding(get: { presented }, set: { presented = $0 }))
        let host = ManagementPanelTestHost(picker, size: CGSize(
            width: AppConstants.managementImagePickerPopoverWidth,
            height: AppConstants.managementImagePickerPopoverHeight
        ))
        model.presentingWindow = host.panel
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        var requested = false
        model.presentFileDialog = { _, _ in
            #expect(!presented)
            requested = true
            return []
        }
        let scroll = try #require(host.view.descendants(of: NSScrollView.self).first)
        let frame = scroll.convert(scroll.bounds, to: host.view)
        // 登録画像一覧の上にある新規画像ボタンのテキストを押す。
        let point = CGPoint(x: frame.minX + 64, y: host.view.isFlipped ? frame.minY - 42 : frame.maxY + 42)
        try host.click(at: point)
        try await host.waitForLayout { requested }
        #expect(session.zOrderedWindows.isEmpty)
        #expect(model.registeredImageNames == [name])
    }

    @Test func windowRowMenuCentersAndDuplicatesTheChosenWindow() async throws {
        try #require(session.stateManager.saveStates([state(id: 1)]))
        session.restoreWindowSession(images: images)
        let window = try #require(session.zOrderedWindows.first)
        let screen = try #require(window.window.screen ?? NSScreen.main)
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let table = try #require(host.view.descendants(of: NSTableView.self).first)
        let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
        host.view.layoutSubtreeIfNeeded()
        let location = row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        ))
        var targets = row.descendants(of: NSView.self)
        var ancestor: NSView? = row
        while let view = ancestor {
            targets.append(view)
            ancestor = view.superview
        }
        let centerTitle = L("management.context.center")
        let menu = try #require(targets.lazy.compactMap { $0.menu(for: event) }.first { $0.item(withTitle: centerTitle) != nil })
        menu.performActionForItem(at: menu.indexOfItem(withTitle: centerTitle))
        try await host.waitForLayout { abs(window.imageFrameInScreen.midX - screen.visibleFrame.midX) < 1 }
        #expect(abs(window.imageFrameInScreen.midY - screen.visibleFrame.midY) < 1)

        let duplicateIndex = menu.indexOfItem(withTitle: L("management.context.duplicate"))
        try #require(duplicateIndex >= 0)
        menu.performActionForItem(at: duplicateIndex)
        try await host.waitForLayout { session.zOrderedWindows.count == 2 }
        let duplicate = try #require(session.zOrderedWindows.first { $0 !== window })
        #expect(duplicate.imageView.sourceImage === window.imageView.sourceImage)
        let closeIndex = menu.indexOfItem(withTitle: L("management.context.close"))
        try #require(closeIndex >= 0)
        menu.performActionForItem(at: closeIndex)
        try await host.waitForLayout { session.zOrderedWindows.count == 1 }
        #expect(session.zOrderedWindows.first === duplicate)
        #expect(duplicate.imageFrameInScreen.origin == CGPoint(x: window.imageFrameInScreen.minX + 20, y: window.imageFrameInScreen.minY - 20))
    }
}
