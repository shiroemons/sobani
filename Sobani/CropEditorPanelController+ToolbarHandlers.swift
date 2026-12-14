import Cocoa

// MARK: - Toolbar Handlers

extension CropEditorPanelController {

    func handleStraightenAngleChanged(_ angle: CGFloat) {
        canvasView?.flushPendingScroll()
        let clamped = CropGeometry.clampStraightenAngle(angle)
        let currentMode = toolbarView?.currentStraightenMode ?? .straighten
        var updated: CropRect
        switch currentMode {
        case .straighten:
            updated = currentCropRect.with(straightenAngle: clamped)
        case .verticalPerspective:
            updated = currentCropRect.with(verticalPerspective: clamped)
        case .horizontalPerspective:
            updated = currentCropRect.with(horizontalPerspective: clamped)
        }
        currentCropRect = updated
        // 幾何座標やズームを壊さず角度のみ同期する（自由パン位置を維持しつつ二重ズームを防ぐ）
        canvasView?.updateCorrectionAngles(
            straighten: updated.straightenAngle,
            verticalPerspective: updated.verticalPerspective,
            horizontalPerspective: updated.horizontalPerspective
        )
        // スライダー操作中は毎フレーム再描画されるため、キャンバスの描画品質を下げる（終了時に高品質で描き直す）
        canvasView?.isExternallyAdjusting = toolbarView?.isStraightenSliderInteracting ?? false
        updateRevertButtonVisibility()
    }

    /// 表示上で時計回り（右）に 90° 回転する
    func handleRotate90() {
        var updated = CropGeometry.cropRectAfterQuarterTurn(cropRect: currentCropRect, turns: 1)
        updated = applyCurrentAspectRatioConstraint(to: updated)
        currentCropRect = updated
        // 位置・サイズが変わるため cropRect だけでなくズーム/オフセットも作り直す
        // （古いオフセットのまま確定すると半分透明な画像が出力される）
        canvasView?.initializeFromCropRect(currentCropRect)
        // 回転でパース補正の縦横が入れ替わるため、ツールバーの表示も同期する
        syncToolbarState(to: currentCropRect)
    }

    func handleAspectRatioSelected(_ preset: AspectRatioPreset) {
        commitPendingInteractions()
        let imageSize = effectiveImageSize(for: currentCropRect)
        if let ratio = preset.ratio(forImageSize: imageSize) {
            let base = CropGeometry.cropRectForAspectRatio(
                ratio: ratio, within: imageSize
            )
            currentCropRect = currentCropRect.with(
                x: base.x, y: base.y,
                width: base.width, height: base.height,
                aspectRatioPreset: .some(preset.rawValue)
            )
        } else {
            // フリー: CropRect.full と揃えて nil に統一し、不要な「変更あり」誤判定を防ぐ
            currentCropRect = currentCropRect.with(aspectRatioPreset: .some(nil))
        }
        canvasView?.initializeFromCropRect(currentCropRect)
        toolbarView?.updateAspectRatioSelection(preset)
        toolbarView?.updateShapeAspectOrientation(currentAspectOrientation(currentCropRect))
        recordCurrentState()
        updateRevertButtonVisibility()
    }
}

// MARK: - Aspect Ratio Helpers

extension CropEditorPanelController {

    /// CropRect の 90° 回転を反映した表示上の画像サイズ（画像がない場合は 1:1）
    func effectiveImageSize(for cropRect: CropRect) -> CGSize {
        guard let size = originalImage?.size, size.width > 0, size.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        return CropGeometry.effectiveSize(size, quarterTurns: cropRect.quarterTurns)
    }

    /// 現在設定されているアスペクト比制約を再適用する
    func applyCurrentAspectRatioConstraint(to rect: CropRect) -> CropRect {
        let imageSize = effectiveImageSize(for: rect)
        guard let preset = AspectRatioPreset.from(presetName: rect.aspectRatioPreset),
              let ratio = preset.ratio(forImageSize: imageSize) else {
            return rect
        }
        let constrained = CropGeometry.constrainCropRect(
            rect, toAspectRatio: ratio, within: imageSize
        )
        return rect.with(
            x: constrained.x, y: constrained.y,
            width: constrained.width, height: constrained.height
        )
    }
}
