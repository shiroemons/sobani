import AppKit
import SwiftUI
import Testing
@testable import Sobani

extension WindowSessionTests {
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

    @Test func hidingWindowListDismissesTheImagePicker() async throws {
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(WindowListView(viewModel: model))
        defer { host.panel.close() }
        // ツールバー右端にある画像追加ボタンのフォーカス枠。
        let add = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minX > host.view.bounds.midX && frame.maxY < host.view.bounds.midY
        })
        try host.click(add)
        try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) == true }
        model.setPanelVisible(false)
        try await host.waitForLayout { host.panel.childWindows?.contains(where: { $0.isVisible }) != true }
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
}
