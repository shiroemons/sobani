import AppKit
import ServiceManagement
import Testing
@testable import Sobani

@Suite @MainActor struct AppDialogTests {
    @Test func versionInfoOmitsDuplicateBuildsAndHandlesMissingMetadata() {
        let unknown = AppConstants.VersionInfo(info: nil)
        #expect(unknown.version == "unknown")
        #expect(unknown.buildLabel.isEmpty)
        let invalid = AppConstants.VersionInfo(info: ["CFBundleShortVersionString": "", "CFBundleVersion": 123])
        #expect(invalid.version == "unknown")
        #expect(invalid.buildLabel.isEmpty)
        let same = AppConstants.VersionInfo(info: ["CFBundleShortVersionString": "1.2", "CFBundleVersion": "1.2"])
        #expect(same.version == "1.2")
        #expect(same.buildLabel.isEmpty)
        let different = AppConstants.VersionInfo(info: ["CFBundleShortVersionString": "1.2", "CFBundleVersion": "123"])
        #expect(different.version == "1.2")
        #expect(different.buildLabel == "123")
    }

    @Test("メニューから開いた「このアプリについて」に現在のバージョンを表示する")
    func aboutPanelShowsCurrentVersion() throws {
        let delegate = AppDelegate()
        let menu = NSMenu()
        delegate.updateStatusMenu(menu)
        let index = try #require(menu.items.firstIndex { $0.action == #selector(AppDelegate.showAbout) })
        let visible = NSApp.windows.filter(\.isVisible)
        menu.performActionForItem(at: index)
        let panel = try #require(NSApp.windows.first { $0.isVisible && !visible.contains($0) && $0.canBecomeKey })
        defer { panel.orderOut(nil) }
        let labels = try #require(panel.contentView).descendants(of: NSTextField.self)
        #expect(labels.contains { $0.stringValue.contains(AppConstants.versionInfo.version) })
    }

    @Test("確認ダイアログで選択したキャンセルを呼び出し元に返す")
    func cancelConfirmation() async throws {
        let alert = AlertFactory.confirmation(messageText: "確認")
        let cancel = try #require(alert.buttons.last)
        let response = try await present(window: alert.window) { _ in
            cancel.performClick(nil)
        } using: {
            AlertFactory.present(alert)
        }
        #expect(response == .alertSecondButtonReturn)
    }

    @Test("画像選択をキャンセルするとファイルを返さない")
    func cancelImageSelection() async throws {
        let panel = ImageFileDialog.makeOpenPanel()
        let selection = try await present(window: panel) { _ in
            panel.cancel(nil)
        } using: {
            ImageFileDialog.selectFile(panel)
        }
        #expect(selection == nil)
    }

    @Test func failedLoginRegistrationShowsTheErrorAndKeepsThePreviousState() async throws {
        let service = MockLoginItemService(mockStatus: .notRegistered, shouldThrow: true)
        let manager = LaunchAtLoginManager(service: service)
        let status = try await presentAlert(message: MockLoginItemService.MockError.testError.localizedDescription) {
            let opened = MockLoginItemService.settingsOpenCount
            let result = manager.applySelection(true)
            #expect(MockLoginItemService.settingsOpenCount == opened)
            return result
        }
        #expect(status == .notRegistered)
        #expect(!manager.isRegistered)
    }

    @Test func standaloneBackgroundRemovalReportsFailureAndKeepsTheImage() async throws {
        let original = try DraggableImageViewImageReplacementTests.makeImage(width: 32, height: 32)
        let window = ImageWindow(image: original)
        defer { window.dismiss() }
        let error = BackgroundRemovalError.noForegroundDetected
        let processor = BackgroundRemovalManager { _, _ in throw error }
        try await presentAlert(message: L("background_removal.error.title"), detail: error.localizedDescription) {
            await withCheckedContinuation { continuation in
                window.removeBackground(using: processor) { continuation.resume() }
            }
        }
        #expect(window.imageView.sourceImage === original)
        #expect(!window.isRemovingBackground && window.spinnerOverlay == nil)
    }

    @Test func standaloneImageWindowPreservesTheOriginalOnCancellationAndLoadFailure() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try DraggableImageViewImageReplacementTests.makeImage(width: 12, height: 12)
        let window = ImageWindow(image: original, imageManager: ImageManager(baseDirectory: directory))
        defer { window.dismiss() }
        try await present { modal in
            guard let picker = modal as? NSOpenPanel else {
                Issue.record("画像選択画面が表示されなかった")
                NSApp.abortModal()
                return
            }
            picker.cancel(nil)
        } using: {
            window.changeImage()
        }
        #expect(window.imageView.sourceImage === original)
        let missing = directory.appendingPathComponent("missing.png")
        try await presentAlert(message: L("image.error.load_failed"), detail: missing.lastPathComponent) {
            window.loadAndApplyImage(from: missing)
        }
        #expect(window.imageView.sourceImage === original)
    }

    @Test func standaloneImageDeletionRequiresConfirmationAndReportsMissingFiles() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let images = ImageManager(baseDirectory: directory)
        let name = try #require(images.registerPNGData(createTestPNGData(), name: UUID().uuidString))
        let original = try #require(images.registeredImage(named: name)?.image)
        let window = ImageWindow(image: original, imageManager: images)
        defer { window.dismiss() }
        let sender = NSMenuItem()
        sender.representedObject = name
        try await presentAlert(message: L("registered_images.delete_confirm_title"), detail: name, button: L("common.cancel")) {
            window.deleteRegisteredImage(sender)
        }
        #expect(images.registeredImageNames() == [name])
        try #require(images.removeRegisteredImage(named: name))
        try await presentAlert(message: L("registered_images.delete_failed")) {
            window.deleteRegisteredImage(sender)
        }
        #expect(window.imageView.sourceImage === original)
    }

    private func presentAlert<Result>(
        message: String, detail: String? = nil, button: String = L("common.ok"), using show: () async -> Result
    ) async throws -> Result {
        try await present { window in
            let labels = window.contentView?.descendants(of: NSTextField.self).map(\.stringValue) ?? []
            #expect(labels.contains(message))
            if let detail { #expect(labels.contains { $0.contains(detail) }) }
            guard let target = window.contentView?.descendants(of: NSButton.self).first(where: { $0.title == button }) else {
                Issue.record("警告画面に指定のボタンがない")
                NSApp.abortModal()
                return
            }
            target.performClick(nil)
        } using: { await show() }
    }

    private func present<Result>(
        window: NSWindow? = nil, action: @escaping @MainActor (NSWindow) -> Void, using show: () async -> Result
    ) async throws -> Result {
        try #require(NSApp.modalWindow == nil)
        let deadline = ContinuousClock.now + .seconds(4)
        var handled: NSWindow?
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                if ContinuousClock.now >= deadline {
                    Issue.record("ダイアログが時間内に閉じなかった")
                    NSApp.abortModal()
                } else if handled == nil, let modal = NSApp.modalWindow, modal.isVisible, window == nil || modal === window {
                    handled = modal
                    action(modal)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        let result = await show()
        #expect(handled?.isVisible == false)
        return result
    }
}
