import AppKit
import Foundation
import Testing
@testable import Sobani

@Suite @MainActor struct ManagementPanelWindowOrderTests {
    @Test func layoutAndPanelFollowVisibleWindowOrder() async throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        let states = [0.4, 0.6, 0.8].map { opacity in
            WindowState(
                imageName: AppConstants.defaultImageName, originX: 100, originY: 100,
                width: 100, height: 100, isFlippedHorizontally: false,
                opacityLevel: opacity, isHidden: opacity == 0.6
            )
        }
        let layout = LayoutPreset(name: "Test", createdAt: Date(), states: states)
        delegate.applyLayout(layout)
        defer {
            model.setPanelVisible(false)
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }

        func checkOrder(_ expected: [CGFloat]) throws {
            let windows = delegate.zOrderedWindows
            let numbers = try #require(NSWindow.windowNumbers(options: []))
            let visible = numbers.compactMap { number in
                windows.first { $0.window.windowNumber == number.intValue }?.imageView.opacityLevel
            }
            #expect(visible == expected)
            #expect(model.windowStates.filter { !$0.isHidden }.map(\.opacityLevel) == expected)
            #expect(model.windowStates.map(\.windowId) == delegate.captureCurrentWindowStates().reversed().map(\.windowId))
        }

        try checkOrder([0.8, 0.4])
        #expect(model.windowStates.map(\.opacityLevel) == layout.frontToBackStates.map(\.opacityLevel))
        let back = try #require(delegate.zOrderedWindows.last)
        delegate.moveWindowForward(back)
        try checkOrder([0.4, 0.8])
        // 表示状態の通知だけは間引かれる。パネルを手動更新せず、反映を待ってから実表示と照合する。
        func waitForVisibleCount(_ count: Int) async throws {
            for _ in 0..<100 {
                if model.visibleWindowCount == count { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(model.visibleWindowCount == count)
        }
        delegate.setWindowsHidden(true)
        try await waitForVisibleCount(0)
        try checkOrder([])
        delegate.setWindowsHidden(false)
        try await waitForVisibleCount(3)
        try checkOrder([0.4, 0.6, 0.8])
    }
}

/// 管理パネルからの削除でアプリが終了するか（確認が必要か）の判定を検証するテスト
@Suite struct ManagementPanelDeletionTests {

    @Test @MainActor func duplicatePreservesEditsAndOnlyShowsCopy() throws {
        let delegate = AppDelegate()
        let state = WindowState(
            imageName: AppConstants.defaultImageName, originX: 100, originY: 100, width: 120, height: 160,
            isFlippedHorizontally: true, rotationAngle: 45, opacityLevel: 0.5, isHidden: true
        )
        delegate.applyLayout(LayoutPreset(name: "A", createdAt: Date(), states: [state]))
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        let original = try #require(delegate.zOrderedWindows.first)
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.duplicateWindow(windowId: original.windowId)
        let copy = try #require(delegate.zOrderedWindows.first)
        #expect(delegate.zOrderedWindows.count == 2)
        #expect(copy.windowId != original.windowId)
        #expect(original.isHidden && !copy.isHidden)
        #expect(copy.imageView.isFlippedHorizontally)
        #expect(copy.imageView.rotationAngle == 45)
        #expect(copy.imageView.opacityLevel == 0.5)
    }

    /// すべてのウィンドウを削除する場合のみ true になることを検証
    @Test func removesAllWindowsOnlyWhenEveryWindowIsDeleted() throws {
        let existing = [1, 2, 3]
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 2, 3], existingIds: existing))
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 2, 3, 99], existingIds: existing))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 3], existingIds: existing))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [99], existingIds: existing))
    }

    /// 最後の1つを削除する場合は true、ウィンドウがない場合は false になることを検証
    @Test func lastWindowAndEmptyList() throws {
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [7], existingIds: [7]))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [7], existingIds: []))
    }
}
