import AppKit
import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Sobani

/// PositionLogger の記録・読み込み・クリア・エクスポート動作を検証するテスト
@Suite(.serialized)
@MainActor final class PositionLoggerTests {
    let tempDir: URL
    let positionLogger: PositionLogger
    private let suiteName: String

    init() throws {
        let suiteName = "test-position-log-\(UUID().uuidString)"
        self.suiteName = suiteName
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PositionLoggerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        positionLogger = PositionLogger(baseDirectory: tempDir, defaults: defaults)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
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

    @Test func appendingAfterAnInterruptedLinePreservesReadableEntries() throws {
        positionLogger.isEnabled = true
        let url = tempDir.appendingPathComponent("position_log.jsonl")
        try Data().write(to: url)
        positionLogger.log(event: "first")
        var data = try Data(contentsOf: url)
        #expect(data.first == UInt8(ascii: "{"))
        try #require(data.popLast() == UInt8(ascii: "\n"))
        try data.write(to: url)
        positionLogger.log(event: "second")
        #expect(positionLogger.loadEntries().map(\.event) == ["first", "second"])
        data = try Data(contentsOf: url)
        data.append(contentsOf: "{incomplete".utf8)
        try data.write(to: url)
        positionLogger.log(event: "third")
        #expect(positionLogger.loadEntries().map(\.event) == ["first", "second", "third"])
        #expect(try String(contentsOf: url, encoding: .utf8).contains("{incomplete\n"))
    }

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

    @Test func clearRemovesAllEntries() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "test")
        try positionLogger.clearAll()
        try positionLogger.clearAll()
        #expect(positionLogger.loadEntries().isEmpty)
    }

    @Test func clearPreservesDirectoryAtLogPath() throws {
        let directory = tempDir.appendingPathComponent("position_log.jsonl")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("keep")
        let data = Data("original".utf8)
        try data.write(to: file)
        #expect(throws: CocoaError(.fileWriteNoPermission)) { try positionLogger.clearAll() }
        #expect(try Data(contentsOf: file) == data)
    }

    @Test func clearPreservesLinkAndItsTarget() throws {
        let link = tempDir.appendingPathComponent("position_log.jsonl")
        let file = tempDir.appendingPathComponent("keep")
        let data = Data("original".utf8)
        try data.write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: CocoaError(.fileWriteNoPermission)) { try positionLogger.clearAll() }
        #expect(try Data(contentsOf: link) == data)
        #expect(try Data(contentsOf: file) == data)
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

    @Test(arguments: PositionLogger.ExportFormat.allCases)
    func exportProtectsActiveLog(_ format: PositionLogger.ExportFormat) throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "before")
        let source = tempDir.appendingPathComponent("position_log.jsonl")
        let link = tempDir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        for destination in [source, link] {
            #expect(throws: CocoaError(.fileWriteFileExists)) {
                try positionLogger.export(format, to: destination)
            }
        }
        positionLogger.log(event: "after")
        #expect(positionLogger.loadEntries().map(\.event) == ["before", "after"])
    }

    @Test func exportAsJSONLReturnsValidData() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "export.test")
        let url = tempDir.appendingPathComponent("output.jsonl")
        try positionLogger.export(.jsonl, to: url)
        let data = try Data(contentsOf: url)
        #expect(!data.isEmpty)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("export.test"))
    }

    @Test func exportAsJSONReturnsValidArray() throws {
        positionLogger.isEnabled = true
        let screen = ScreenInfo(frame: CGRect(x: -500, y: 20, width: 500, height: 900), displayID: 4, isMain: false)
        positionLogger.log(event: "json.test", screens: PositionLogger.screenSnapshots(from: [screen]))
        positionLogger.log(event: "wake", context: ["source": "日本語\n\"display\""])
        let original = positionLogger.loadEntries()
        let url = tempDir.appendingPathComponent("output.json")
        try positionLogger.export(.json, to: url)
        let data = try Data(contentsOf: url)
        #expect(!data.isEmpty)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = try decoder.decode([PositionLogger.LogEntry].self, from: data)
        #expect(entries.map(\.id) == original.map(\.id))
        #expect(entries.map(\.timestamp) == original.map(\.timestamp))
        #expect(entries.map(\.event) == ["json.test", "wake"])
        #expect(entries.first?.screens?.first?.originX == -500)
        #expect(entries.last?.context == ["source": "日本語\n\"display\""])
    }

    @Test(arguments: PositionLogger.ExportFormat.allCases)
    func exportPreservesDestinationOnReadOrDecodingFailure(_ format: PositionLogger.ExportFormat) throws {
        let source = tempDir.appendingPathComponent("position_log.jsonl")
        let output = tempDir.appendingPathComponent("output")
        let original = Data("original".utf8)
        try original.write(to: output)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try positionLogger.export(format, to: output) }
        #expect(try Data(contentsOf: output) == original)
        try FileManager.default.removeItem(at: source)

        positionLogger.isEnabled = true
        positionLogger.log(event: "valid")
        var data = try Data(contentsOf: source)
        data.append(Data("broken\n".utf8))
        try data.write(to: source)
        #expect(positionLogger.loadEntries().map(\.event) == ["valid"])
        #expect(throws: DecodingError.self) { try positionLogger.export(format, to: output) }
        #expect(try Data(contentsOf: output) == original)
    }

    @Test func exportEmptyFile() throws {
        let source = tempDir.appendingPathComponent("position_log.jsonl")
        let output = tempDir.appendingPathComponent("output")
        try Data().write(to: source)
        try positionLogger.export(.jsonl, to: output)
        #expect(try Data(contentsOf: output).isEmpty)
        try positionLogger.export(.json, to: output)
        let entries = try JSONDecoder().decode([PositionLogger.LogEntry].self, from: Data(contentsOf: output))
        #expect(entries.isEmpty)
    }

}

// MARK: - ログの閲覧

extension PositionLoggerTests {
    @Test func screenChangeDetailsSupportMultipleContextValuesWithoutWindows() {
        let screen = PositionLogger.ScreenSnapshot(displayID: 1, originX: 0, originY: 0, width: 800, height: 600, isMain: true)
        let entry = PositionLogger.LogEntry(
            id: UUID(), timestamp: Date(), event: "screen.change", screens: [screen],
            windows: nil, context: ["source": "wake", "count": "1"]
        )
        let host = NSHostingController(rootView: PositionLogDetailView(entry: entry))
        let size = CGSize(width: 480, height: 640)
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.layoutSubtreeIfNeeded()
        let measured = host.sizeThatFits(in: size)
        #expect(measured.width > 0 && measured.height > 0)
        #expect(entry.orderedContext.map(\.key) == ["count", "source"])
        #expect(entry.summary == "count=1 source=wake screens=1")
    }

    @Test("管理パネルはデリゲート解放後も同じ記録先を使う")
    func logStoreSurvivesDelegateRelease() throws {
        var delegate: AppDelegate? = AppDelegate(positionLogger: positionLogger)
        let model = try ManagementPanelViewModel(appDelegate: #require(delegate), imageManager: ImageManager(baseDirectory: tempDir))
        delegate = nil
        #expect(model.appDelegate == nil)
        #expect(model.positionLogger === positionLogger)
    }

    @Test func logEventColorsDistinguishSources() {
        let colors: [String: Color] = [
            "states.load": .blue, "restore": .orange, "wake.restore": .orange, "sleep": .purple,
            "screen.change": .green, "pending.add": .yellow, "snapshot": .gray, "other": .secondary
        ]
        for (event, expected) in colors {
            #expect(ColorBadge(event: event).badgeColor == expected)
        }
    }

    @Test("書き出しメニューで選んだ形式を管理パネルの保存ダイアログに渡す")
    func exportMenuWritesChosenFormat() async throws {
        try await withRecordedEntry { host, browser, buttons, model in
            model.presentingWindow = host.panel
            let clear = buttons.clear
            let frame = clear.convert(clear.bounds, to: host.view)
            let export = CGPoint(x: (frame.maxX + host.view.bounds.maxX) / 2, y: frame.midY)
            let menu = try await host.menu(at: export)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            for format in PositionLogger.ExportFormat.allCases {
                let output = tempDir.appendingPathComponent("menu.\(format.rawValue)")
                model.presentFileDialog = { [weak panel = host.panel] dialog, window in
                    #expect(window === panel)
                    #expect(dialog.allowedContentTypes.count == 1)
                    #expect(dialog.allowedContentTypes.first?.preferredFilenameExtension == format.rawValue)
                    #expect(dialog.nameFieldStringValue == "position_log.\(format.rawValue)")
                    return [output]
                }
                let item = try #require(menu.item(withTitle: format.rawValue.uppercased()))
                try #require(item.isEnabled)
                menu.performActionForItem(at: menu.index(of: item))
                try await host.waitForLayout { FileManager.default.fileExists(atPath: output.path) }
                #expect(browser.failure == nil)
                let data = try Data(contentsOf: output)
                let exported = switch format {
                case .json: try decoder.decode([PositionLogger.LogEntry].self, from: data)
                case .jsonl: [try decoder.decode(PositionLogger.LogEntry.self, from: data)]
                }
                #expect(exported.map(\.id) == browser.visibleEntries.map(\.id))
            }
        }
    }

    private typealias LogButtons = (clear: NSButton, info: NSButton)

    private func withRecordedEntry(
        glass: Bool = false,
        _ check: (ManagementPanelTestHost, PositionLogBrowser, LogButtons, ManagementPanelViewModel) async throws -> Void
    ) async throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "wake")
        let delegate = AppDelegate(positionLogger: positionLogger)
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: ImageManager(baseDirectory: tempDir))
        model.setPanelVisible(true)
        let browser = PositionLogBrowser(logger: positionLogger)
        let host = ManagementPanelTestHost(
            PositionLogView(viewModel: model, browser: browser)
                .environment(\.panelGlass, PanelGlass(enabled: glass, reduceTransparency: false))
        )
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { browser.entryCount == 1 && !host.view.descendants(of: NSTableView.self).isEmpty }
        // OS によって書き出しメニューやフィルターも NSButton の派生型になる。
        let buttons = host.view.descendants(of: NSButton.self).filter {
            $0.enclosingScrollView == nil && !($0 is NSPopUpButton) && !$0.bounds.isEmpty
        }
        func frame(_ button: NSButton) -> CGRect { button.convert(button.bounds, to: host.view) }
        let top = try #require(buttons.map { frame($0).midY }.min())
        let toolbar = buttons.filter { frame($0).minY <= top }.sorted { frame($0).midX < frame($1).midX }
        let clear = try #require(toolbar.dropFirst().first)
        let info = try #require(buttons.max { frame($0).midY < frame($1).midY })
        try await check(host, browser, (clear, info), model)
    }

    @Test func glassLogTableShowsSelectionWithoutOpaqueAlternatingRows() async throws {
        guard #available(macOS 26, *) else { return }
        try await withRecordedEntry(glass: true) { host, browser, _, _ in
            let table = try #require(self.findTable(in: host.view))
            #expect(!table.usesAlternatingRowBackgroundColors)
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            try await host.waitForLayout { browser.selectedEntry?.event == "wake" }
            #expect(table.selectedRow == 0)
        }
    }

    @Test func hidingThePanelCancelsPendingLogDeletion() async throws {
        try await withRecordedEntry { host, browser, buttons, model in
            buttons.clear.performClick(nil)
            try await host.waitForLayout { host.panel.attachedSheet != nil }
            host.panel.orderOut(nil)
            model.setPanelVisible(false)
            try await host.waitForLayout { host.panel.attachedSheet == nil && browser.entryCount == 0 }
            model.setPanelVisible(true)
            host.panel.makeKeyAndOrderFront(nil)
            try await host.waitForLayout { browser.entryCount == 1 }
            #expect(host.panel.attachedSheet == nil)
            #expect(browser.visibleEntries.map(\.event) == ["wake"])
        }
    }

    @Test func footerTogglesTheLogExplanation() async throws {
        try await withRecordedEntry { host, browser, buttons, _ in
            let info = buttons.info
            info.performClick(nil)
            try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) == true }
            info.performClick(nil)
            try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) != true }
            #expect(browser.visibleEntries.map(\.event) == ["wake"])
        }
    }

    @Test(arguments: [true, false])
    func clearRequiresConfirmationAndRemovesTheDisplayedEntries(glass: Bool) async throws {
        try await withRecordedEntry(glass: glass) { host, browser, buttons, _ in
            let clear = buttons.clear
            clear.performClick(nil)
            try await host.pressConfirmationButton(L("common.cancel"))
            #expect(positionLogger.loadEntries().map(\.event) == ["wake"])
            clear.performClick(nil)
            try await host.pressConfirmationButton(L("log.clear"))
            try await host.waitForLayout { browser.visibleEntries.isEmpty }
            #expect(positionLogger.loadEntries().isEmpty)
            #expect(positionLogger.isEnabled)
        }
    }

    @Test func failedClearShowsAnAlertAndRetainsTheLogUntilRetry() async throws {
        try await withRecordedEntry { host, browser, buttons, _ in
            let log = tempDir.appendingPathComponent("position_log.jsonl")
            let original = try Data(contentsOf: log)
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: log.path)
            defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: log.path) }
            buttons.clear.performClick(nil)
            try await host.pressConfirmationButton(L("log.clear"))
            try await host.waitForLayout { browser.failure != nil }
            #expect(browser.failure?.title == L("log.clear.failed"))
            #expect(browser.failure?.message.isEmpty == false)
            #expect(browser.visibleEntries.map(\.event) == ["wake"])
            #expect(try Data(contentsOf: log) == original)
            try await host.pressConfirmationButton(L("common.ok"))
            #expect(browser.failure == nil)
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: log.path)
            browser.clearAll()
            #expect(browser.entryCount == 0)
            #expect(!FileManager.default.fileExists(atPath: log.path))
        }
    }

    @Test func exportingToTheActiveLogReportsFailureAndAllowsRetry() async throws {
        try await withRecordedEntry { host, browser, _, _ in
            let file = tempDir.appendingPathComponent("position_log.jsonl")
            await browser.export(.jsonl) { _ in file }
            #expect(browser.failure?.title == L("log.export.failed"))
            #expect(browser.failure?.message.isEmpty == false)
            try await host.pressConfirmationButton(L("common.ok"))
            #expect(browser.failure == nil)
            let destination = tempDir.appendingPathComponent("copy.jsonl")
            await browser.export(.jsonl) { _ in destination }
            #expect(browser.failure == nil)
            #expect(try Data(contentsOf: destination) == Data(contentsOf: file))
        }
    }

    @Test func recordingCanBeEnabledFromTheEmptyLogAndReloaded() async throws {
        positionLogger.isEnabled = false
        let delegate = AppDelegate(positionLogger: positionLogger)
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: ImageManager(baseDirectory: tempDir))
        model.setPanelVisible(true)
        let browser = PositionLogBrowser(logger: positionLogger)
        let host = ManagementPanelTestHost(PositionLogView(viewModel: model, browser: browser))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let scroll = try #require(host.view.descendants(of: NSScrollView.self).first)
        let document = try #require(scroll.documentView)
        // 空表示の操作は記録開始だけ。SwiftUI のフォーカス枠は OS によって NSButton にならない。
        let button = try #require(document.descendants(of: NSView.self).first { !$0.bounds.isEmpty && $0.bounds.width < document.bounds.width })
        try host.click(button)
        try await host.waitForLayout { self.positionLogger.isEnabled }
        positionLogger.log(event: "wake")
        let reload = try #require(host.view.descendants(of: NSButton.self).first { $0.isEnabled })
        reload.performClick(nil)
        try await host.waitForLayout { browser.entryCount == 1 }
        #expect(browser.visibleEntries.map(\.event) == ["wake"])
        browser.filterText = "missing"
        let field = try #require(host.view.descendants(of: NSTextField.self).first { $0.isEditable })
        try await host.waitForLayout { field.stringValue == "missing" }
        #expect(browser.visibleEntries.isEmpty)
        let fieldFrame = field.convert(field.bounds, to: host.view)
        let clear = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return frame.minX > fieldFrame.maxX && frame.width <= fieldFrame.height && frame.contains(CGPoint(x: frame.midX, y: fieldFrame.midY))
        })
        try host.click(clear)
        try await host.waitForLayout { browser.filterText.isEmpty }
        #expect(browser.visibleEntries.map(\.event) == ["wake"])
    }

    @Test(arguments: PositionLogger.ExportFormat.allCases)
    func browserExportsToChosenFileOnly(_ format: PositionLogger.ExportFormat) async throws {
        let browser = PositionLogBrowser(logger: positionLogger)
        browser.isEnabled = true
        let output = tempDir.appendingPathComponent("export.\(format.rawValue)")
        await browser.export(format) { panel in
            #expect(panel.nameFieldStringValue == "position_log.\(format.rawValue)")
            return nil
        }
        positionLogger.log(event: "wake")
        browser.reload()
        browser.selectedEntryId = try #require(browser.visibleEntries.first?.id)
        await browser.export(format) { _ in output }
        #expect(browser.failure == nil)
        browser.clearAll()
        #expect(browser.entryCount == 0)
        #expect(browser.selectedEntryId == nil)
        #expect(positionLogger.loadEntries().isEmpty)
        #expect(try String(contentsOf: output, encoding: .utf8).contains("wake"))
    }

    @Test func logBrowserDisplaysAndFiltersSavedEntries() throws {
        let browser = PositionLogBrowser(logger: positionLogger)
        browser.isEnabled = true
        #expect(positionLogger.isEnabled)
        let window = PositionLogger.WindowSnapshot(
            windowId: 42, originX: 0, originY: 0, width: 10, height: 10,
            imageWidth: 10, imageHeight: 10, displayID: nil
        )
        positionLogger.log(event: "wake", windows: [window], context: ["device": "Display"])
        positionLogger.log(event: "sleep", context: ["device": "Display"])
        positionLogger.log(event: "wake", context: ["device": "Projector"])
        browser.setVisible(true)
        #expect(browser.entryCount == 3)
        #expect(browser.eventNames == ["sleep", "wake"])
        #expect(browser.visibleEntries.map(\.event) == ["wake", "sleep", "wake"])
        let selected = try #require(browser.visibleEntries.first)
        browser.selectedEntryId = selected.id
        #expect(browser.selectedEntry?.summary == "device=Display")
        #expect(selected.windowLabels == "#42")
        #expect(browser.visibleEntries.last?.windowLabels == nil)
        try checkLogLayout(browser)

        browser.sortOrder = [KeyPathComparator(\.event, order: .forward)]
        #expect(browser.visibleEntries.map(\.event) == ["sleep", "wake", "wake"])
        browser.selectedEventFilter = "wake"
        for query in ["", "WAKE", "42", "#42", "disPlay", "DEVICE"] {
            browser.filterText = query
            #expect(browser.visibleEntries.first?.id == selected.id)
            #expect(browser.visibleEntries.count == (["", "WAKE", "DEVICE"].contains(query) ? 2 : 1))
        }
        browser.selectedEventFilter = "sleep"
        browser.filterText = "42"
        #expect(browser.visibleEntries.isEmpty)
        #expect(browser.selectedEntry == nil)
        try checkLogLayout(browser)
        browser.selectedEventFilter = nil
        #expect(browser.selectedEntry?.id == selected.id)
        browser.filterText = "display"
        browser.sortOrder = [KeyPathComparator(\.event, order: .reverse)]
        #expect(browser.visibleEntries.map(\.event) == ["wake", "sleep"])
        browser.setVisible(false)
        #expect(browser.visibleEntries.isEmpty)
        browser.setVisible(true)
        #expect(browser.visibleEntries.map(\.event) == ["wake", "sleep"])
        browser.filterText = ""
        #expect(browser.visibleEntries.count == 3)
    }

    @Test func logTimestampsDistinguishTodayAndPreviousDays() {
        let now = Date()
        for date in [now, now.addingTimeInterval(-172_800)] {
            let entry = PositionLogger.LogEntry(
                id: UUID(), timestamp: date, event: "wake", screens: nil, windows: [], context: nil
            )
            #expect(entry.windowLabels == nil)
            #expect(entry.detailTime.count == 23)
            let time = entry.detailTime.dropLast(4).suffix(8)
            #expect(entry.listTime.hasSuffix(time))
            #expect(entry.listTime.count == (date == now ? 8 : 14))
        }
    }

    @Test func logBrowserReloadDropsUnavailableEventAndPreservesSearchText() throws {
        positionLogger.isEnabled = true
        positionLogger.log(event: "wake")
        let browser = PositionLogBrowser(logger: positionLogger)
        browser.setVisible(true)
        let selected = try #require(browser.visibleEntries.first)
        browser.selectedEntryId = selected.id
        browser.selectedEventFilter = "wake"
        browser.filterText = "display"
        browser.reload()
        #expect(browser.selectedEntryId == selected.id)
        browser.setVisible(false)
        #expect(browser.entryCount == 0)
        #expect(browser.eventNames == ["wake"])
        #expect(browser.selectedEventFilter == "wake")

        try positionLogger.clearAll()
        positionLogger.log(event: "sleep", context: ["source": "display"])
        browser.setVisible(true)
        #expect(browser.selectedEntryId == nil)
        #expect(browser.eventNames == ["sleep"])
        #expect(browser.selectedEventFilter == nil)
        #expect(browser.filterText == "display")
        #expect(browser.visibleEntries.map(\.event) == ["sleep"])
    }

    private func checkLogLayout(_ browser: PositionLogBrowser) throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(
            appDelegate: delegate,
            presetManager: LayoutPresetManager(baseDirectory: tempDir),
            imageManager: ImageManager(baseDirectory: tempDir)
        )
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let host = NSHostingController(rootView: PositionLogView(viewModel: model, browser: browser))
        let size = CGSize(width: AppConstants.managementPanelWidth, height: AppConstants.managementPanelHeight)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(size)
        host.view.layoutSubtreeIfNeeded()
        let measured = host.sizeThatFits(in: size)
        #expect(measured.width.isFinite && measured.width > 0)
        #expect(measured.height.isFinite && measured.height > 0)
        let table = findTable(in: host.view)
        if browser.visibleEntries.isEmpty {
            #expect(table == nil)
        } else {
            let table = try #require(table)
            #expect(table.numberOfRows == browser.visibleEntries.count)
            #expect(table.numberOfColumns == 4)
            for column in table.tableColumns.indices {
                #expect(table.view(atColumn: column, row: 0, makeIfNecessary: true) != nil)
            }
        }
    }

    private func findTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.findTable(in: $0) }.first
    }

}

// MARK: - スナップショット付きログ

extension PositionLoggerTests {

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
    @Test(arguments: [true, false])
    func trimsEntriesWhenExceedingMaxEntries(failFirstTrim: Bool) throws {
        positionLogger.isEnabled = true
        for idx in 0..<PositionLogger.maxEntries {
            positionLogger.log(event: "e\(idx)")
        }
        var total = PositionLogger.maxEntries + 1
        if failFirstTrim {
            // 既存ファイルへの追記だけが成功し、ディレクトリ内の置き換えが失敗する場合。
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: tempDir.path)
            positionLogger.log(event: "e\(total - 1)")
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: tempDir.path)
            #expect(positionLogger.loadEntries().count == total)
            total += 1
        }
        positionLogger.log(event: "e\(total - 1)")
        let entries = positionLogger.loadEntries()
        #expect(entries.count == PositionLogger.trimTarget)
        #expect(entries.first?.event == "e\(total - PositionLogger.trimTarget)")
        #expect(entries.suffix(2).map(\.event) == ["e\(total - 2)", "e\(total - 1)"])
        positionLogger.log(event: "next")
        let updated = positionLogger.loadEntries()
        #expect(updated.count == PositionLogger.trimTarget + 1)
        #expect(updated.last?.event == "next")
    }
}
