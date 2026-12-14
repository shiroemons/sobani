import Foundation
import Testing
@testable import Sobani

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
