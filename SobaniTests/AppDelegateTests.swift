import Cocoa
import Testing
@testable import Sobani

@Suite @MainActor struct AppLaunchTests {
    @Test("テストホストは起動時の優先言語の書き込みとアプリのサービス登録を行わない",
          arguments: ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"])
    func launchSeparatesHostFromUserSession(key: String) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("ja", forKey: AppConstants.appLanguageKey)
        defaults.set(["en"], forKey: AppConstants.appleLanguagesKey)

        let host = AppLaunch(environment: [key: "session"], defaults: defaults)
        #expect(host.application === NSApp)
        #expect(host.delegate == nil)
        #expect(defaults.stringArray(forKey: AppConstants.appleLanguagesKey) == ["en"])

        let normal = AppLaunch(environment: [:], defaults: defaults)
        #expect(normal.application === NSApp)
        #expect(normal.delegate != nil)
        #expect(defaults.stringArray(forKey: AppConstants.appleLanguagesKey) == ["ja"])
    }
}

@Suite("ウィンドウ ID の復元と発行")
struct WindowIDAllocatorTests {
    private static let last = Int(Int32.max)

    @Test(arguments: [
        ([], [], 1),
        ([1, 2, 3], [1, 2, 3], 4),
        ([0, 0, 0], [1, 2, 3], 4),
        ([1, 0, 3], [1, 4, 3], 5),
        ([5, 0, 10], [5, 11, 10], 12),
        ([7, 7, 0, -1, Int.max, 3], [7, 8, 9, 10, 11, 3], 12),
        ([last, 0, 1, 0, 3], [last, 2, 1, 4, 3], 5),
        ([last, 4, 3, 2, 1], [last, 4, 3, 2, 1], 5),
        ([last - 1, 0, 0, 1], [last - 1, last, 2, 1], 3)
    ])
    func restoredIDsPreserveFirstOccurrence(input: [Int], expected: [Int], next: Int) {
        var states = input.map { id in
            WindowState(
                imageName: "sample", originX: 0, originY: 0, width: 100, height: 100,
                isFlippedHorizontally: false, windowId: id
            )
        }
        var allocator = WindowIDAllocator()
        allocator.restore(&states)
        #expect(states.map(\.windowId) == expected)
        let issued = allocator.issue(reservingOnWrap: Set(states.map(\.windowId)))
        #expect(issued == next)
    }

    @Test func onlyCollectsLiveIDsWhenWrapping() {
        var states = [WindowState(
            imageName: "sample", originX: 0, originY: 0, width: 100, height: 100,
            isFlippedHorizontally: false, windowId: Self.last - 1
        )]
        var allocator = WindowIDAllocator()
        allocator.restore(&states)
        var scans = 0
        func currentIDs() -> Set<Int> {
            scans += 1
            return [2]
        }
        let issued = (0..<4).map { _ in allocator.issue(reservingOnWrap: currentIDs()) }
        #expect(issued == [Self.last, 1, 3, 4])
        #expect(scans == 1)
    }
}

@Suite("AppDelegate Image Resolution Tests")
@MainActor
final class AppDelegateImageResolutionTests {
    private let tempDirectory: URL
    let imageManager: ImageManager

    init() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        imageManager = ImageManager(baseDirectory: tempDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    @Test("読み込める登録画像はキャッシュ済みの画像と登録名で表示する")
    func resolvedImageUsesCachedRegisteredImage() throws {
        let source = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let name = try #require(imageManager.registerImage(source, name: "sample.png"))

        let resolved = AppDelegate.resolvedImage(named: name, in: imageManager)

        #expect(resolved.displayName == name)
        #expect(resolved.image === imageManager.image(named: name))
    }

    @Test(arguments: ["missing.png", "", AppConstants.defaultImageName])
    func resolvedImageFallsBackToDefault(name: String) {
        let resolved = AppDelegate.resolvedImage(named: name, in: imageManager)

        #expect(resolved.displayName == AppConstants.defaultImageName)
        #expect(resolved.image === imageManager.defaultImage())
    }

    @Test("復元・再編集・プレビュー後に全ウィンドウを解放する")
    func restoredWindowsAreReleased() async throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 1024, height: 1024)
        let name = try #require(imageManager.registerImage(image, name: "profile.png"))
        let logger = PositionLogger(baseDirectory: tempDirectory)
        let screens = ScreenInfo.current()
        try #require(!screens.isEmpty)
        let states = (1...8).map { index in
            let frame = screens[(index - 1) % screens.count].frame
            return WindowState(
                imageName: name, originX: frame.midX - 150, originY: frame.midY - 150, width: 300, height: 300,
                isFlippedHorizontally: index.isMultiple(of: 2), windowId: index,
                cropRect: CropRect.full.with(shape: .circle), isHidden: true
            )
        }
        let process = ProcessInfo.processInfo
        let seconds = try #require(Int(process.environment["SOBANI_SOAK_SECONDS"] ?? "0"))
        try #require(seconds >= 0)
        let end = ContinuousClock.now + .seconds(seconds)
        var cycles = 0
        if seconds > 0 { print("profile pid", process.processIdentifier, "screens", screens.count) }
        repeat {
            let windows = NSHashTable<ImageWindow>.weakObjects()
            try autoreleasepool {
                let delegate = AppDelegate(positionLogger: logger)
                defer { delegate.teardownStatePersistenceObservers() }
                delegate.restoreWindows(states, images: imageManager)
                try #require(delegate.zOrderedWindows.count == states.count)
                for window in delegate.zOrderedWindows {
                    windows.add(window)
                    window.applyRotation(45)
                    window.toggleFlip()
                    window.dismiss()
                }
                _ = CroppedImageHelper.previews(for: states, maxPixelSize: 96, in: imageManager)
            }
            // AppKit が次のイベントループで手放す参照を待つ。
            try await Task.sleep(for: .milliseconds(500))
            try #require(windows.allObjects.isEmpty)
            cycles += 1
            if seconds > 0, cycles.isMultiple(of: 100) {
                print("profile cycles", cycles, "screens", NSScreen.screens.count)
            }
        } while ContinuousClock.now < end
        if seconds > 0 { print("profile cycles", cycles) }
    }

    @Test func restoredWindowsShareMatchingCrops() throws {
        let delegate = AppDelegate()
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100)
        let name = try #require(imageManager.registerImage(image, name: "source.png"))
        let other = try #require(imageManager.registerImage(image, name: "other.png"))
        let crop = CropRect.full.with(shape: .circle)
        let states = (1...4).map { index in
            WindowState(
                imageName: index == 3 ? other : name, originX: 100, originY: 100, width: 200, height: 200,
                isFlippedHorizontally: index.isMultiple(of: 2), windowId: index,
                cropRect: index == 2 ? crop.with(width: 0.5) : crop, isHidden: true
            )
        }
        delegate.restoreWindows(states, images: imageManager)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let windows = delegate.zOrderedWindows
        try #require(windows.map(\.windowId) == [4, 3, 2, 1])
        let rendered = try #require(windows[0].imageView.image)
        #expect(windows[3].imageView.image === rendered)
        #expect(windows[1].imageView.image !== rendered)
        #expect(windows[2].imageView.image?.size.width == 50)
        #expect(windows[0].imageView.isFlippedHorizontally)
        #expect(!windows[3].imageView.isFlippedHorizontally)
        windows[0].imageView.resetCrop()
        #expect(windows[0].imageView.image !== rendered)
        #expect(windows[3].imageView.image === rendered)
        #expect(windows[3].imageView.savedCrop == crop)
    }

    @Test func missingRotatedImageUsesVisibleDefaultInPreviewAndWindow() throws {
        let state = WindowState(
            imageName: UUID().uuidString, originX: -350, originY: 100, width: 100, height: 1000,
            isFlippedHorizontally: true, rotationAngle: 90, opacityLevel: 0.5,
            cropRect: CropRect(x: 0, y: 0, width: 0.5, height: 1)
        )
        let screens = [ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1600, height: 1200), displayID: 1, isMain: true)]
        #expect(state.isPositionVisible(on: screens))
        let delegate = AppDelegate()
        let thumbnails = CroppedImageHelper.previews(for: [state, state], maxPixelSize: 96)
        #expect(thumbnails[0].displayName == AppConstants.defaultImageName)
        #expect(thumbnails[0].image === thumbnails[1].image)
        let thumbnail = try #require(thumbnails[0].image)
        #expect(max(thumbnail.size.width, thumbnail.size.height) <= 96)
        let window = try #require(delegate.createImageWindows(from: [state]).first)
        defer { window.dismiss() }
        let result = try #require(window.restore(from: state, screens: screens))
        let preview = state.forDisplayedImage(named: AppConstants.defaultImageName).resolvedForRestore(on: screens)
        #expect(result == preview)
        #expect(result.wasAdjusted)
        #expect(window.imageFrameInScreen == preview.state.frame)
        #expect(window.imageView.rotationAngle == 0)
        #expect(!window.imageView.isFlippedHorizontally)
        #expect(window.imageView.savedCrop == nil)
        #expect(window.imageView.opacityLevel == 0.5)
    }
}

@Suite("ウィンドウの起動と終了")
@MainActor
final class WindowSessionTests {
    let directory: URL
    let images: ImageManager
    let session: AppDelegate
    private var terminationCount = 0
    private var quitResponse: NSApplication.ModalResponse = .alertFirstButtonReturn
    private var quitButtons: [String] = []
    private let suite = "SobaniTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let logger = PositionLogger(baseDirectory: directory, defaults: defaults)
        logger.isEnabled = true
        images = ImageManager(baseDirectory: directory)
        session = AppDelegate(
            stateManager: WindowStateManager(baseDirectory: directory),
            screenRestorationManager: ScreenRestorationManager(baseDirectory: directory),
            positionLogger: logger,
            presetManager: LayoutPresetManager(baseDirectory: directory),
            imageManager: images
        )
        session.terminateApplication = { [weak self] in self?.terminationCount += 1 }
        session.presentAlert = { [weak self] alert in
            self?.quitButtons = alert.buttons.map(\.title)
            return self?.quitResponse ?? .alertSecondButtonReturn
        }
    }

    isolated deinit {
        session.onboardingController?.contentContainer?.window?.close()
        session.teardownStatePersistenceObservers()
        session.teardownScreenRestorationObservers()
        session.zOrderedWindows.forEach { $0.dismiss() }
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    func state(id: Int = 1, x: CGFloat = 100) -> WindowState {
        WindowState(
            imageName: AppConstants.defaultImageName, originX: x, originY: 100, width: 120, height: 120,
            isFlippedHorizontally: false, windowId: id, isHidden: true
        )
    }

    @Test func launchGuideIsReusedAndCanBeOpenedAgainFromMenu() throws {
        let manager = OnboardingManager(defaults: try #require(UserDefaults(suiteName: suite)))
        session.presentOnboarding(atLaunch: true, manager: manager)
        let guide = try #require(session.onboardingController)
        #expect(guide.isVisible)
        #expect(guide.onFinish != nil)
        session.showOnboarding()
        #expect(session.onboardingController === guide)
        guide.contentContainer?.window?.close()
        #expect(session.onboardingController == nil)
        #expect(!manager.shouldShowOnboarding)
        session.presentOnboarding(atLaunch: true, manager: manager)
        #expect(session.onboardingController == nil)
        session.presentOnboarding(atLaunch: false, manager: manager)
        let reopened = try #require(session.onboardingController)
        #expect(reopened.isVisible)
        #expect(reopened.onFinish == nil)
    }

    @Test(arguments: [true, false])
    func restoredOrUnreadableSessionDoesNotCountAsFirstLaunch(unreadable: Bool) throws {
        let manager = OnboardingManager(defaults: try #require(UserDefaults(suiteName: suite)))
        if unreadable {
            let url = try #require(session.stateManager.statesFileURL)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            try #require(session.stateManager.saveStates([state()]))
        }
        session.restoreWindowSession(images: images)
        session.presentOnboarding(atLaunch: true, manager: manager)
        #expect(session.onboardingController == nil)
        #expect(manager.shouldShowOnboarding == unreadable)
    }

    @Test func firstLaunchOpensDefaultAndDiscardLeavesNoSavedWindows() throws {
        session.restoreWindowSession(images: images)
        let window = try #require(session.zOrderedWindows.first)
        #expect(window.displayName == AppConstants.defaultImageName)
        #expect(window.windowId == 1)
        #expect(window.window.isVisible)
        session.startWindowMonitoring()
        window.toggleFlip()
        session.persistDebouncer.flush()
        #expect(session.stateManager.loadStates().first?.isFlippedHorizontally == true)
        window.quitAppWithoutSaving()
        session.finishWindowSession()
        #expect(session.stateManager.loadStates().isEmpty)
        #expect(!session.applicationShouldTerminateAfterLastWindowClosed(NSApp))
    }

    @Test(arguments: [true, false])
    func terminationCommitsOrDiscardsAutosaves(discard: Bool) throws {
        let initial = [state(id: 7), state(id: 7, x: 300), state(id: 0, x: 500)]
        try #require(session.stateManager.saveStates(initial))
        session.restoreWindowSession(images: images)
        #expect(session.zOrderedWindows.map(\.windowId) == [9, 8, 7])
        #expect(session.issueWindowId() == 10)
        session.startWindowMonitoring()
        let window = try #require(session.imageWindow(forWindowId: 8))
        window.toggleFlip()
        session.persistDebouncer.flush()
        let saved = session.stateManager.loadStates()
        #expect(saved.map(\.windowId) == [7, 8, 9])
        #expect(saved.map(\.isFlippedHorizontally) == [false, true, false])
        window.applyOpacity(0.5)
        #expect(session.persistDebouncer.isPending)
        let menu = NSMenu()
        session.updateStatusMenu(menu)
        let layouts = try #require(menu.item(withMenuTag: .layoutSubmenu)?.submenu)
        layouts.delegate?.menuNeedsUpdate?(layouts)
        #expect(layouts.item(withMenuTag: .saveLayout) != nil)
        let tag: MenuItemTag = discard ? .quitWithoutSaving : .quit
        let item = try #require(menu.item(withTag: tag.rawValue))
        let action = try #require(item.action)
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        #expect(quitButtons == (discard ? [] : [L("quit.button"), L("quit.cancel")]))
        #expect(terminationCount == 1)
        #expect(session.applicationShouldTerminate(NSApp) == .terminateNow)
        session.finishWindowSession()
        let result = session.stateManager.loadStates()
        if discard {
            #expect(result == initial)
        } else {
            #expect(result.map(\.opacityLevel) == [1, 0.5, 1])
            #expect(result.map(\.isFlippedHorizontally) == [false, true, false])
        }
        window.toggleFlip()
        #expect(!session.persistDebouncer.isPending)
        #expect(!session.snapshotDebouncer.isPending)
    }

    @Test(arguments: [true, false])
    func discardRestoresInitialPendingPositionsAfterManualMove(writeBlocked: Bool) throws {
        let queue = session.screenRestorationManager
        var original = state(x: -900)
        original.displayAnchor = DisplayAnchor(
            displayUUID: "missing", screenFrame: NSRect(x: -1200, y: 0, width: 1200, height: 900)
        )
        try #require(session.stateManager.saveStates([original]))
        queue.addPending(windowId: 1, originalState: original, displayID: 42)
        queue.recordFallbackOrigins([state(x: 350)])
        try #require(queue.savePending())
        session.restoreWindowSession(images: images)
        session.startWindowMonitoring()
        let window = try #require(session.imageWindow(forWindowId: 1))
        window.setPositionAndSize(origin: CGPoint(x: 250, y: 200), size: original.frame.size)
        #expect(!queue.hasPending)
        #expect(session.persistNow() == 1)
        let reader = ScreenRestorationManager(baseDirectory: directory)
        reader.loadPending()
        #expect(!reader.hasPending)
        let url = try #require(queue.pendingFileURL)
        if writeBlocked {
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        }
        session.requestQuitWithoutSaving()
        session.finishWindowSession()
        if writeBlocked {
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
            reader.loadPending()
            #expect(!reader.hasPending)
            #expect(queue.savePending(restoringInitial: true))
        }
        #expect(session.stateManager.loadStates() == [original])
        reader.loadPending()
        #expect(reader.pendingRestorations.first?.originalState == original)
        #expect(reader.pendingRestorations.first?.fallbackOrigin == CGPoint(x: 350, y: 100))
    }
}

extension WindowSessionTests {
    @Test("起動時の登録とメニューの表示が一致し、終了時に設定を保護して監視を解除する", arguments: [true, false])
    func launchAndTerminate(blocked: Bool) throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        let language = LanguageManager(defaults: defaults, updatesSharedBundle: false)
        defaults.set(AppTheme.dark.rawValue, forKey: AppConstants.appThemeKey)
        var appearances: [NSAppearance.Name?] = []
        session.preferences = AppPreferences(languageManager: language) { appearances.append($0?.name) }
        let updater = RecordingUpdater.make()
        var starts = 0
        updater.onStart = { starts += 1 }
        session.updater = SparkleManager(updater: updater, defaults: defaults)
        let recorder = CarbonHotkeyManagerTests.Recorder()
        session.hotkeyManager = CarbonHotkeyManager(backend: recorder.backend)
        let settings = HotkeySettings(defaults: defaults)
        settings.isEnabled = !blocked
        let url = try #require(session.stateManager.statesFileURL)
        if blocked {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            try #require(session.stateManager.saveStates([state(id: 1), state(id: Int(Int32.max) - 1)]))
        }
        var warnings: [String] = []
        session.presentAlert = { alert in
            warnings.append(alert.messageText)
            return .alertFirstButtonReturn
        }
        let previous = NSApp.servicesProvider
        defer { NSApp.servicesProvider = previous }
        session.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: NSApp))
        #expect(NSApp.servicesProvider as? AppDelegate === session)
        session.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
        defer { if let item = session.statusItem { NSStatusBar.system.removeStatusItem(item) } }
        #expect(appearances == [.darkAqua])
        #expect(starts == 1)
        #expect(session.buildUpdateMenuItem().target === session.updater)
        #expect(session.onboardingController == nil)
        #expect(warnings == (blocked ? [L("state.save_blocked")] : []))
        let menu = try #require(session.statusItem?.menu)
        session.menuNeedsUpdate(menu)
        let shortcut = try #require(menu.item(withMenuTag: .managementPanel))
        let binding = settings.binding(for: .toggleManagement)
        let key = try #require(KeyCodeMapper.label(for: binding.keyCode).menuKeyEquivalent)
        #expect(shortcut.keyEquivalent == (blocked ? "" : key))
        if !blocked { #expect(shortcut.keyEquivalentModifierMask == binding.modifiers) }
        #expect(recorder.ids.count == (blocked ? 0 : settings.buildConfig().bindings.count))
        let window = try #require(session.imageWindow(forWindowId: 1))
        if !blocked {
            #expect(session.issueWindowId() == Int(Int32.max))
            #expect(session.issueWindowId() == 2)
        }
        window.toggleFlip()
        session.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApp))
        #expect(session.statusItem == nil)
        #expect(recorder.unregistered.count == recorder.ids.count)
        #expect(recorder.removals == (blocked ? 0 : 1))
        #expect(!session.persistDebouncer.isPending)
        if blocked {
            #expect(try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        } else {
            #expect(session.stateManager.loadStates().first { $0.windowId == 1 }?.isFlippedHorizontally == true)
        }
    }

    @Test func imagePickersRespectCancellationAndOpenOnlyTheSelectedFile() throws {
        session.restoreWindowSession(images: images)
        let window = try #require(session.zOrderedWindows.first)
        let original = try #require(window.imageView.sourceImage)
        var prompts: [String] = []
        session.selectImageFile = { panel in
            prompts.append(panel.message)
            #expect(!panel.allowsMultipleSelection && !panel.canChooseDirectories)
            #expect(panel.level == SobaniWindowLevel.dialog)
            #expect(panel.prompt == L("dialog.select"))
            #expect(panel.allowedContentTypes.contains(.png))
            return nil
        }
        session.addNewWindowWithNewImageFromMenu()
        session.changeDefaultImageFromMenu()
        let item = NSMenuItem()
        item.tag = window.windowId
        session.changeImageByWindowId(item)
        window.addNewWindowWithNewImage(item)
        #expect(prompts == [
            L("file.select_new_image_message"), L("dialog.select_default_image_message"),
            L("dialog.select_image_message"), L("dialog.select_add_image_message")
        ])
        #expect(session.zOrderedWindows.count == 1)
        #expect(window.imageView.sourceImage === original)
        #expect(images.registeredImageNames().isEmpty)
        let url = directory.appendingPathComponent("new.png")
        try createTestPNGData().write(to: url)
        session.selectImageFile = { _ in url }
        window.addNewWindowWithNewImage(item)
        #expect(session.zOrderedWindows.count == 2)
        #expect(window.imageView.sourceImage === original)
        item.representedObject = "new.png"
        session.selectRegisteredImageByWindowId(item)
        #expect(window.displayName == "new.png")
        session.resetToDefaultByWindowId(item)
        #expect(window.imageView.sourceImage === original)
    }

    @Test func cancelledQuitKeepsMonitoringUntilLastWindowCloses() throws {
        try #require(session.stateManager.saveStates([state(), state(id: 2)]))
        session.restoreWindowSession(images: images)
        session.startWindowMonitoring()
        quitResponse = .alertSecondButtonReturn
        let first = try #require(session.zOrderedWindows.first)
        first.quitApp()
        #expect(quitButtons == [L("quit.button"), L("quit.cancel")])
        #expect(terminationCount == 0)
        #expect(session.applicationShouldTerminate(NSApp) == .terminateCancel)
        first.closeThisWindow()
        #expect(terminationCount == 0)
        #expect(session.persistDebouncer.isPending)
        session.closeAllWindows()
        #expect(session.zOrderedWindows.isEmpty)
        #expect(terminationCount == 1)
        session.requestQuitWithoutSaving()
        #expect(terminationCount == 1)
        session.finishWindowSession()
        #expect(session.stateManager.loadStates().isEmpty)
    }

    @Test(arguments: [true, false])
    func autosaveRetriesOnlyFailedWrite(pending: Bool) throws {
        let queue = session.screenRestorationManager
        session.restoreWindows([state()], images: images)
        if pending { queue.addPending(windowId: 1, originalState: state(), displayID: 42) }
        let url = try #require(pending ? queue.pendingFileURL : session.stateManager.statesFileURL)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        session.schedulePersist()
        session.persistDebouncer.flush()
        #expect(session.persistDebouncer.isPending)
        try FileManager.default.removeItem(at: url)
        session.persistDebouncer.flush()
        #expect(!session.persistDebouncer.isPending)
        #expect(session.stateManager.loadStates().map(\.windowId) == [1])
        let reader = ScreenRestorationManager(baseDirectory: directory)
        reader.loadPending()
        #expect(reader.hasPending == pending)
        #expect(session.positionLogger.loadEntries().filter { $0.event == "states.save" }.count == 1)
    }

    @Test func autosaveStopsAfterSecondFailureAndProtectsUnreadableData() throws {
        let url = try #require(session.stateManager.statesFileURL)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        session.restoreWindows([state()], images: images)
        session.schedulePersist()
        session.persistDebouncer.flush()
        session.lastScreenChangeAt = Date()
        session.persistDebouncer.flush()
        #expect(session.persistDebouncer.isPending)
        session.lastScreenChangeAt = nil
        session.persistDebouncer.flush()
        #expect(!session.persistDebouncer.isPending)
        #expect(session.stateManager.loadStates().isEmpty)
        #expect(session.stateManager.isSaveBlocked)
        try FileManager.default.removeItem(at: url)
        session.schedulePersist()
        session.persistDebouncer.flush()
        #expect(!session.persistDebouncer.isPending)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func powerOffSavesDuringScreenChanges() throws {
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        session.startWindowMonitoring()
        window.notifyStateDidChange(.editing)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: NSWindow())
        #expect(!session.persistDebouncer.isPending)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window.window)
        #expect(session.persistDebouncer.isPending)
        session.lastScreenChangeAt = Date()
        session.persistDebouncer.flush()
        #expect(session.persistDebouncer.isPending)
        #expect(session.stateManager.loadStates().isEmpty)
        session.handleWillPowerOff()
        #expect(!session.persistDebouncer.isPending)
        #expect(session.stateManager.loadStates().map(\.windowId) == [1])
        #expect(session.applicationShouldTerminate(NSApp) == .terminateNow)
    }
}

extension WindowSessionTests {
    @Test func globalGhostAlphaOnlyChangesWindowsUsingTheDefaultWithoutSavingPositions() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        let language = LanguageManager(defaults: defaults, updatesSharedBundle: false)
        session.preferences = AppPreferences(languageManager: language) { _ in Issue.record("外観が変更された") }
        var ghost = state()
        ghost.isGhostMode = true
        ghost.opacityLevel = 0.5
        var custom = ghost
        custom.windowId = 2
        custom.customGhostAlpha = 0.4
        session.restoreWindows([ghost, custom, state(id: 3)], images: images)
        session.startWindowMonitoring()
        let inherited = try #require(session.imageWindow(forWindowId: 1))
        let overridden = try #require(session.imageWindow(forWindowId: 2))
        let ordinary = try #require(session.imageWindow(forWindowId: 3))
        session.applyGlobalGhostAlpha(0.8)
        #expect(inherited.effectiveGhostAlpha == 0.8)
        #expect(GeometryUtils.isApproximatelyEqual(inherited.imageView.alphaValue, 0.4))
        inherited.refreshImageAlpha()
        #expect(GeometryUtils.isApproximatelyEqual(inherited.imageView.alphaValue, 0.4))
        #expect(GeometryUtils.isApproximatelyEqual(overridden.imageView.alphaValue, 0.2))
        #expect(ordinary.imageView.alphaValue == 1)
        #expect(GhostModeSettings.saveAlpha(0.8, to: defaults) == nil)
        session.applyGlobalGhostAlpha(.nan)
        #expect(!session.persistDebouncer.isPending)
        #expect(!session.snapshotDebouncer.isPending)
        overridden.setCustomGhostAlpha(0.6)
        #expect(session.persistDebouncer.isPending)
        session.persistDebouncer.flush()
        #expect(session.stateManager.loadStates().first { $0.windowId == 2 }?.customGhostAlpha == 0.6)
    }

    @Test(arguments: [true, false])
    func resetItemsApplyToTheSelectedWindowFromEitherMenu(statusBar: Bool) throws {
        let id = MenuItemTag.cropImage.rawValue
        session.restoreWindows([state(id: id), state(id: id + 1)], images: images)
        let window = try #require(session.imageWindow(forWindowId: id))
        let other = try #require(session.imageWindow(forWindowId: id + 1))
        other.applyRotation(45)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func refresh() {
            if statusBar {
                session.updateWindowActions(menu, windowID: id)
            } else {
                window.populateOtherSubmenu(menu, names: [])
            }
        }
        func perform(_ key: String) throws {
            let item = try #require(menu.item(withTitle: L(key)))
            try #require(item.isEnabled)
            menu.performActionForItem(at: menu.index(of: item))
        }
        window.applyRotation(30)
        window.applyOpacity(0.5)
        refresh()
        try perform("adjust.reset_rotation")
        #expect(window.imageView.rotationAngle == 0)
        #expect(window.imageView.opacityLevel == 0.5)
        try perform("adjust.reset_opacity")
        #expect(window.imageView.opacityLevel == 1)
        refresh()
        #expect(menu.item(withTitle: L("adjust.reset_rotation"))?.isEnabled == false)
        #expect(menu.item(withTitle: L("adjust.reset_opacity"))?.isEnabled == false)
        window.toggleFlip()
        try perform("adjust.reset_display")
        #expect(!window.imageView.isFlippedHorizontally)
        #expect(other.imageView.rotationAngle == 45)
    }

    @Test func menuCommandsKeepDisplayedIntentAfterShortcutChanges() throws {
        session.restoreWindows([state()], images: images)
        let window = try #require(session.imageWindow(forWindowId: 1))
        let root = NSMenu()
        session.updateStatusMenu(root)
        let show = try #require(root.item(withTitle: L("window.show_all")))
        session.performKeyboardAction(.toggleVisibility)
        root.performActionForItem(at: root.index(of: show))
        #expect(!window.isHidden)

        let menu = NSMenu()
        session.updateWindowActions(menu, windowID: window.windowId)
        let ghost = try #require(menu.item(withTitle: L("ghost.toggle")))
        let flip = try #require(menu.item(withTitle: L("adjust.flip")))
        session.performKeyboardAction(.toggleGhostMode)
        window.toggleFlip()
        menu.performActionForItem(at: menu.index(of: ghost))
        menu.performActionForItem(at: menu.index(of: flip))
        #expect(window.isGhostMode)
        #expect(window.imageView.isFlippedHorizontally)

        session.updateStatusMenu(root)
        let hide = try #require(root.item(withTitle: L("window.hide_all")))
        session.performKeyboardAction(.toggleVisibility)
        root.performActionForItem(at: root.index(of: hide))
        #expect(window.isHidden)
    }

    @Test func visibilityAndOrderingSurviveMenuAndKeyboardActions() throws {
        session.restoreWindows([state(), state(id: 2), state(id: 3)], images: images)
        let back = try #require(session.imageWindow(forWindowId: 1))
        let middle = try #require(session.imageWindow(forWindowId: 2))
        let menu = NSMenu()
        #expect(session.areWindowsHidden)
        session.performKeyboardAction(.toggleVisibility)
        #expect(session.allImageWindows.allSatisfy { $0.window.isVisible })
        session.updateWindowActions(menu, windowID: middle.windowId)
        let hide = try #require(menu.item(withTitle: L("window.hide")))
        menu.performActionForItem(at: menu.index(of: hide))
        menu.performActionForItem(at: menu.index(of: hide))
        #expect(!middle.window.isVisible)
        session.moveWindowForward(back)
        #expect(session.allImageWindows.map(\.windowId) == [1, 2, 3])
        session.updateWindowActions(menu, windowID: middle.windowId)
        let show = try #require(menu.item(withTitle: L("window.show")))
        menu.performActionForItem(at: menu.index(of: show))
        #expect(middle.window.isVisible)
        #expect(back.window.orderedIndex < middle.window.orderedIndex)
        session.moveWindowBackward(back)
        #expect(session.allImageWindows.map(\.windowId) == [2, 1, 3])
        session.imageWindowDidBecomeActive(back)
        session.imageWindowDidBecomeActive(back)
        #expect(session.allImageWindows.map(\.windowId) == [1, 2, 3])
        session.moveWindowToBack(back)
        session.imageWindowDidClose(middle)
        #expect(session.allImageWindows.map(\.windowId) == [3, 1])
        session.performKeyboardAction(.toggleVisibility)
        #expect(session.areWindowsHidden)
        #expect(session.allImageWindows.allSatisfy { !$0.window.isVisible })
    }

    @Test func screenShortcutsAffectOneDisplayAndGlobalShortcutsResetMixedStates() {
        let states = ScreenInfo.current().enumerated().map { index, screen in
            WindowState(
                imageName: AppConstants.defaultImageName,
                originX: screen.frame.midX - 60, originY: screen.frame.midY - 60,
                width: 120, height: 120, isFlippedHorizontally: false, windowId: index + 1, isHidden: true
            )
        }
        session.restoreWindows(states, images: images)
        let windows = session.allImageWindows
        session.performKeyboardAction(.toggleScreenVisibility)
        #expect(windows.count(where: { $0.window.isVisible }) == 1)
        session.performKeyboardAction(.toggleScreenGhostMode)
        #expect(windows.count(where: \.isGhostMode) == 1)
        session.performKeyboardAction(.toggleGhostMode)
        #expect(windows.allSatisfy { !$0.window.ignoresMouseEvents })
        session.performKeyboardAction(.toggleGhostMode)
        #expect(windows.allSatisfy { $0.window.ignoresMouseEvents })
        session.disableAllGhostMode()
        #expect(windows.allSatisfy { !$0.isGhostMode })
    }
}

@Suite("SliderMenuItemFactory Tests")
@MainActor
struct SliderMenuItemFactoryTests {
    @Test func opacitySliderFollowsWindowIdentityAndIgnoresClosedWindows() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: CGSize(width: 32, height: 32))
        let first = delegate.makeImageWindow(image: image, displayName: "a.png", windowId: 1)
        let second = delegate.makeImageWindow(image: image, displayName: "b.png", windowId: 2)
        defer {
            first.dismiss()
            second.dismiss()
        }
        delegate.zOrderedWindows = [first, second]
        let item = delegate.buildPerWindowOpacitySliderItem(for: first)
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        delegate.zOrderedWindows = [second, first]
        slider.doubleValue = 0.4
        try #require(slider.sendAction(slider.action, to: slider.target))
        #expect(first.imageView.opacityLevel == 0.4)
        #expect(SliderMenuItemFactory.percentLabel(in: container)?.stringValue == FormatUtils.formatOpacity(0.4))
        delegate.zOrderedWindows = [second]
        slider.doubleValue = 0.8
        try #require(slider.sendAction(slider.action, to: slider.target))
        #expect(first.imageView.opacityLevel == 0.4)
        #expect(second.imageView.opacityLevel == 1)
    }

    @Test func customGhostSliderFollowsCheckboxAndIgnoresEventsAfterGhostModeEnds() throws {
        let delegate = AppDelegate()
        let window = ImageWindow(image: NSImage(size: CGSize(width: 32, height: 32)))
        defer { window.dismiss() }
        window.windowId = 1
        delegate.zOrderedWindows = [window]
        window.setGhostMode(true)
        let item = delegate.buildPerWindowGhostAlphaSliderItem(for: window)
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        let checkbox = try #require(container.subviews.compactMap { $0 as? NSButton }.first)
        #expect(checkbox.accessibilityLabel() == L("management.ghost_custom_opacity"))
        #expect(slider.accessibilityLabel() == L("ghost.alpha_setting"))
        #expect(!slider.isEnabled)
        checkbox.performClick(nil)
        #expect(slider.isEnabled)
        slider.doubleValue = 0.6
        delegate.perWindowGhostAlphaSliderChanged(slider)
        #expect(window.customGhostAlpha == 0.6)
        delegate.togglePerWindowGhostAlphaCustom(checkbox)
        #expect(window.customGhostAlpha == 0.6)
        #expect(SliderMenuItemFactory.percentLabel(in: container)?.stringValue == FormatUtils.formatOpacity(0.6))
        checkbox.performClick(nil)
        #expect(!slider.isEnabled)
        delegate.perWindowGhostAlphaSliderChanged(slider)
        #expect(window.customGhostAlpha == nil)
        window.setGhostMode(false)
        checkbox.performClick(nil)
        #expect(window.customGhostAlpha == nil)
    }

    private final class Target: NSObject {
        @objc func changed(_ sender: NSSlider) {
            Issue.record("表示の同期だけでスライダーの変更が通知された")
        }
    }

    @Test("2 行のスライダー項目でスライダーと % 表示を取得・更新できる（スライダーの tag はウィンドウ番号のまま）")
    func twoRowItemLookupAndUpdate() throws {
        let target = Target()
        // % 表示ラベルの識別タグと同じ値をスライダーの tag（ウィンドウ番号）に入れても取り違えない
        let item = SliderMenuItemFactory.makeTwoRowItem(
            iconSymbol: AppConstants.opacitySymbol,
            text: "label",
            slider: SliderMenuItemFactory.SliderSpec(
                value: 0.5, range: 0...1, target: target, action: #selector(Target.changed(_:)), tag: 1
            )
        )
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        let percentLabel = try #require(SliderMenuItemFactory.percentLabel(in: container))
        #expect(slider.tag == 1)
        #expect(slider.accessibilityLabel() == "label")
        #expect(percentLabel.stringValue == FormatUtils.formatOpacity(0.5))

        SliderMenuItemFactory.update(container, value: 0.8)
        #expect(abs(slider.doubleValue - 0.8) < AppConstants.floatingPointTolerance)
        #expect(percentLabel.stringValue == FormatUtils.formatOpacity(0.8))
    }

    @Test("スライダーを無効にすると % 表示が薄くなり、有効に戻すと元に戻る")
    func setSliderEnabledDimsPercentLabel() throws {
        let target = Target()
        let item = SliderMenuItemFactory.makeSingleRowItem(
            iconSymbol: AppConstants.ghostModeSymbol,
            text: "label",
            slider: SliderMenuItemFactory.SliderSpec(
                value: 0.3, range: 0...1, target: target, action: #selector(Target.changed(_:))
            )
        )
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        let percentLabel = try #require(SliderMenuItemFactory.percentLabel(in: container))

        SliderMenuItemFactory.setSliderEnabled(false, in: container)
        #expect(slider.accessibilityLabel() == "label")
        #expect(!slider.isEnabled)
        #expect(percentLabel.alphaValue < 1.0)

        SliderMenuItemFactory.setSliderEnabled(true, in: container)
        #expect(slider.isEnabled)
        #expect(abs(percentLabel.alphaValue - 1.0) < AppConstants.floatingPointTolerance)
    }
}
