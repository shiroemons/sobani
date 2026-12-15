import AppKit
import SwiftUI
import Testing
@testable import Sobani

/// 管理パネルの位置エディタの入力変換・検証を検証するテスト
@Suite struct PositionEditorInputTests {

    private func makeFields(_ x: String, _ y: String, _ width: String, _ height: String) -> PositionEditorInput.Fields {
        PositionEditorInput.Fields(x: x, y: y, width: width, height: height)
    }

    /// 表示値は切り捨てではなく四捨五入されることを検証
    @Test func fieldsRoundInsteadOfTruncating() throws {
        let fields = PositionEditorInput.fields(originX: 10.6, originY: -10.6, width: 99.5, height: 0.4)
        #expect(fields == makeFields("11", "-11", "100", "0"))
    }

    /// NaN・無限大の値でもクラッシュせず空文字になることを検証
    @Test func fieldsWithNonFiniteValuesAreEmpty() throws {
        let fields = PositionEditorInput.fields(
            originX: .nan, originY: .infinity, width: -.infinity, height: 10
        )
        #expect(fields == makeFields("", "", "", "10"))
    }

    /// 正しい入力からフレームが得られることを検証
    @Test func parseValidFrame() throws {
        let frame = try #require(PositionEditorInput.parseFrame(makeFields("-120", " 40.5 ", "300", "200")))
        #expect(abs(frame.origin.x - (-120)) < AppConstants.floatingPointTolerance)
        #expect(abs(frame.origin.y - 40.5) < AppConstants.floatingPointTolerance)
        #expect(abs(frame.width - 300) < AppConstants.floatingPointTolerance)
        #expect(abs(frame.height - 200) < AppConstants.floatingPointTolerance)
    }

    /// 数値でない・有限でない・範囲外・正でないサイズの入力を拒否することを検証
    @Test(arguments: [
        ("nan", "0", "100", "100"),
        ("0", "inf", "100", "100"),
        ("0", "-infinity", "100", "100"),
        ("abc", "0", "100", "100"),
        ("", "0", "100", "100"),
        ("0", "0", "0", "100"),
        ("0", "0", "100", "-5"),
        ("1e300", "0", "100", "100"),
        ("0", "0", "100", "1e10"),
    ])
    func parseRejectsInvalidInput(x: String, y: String, width: String, height: String) throws {
        #expect(PositionEditorInput.parseFrame(makeFields(x, y, width, height)) == nil)
    }

    @Test @MainActor func applyingEditsPreservesLiveCoordinatesAndReturnsConstrainedDimensions() throws {
        let delegate = AppDelegate()
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 50)
        let window = delegate.makeImageWindow(image: image, displayName: "a.png", windowId: 1)
        delegate.zOrderedWindows = [window]
        let model = ManagementPanelViewModel(appDelegate: delegate)
        defer {
            model.setPanelVisible(false)
            window.dismiss()
        }
        window.setPositionAndSize(origin: .zero, size: CGSize(width: 240, height: 120))
        model.setPanelVisible(true)
        model.selectedWindowIds = [1]
        let original = makeFields("0", "0", "240", "120")
        let moved = makeFields("40", "0", "240", "120")
        window.setPositionAndSize(origin: CGPoint(x: 10, y: 22.5), size: CGSize(width: 320, height: 160))
        let applied = try #require(model.changePositionAndSize(windowId: 1, from: original, to: moved))
        #expect(applied == makeFields("40", "23", "320", "160"))
        #expect(window.imageFrameInScreen == CGRect(x: 40, y: 22.5, width: 320, height: 160))

        let wider = makeFields("40", "23", "500", "160")
        let resized = try #require(model.changePositionAndSize(windowId: 1, from: applied, to: wider))
        #expect(resized == makeFields("40", "23", "500", "250"))
        #expect(window.imageFrameInScreen == CGRect(x: 40, y: 22.5, width: 500, height: 250))
        #expect(model.windowStates.first?.frame == window.imageFrameInScreen)
        #expect(model.changePositionAndSize(windowId: 1, from: resized, to: resized) == nil)
        #expect(model.changePositionAndSize(windowId: 1, from: resized, to: makeFields("nan", "0", "1", "1")) == nil)
        model.selectedWindowIds = []
        #expect(model.changePositionAndSize(windowId: 1, from: resized, to: original) == nil)
        #expect(window.imageFrameInScreen == CGRect(x: 40, y: 22.5, width: 500, height: 250))
    }
}

extension WindowSessionTests {
    @Test(arguments: [true, false])
    func positionEditorAppliesChangesFromTheButtonAndReturnKey(useReturnKey: Bool) async throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 50)
        let window = session.makeImageWindow(image: image, displayName: "position.png", windowId: 1, in: images)
        session.zOrderedWindows = [window]
        window.setPositionAndSize(origin: CGPoint(x: 20, y: 40), size: CGSize(width: 240, height: 120))
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        model.selectedWindowIds = [1]
        let info = try #require(model.windows.first)
        let host = ManagementPanelTestHost(WindowPositionEditorView(viewModel: model, windowInfo: info))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let field = try #require(host.view.descendants(of: NSTextField.self).first { $0.isEditable && $0.stringValue == "240" })
        try #require(host.panel.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("500", replacementRange: editor.selectedRange())
        try await host.waitForLayout { field.stringValue == "500" }
        if useReturnKey {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.panel.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            ))
            host.panel.sendEvent(event)
        } else {
            let frame = field.convert(field.bounds, to: host.view)
            // 幅のフィールドの次の行にある適用ボタンを押す。
            let point = CGPoint(x: frame.minX + 10, y: host.view.isFlipped ? frame.maxY + 22 : frame.minY - 22)
            try host.click(at: point)
        }
        try await host.waitForLayout { window.imageFrameInScreen.size == CGSize(width: 500, height: 250) }
        #expect(window.imageFrameInScreen.origin == CGPoint(x: 20, y: 40))
        #expect(model.windowStates.first?.frame == window.imageFrameInScreen)
        try await host.waitForLayout {
            host.view.descendants(of: NSTextField.self).contains { $0.isEditable && $0.stringValue == "250" }
        }
    }
}
