import Cocoa

// MARK: - Top Bar Builder

extension CropEditorPanelController {

    func createTopBar(width: CGFloat) -> NSView {
        let bar = NSView(frame: NSRect(
            x: 0, y: 0, width: width, height: AppConstants.cropEditorTopBarHeight
        ))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = Self.toolbarBackgroundColor(for: bar.effectiveAppearance).cgColor
        topBarView = bar

        let pillSize = AppConstants.cropEditorPillButtonSize
        let rowSpacing = Self.topBarRowSpacing

        // Centre the two rows within the bar height
        let twoRowsHeight = pillSize * 2 + rowSpacing
        let verticalOffset = (AppConstants.cropEditorTopBarHeight - twoRowsHeight) / 2

        let row2Y = verticalOffset                         // bottom row (row 2)
        let row1Y = verticalOffset + pillSize + rowSpacing // top row (row 1)

        addRow1(to: bar, rowY: row1Y)
        addRow2(to: bar, rowY: row2Y)

        return bar
    }

    func addRow1(to bar: NSView, rowY: CGFloat) {
        let pillSize = AppConstants.cropEditorPillButtonSize
        let sidePad = Self.topBarSidePadding
        let width = AppConstants.cropEditorPanelWidth
        // ── Row 1: [× Cancel]  [↩ Undo | Redo ↪]  [✓ Done] ──
        let (cancelPill, cancelButton) = makePillButton(symbolName: "xmark", action: #selector(cancelTapped))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.keyEquivalentModifierMask = []
        cancelButton.setAccessibilityLabel(L("common.cancel"))
        cancelPill.frame = NSRect(x: sidePad, y: rowY, width: pillSize, height: pillSize)
        bar.addSubview(cancelPill)
        pillContainers.append(cancelPill)

        let (donePill, doneBtn) = makePillButton(
            symbolName: "checkmark", action: #selector(doneTapped)
        )
        doneBtn.keyEquivalent = "\r"
        doneBtn.keyEquivalentModifierMask = []
        doneBtn.setAccessibilityLabel(L("common.ok"))
        donePill.frame = NSRect(
            x: width - sidePad - pillSize, y: rowY, width: pillSize, height: pillSize
        )
        bar.addSubview(donePill)
        doneButton = doneBtn
        donePillContainer = donePill
        // donePillContainer は updateDoneButtonAppearance で色管理するため pillContainers に追加しない

        (undoButton, redoButton) = addButtonPair(
            to: bar, x: (width - Self.buttonPairWidth) / 2, y: rowY,
            first: IconAction(symbol: "arrow.uturn.backward", label: L("layout.undo"), action: #selector(undoTapped)),
            second: IconAction(symbol: "arrow.uturn.forward", label: L("crop_editor.redo"), action: #selector(redoTapped))
        )
    }

    func addRow2(to bar: NSView, rowY: CGFloat) {
        let pillSize = AppConstants.cropEditorPillButtonSize
        let sidePad = Self.topBarSidePadding
        let width = AppConstants.cropEditorPanelWidth
        // ── Row 2: [Flip | Rotate]  [戻す] ──

        _ = addButtonPair(
            to: bar, x: sidePad, y: rowY,
            first: IconAction(
                symbol: WindowCommand.flip.symbol,
                label: L("adjust.flip"), action: #selector(flipTapped)
            ),
            second: IconAction(symbol: "rotate.right", label: L("crop_editor.rotate_90"), action: #selector(rotate90Tapped))
        )

        // Center: "戻す" revert button
        let revertX = (width - Self.revertPillWidth) / 2
        let revertContainer = makePillContainer(
            frame: NSRect(x: revertX, y: rowY, width: Self.revertPillWidth, height: pillSize)
        )

        let revertBtn = NSButton(frame: revertContainer.bounds)
        revertBtn.isBordered = false
        revertBtn.imagePosition = .noImage
        revertBtn.title = L("crop_editor.reset")
        revertBtn.font = NSFont.systemFont(ofSize: Self.revertFontSize, weight: .medium)
        revertBtn.contentTintColor = .systemYellow
        revertBtn.target = self
        revertBtn.action = #selector(resetTapped)
        revertContainer.addSubview(revertBtn)
        bar.addSubview(revertContainer)
        revertButton = revertBtn
        pillContainers.append(revertContainer)

        modeButtons = addButtonPair(
            to: bar, x: width - sidePad - Self.buttonPairWidth, y: rowY,
            first: IconAction(symbol: "angle", label: L("crop_editor.correction"), action: #selector(correctionModeTapped)),
            second: IconAction(symbol: "aspectratio", label: L("crop_editor.aspect_ratio"), action: #selector(aspectRatioModeTapped))
        )
    }

    func makePillContainer(frame: NSRect) -> NSView {
        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = Self.pillBackgroundCGColor(for: container.effectiveAppearance)
        container.layer?.cornerRadius = AppConstants.cropEditorPillCornerRadius
        return container
    }

    func configureIconButton(_ button: NSButton, symbolName: String, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.image = SFSymbolUtils.icon(
            symbolName, pointSize: Self.pillIconPointSize, weight: .medium
        )
        button.contentTintColor = .labelColor
    }

    /// Creates a pill-shaped container with a single icon button inside.
    func makePillButton(
        symbolName: String, action: Selector
    ) -> (container: NSView, button: NSButton) {
        let size = AppConstants.cropEditorPillButtonSize
        let container = makePillContainer(frame: NSRect(x: 0, y: 0, width: size, height: size))

        let button = NSButton(frame: container.bounds)
        configureIconButton(button, symbolName: symbolName, action: action)
        container.addSubview(button)
        return (container, button)
    }

    private static let buttonPairWidth = AppConstants.cropEditorPillButtonSize * 2 + separatorWidth

    private struct IconAction {
        let symbol: String
        let label: String
        let action: Selector
    }

    private func addButtonPair(
        to bar: NSView, x: CGFloat, y: CGFloat, first: IconAction, second: IconAction
    ) -> (NSButton, NSButton) {
        let size = AppConstants.cropEditorPillButtonSize
        let container = makePillContainer(frame: NSRect(x: x, y: y, width: Self.buttonPairWidth, height: size))
        bar.addSubview(container)
        pillContainers.append(container)

        func addButton(_ item: IconAction, at offset: CGFloat) -> NSButton {
            let button = NSButton(frame: NSRect(x: offset, y: 0, width: size, height: size))
            configureIconButton(button, symbolName: item.symbol, action: item.action)
            button.toolTip = item.label
            button.setAccessibilityLabel(item.label)
            container.addSubview(button)
            return button
        }

        let separator = NSView(frame: NSRect(
            x: size, y: Self.separatorInset, width: Self.separatorWidth, height: size - Self.separatorInset * 2
        ))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = Self.separatorCGColor()
        container.addSubview(separator)
        separatorViews.append(separator)
        return (addButton(first, at: 0), addButton(second, at: size + Self.separatorWidth))
    }
}

// MARK: - Shape Handlers

extension CropEditorPanelController {

    func handleShapeSelected(_ shape: CropShape) {
        commitPendingInteractions()
        var updated = currentCropRect.with(shape: shape)

        if shape == .roundedRectangle, updated.cornerRadii.isEffectivelyZero {
            // 角丸初回選択: デフォルト角丸を設定
            updated = updated.with(cornerRadii: CornerRadii.defaultLinked)
        }

        currentCropRect = updated
        canvasView?.initializeFromCropRect(updated)
        syncToolbarState(to: updated)
        recordCurrentState()
        updateRevertButtonVisibility()
    }

    func handleCornersLinkedToggled(_ linked: Bool) {
        commitPendingInteractions()
        currentCropRect = currentCropRect.with(cornersLinked: linked)
        canvasView?.updateCornersLinked(linked)
        recordCurrentState()
        updateRevertButtonVisibility()
    }
}
