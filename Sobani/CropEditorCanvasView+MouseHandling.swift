import Cocoa

// MARK: - Mouse Events & Resize

extension CropEditorCanvasView {

    override func mouseDown(with event: NSEvent) {
        guard dragState.isIdle else { return }
        onInteractionBegan?()
        // 直前のスクロールズームを先に履歴へ確定させ、操作順を保つ
        scrollEndDebouncer.flush()

        let point = convert(event.locationInWindow, from: nil)
        let frame = calculateCropFrameRect()
        guard !frame.isEmpty else { return }
        let target = hitTestDragTarget(point: point, cropFrame: frame)
        dragStartPoint = point
        if target.isMovingImage {
            dragStartImageOffset = imageOffset
            dragState = target
            return
        }

        // ハンドル操作はズーム 1 の cropRect を基準に計算するため、パン・ズームを先に取り込む
        // （取り込まないとズームが二重に掛かったり、パン前の位置からリサイズが始まったりする）
        commitViewTransformToCropRect()
        dragState = target
        dragStartCropRect = cropRect
        dragStartCropFrame = calculateCropFrameRect()
        if case .resizingHandle = target {
            dragStartImageDrawRect = calculateImageDrawRect(cropFrame: dragStartCropFrame)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        switch dragState {
        case .idle:
            break
        case .movingImage:
            let deltaX = point.x - dragStartPoint.x
            let deltaY = point.y - dragStartPoint.y
            imageOffset = CGPoint(
                x: dragStartImageOffset.x + deltaX,
                y: dragStartImageOffset.y + deltaY
            )
            // パンクランプなし: 画像を自由に配置可能
            needsDisplay = true
        case .resizingHandle(let position):
            guard dragStartCropFrame.width > 0, dragStartCropFrame.height > 0 else { return }
            handleResize(position: position, currentPoint: point)
        case .adjustingCornerRadius(let corner):
            handleCornerRadiusDrag(corner: corner, currentPoint: point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let endedState = dragState
        activeDragCropFrame = nil
        dragState = .idle
        switch endedState {
        case .idle:
            return
        case .movingImage:
            // パン結果を cropRect に取り込み、履歴と「戻す」ボタンに反映させる
            commitViewTransformToCropRect()
            onCropRectChanged?(cropRect)
        case .resizingHandle:
            recalculateImageOffset()
        case .adjustingCornerRadius:
            break
        }
        needsDisplay = true
        onDragEnded?()
    }

    override func scrollWheel(with event: NSEvent) {
        guard case .idle = dragState else { return }
        let lines = event.verticalScrollLines
        guard lines.isFinite else { return }
        let oldZoom = imageZoom
        let range = CropGeometry.zoomRange(for: cropRect, maximum: Self.maxZoom, sourcePixels: sourcePixels)
        let scaledZoom = oldZoom * exp(lines * Self.zoomSensitivity)
        let newZoom = min(max(scaledZoom, range.lowerBound), range.upperBound)
        guard abs(newZoom - oldZoom) >= AppConstants.normalizedTolerance else { return }
        onInteractionBegan?()

        // クロップ枠の中心を基準に拡大縮小する（画像中心はクロップ枠中心 + オフセット）
        let factor = newZoom / oldZoom
        imageOffset = CGPoint(x: imageOffset.x * factor, y: imageOffset.y * factor)
        imageZoom = newZoom
        // パンクランプなし: 画像を自由に配置可能
        needsDisplay = true
        onCropRectChanged?(computeFinalCropRect())
        scrollEndDebouncer.schedule { [weak self] in
            // スクロール終了時にズームを cropRect へ確定し、高品質で描き直す
            self?.commitViewTransformToCropRect()
            self?.needsDisplay = true
            self?.onDragEnded?()
        }
    }

    // MARK: - Hit Testing

    /// クリック位置から開始するドラッグ操作を決める
    func hitTestDragTarget(point: NSPoint, cropFrame: NSRect) -> DragState {
        let handleHit = nearestHandle(in: HandlePosition.allCases, to: point) {
            handleCornerPoint(for: $0, cropFrame: cropFrame)
        }
        let corners = cropShape == .roundedRectangle ? CropGeometry.Corner.allCases : []
        let cornerHit = nearestHandle(in: corners, to: point) { corner in
            CropGeometry.cornerRadiusHandlePosition(
                corner: corner, cropFrame: cropFrame, normalizedRadius: cornerRadii.radius(for: corner)
            )
        }

        switch (handleHit, cornerHit) {
        case let (handleHit?, cornerHit?):
            let prefersRadius = CropGeometry.prefersCornerRadiusHandle(
                radiusHandleDistance: cornerHit.distance,
                resizeHandleDistance: handleHit.distance,
                isInsideCropFrame: cropFrame.contains(point)
            )
            return prefersRadius
                ? .adjustingCornerRadius(cornerHit.handle) : .resizingHandle(handleHit.handle)
        case let (handleHit?, nil):
            return .resizingHandle(handleHit.handle)
        case let (nil, cornerHit?):
            return .adjustingCornerRadius(cornerHit.handle)
        case (nil, nil):
            return .movingImage
        }
    }

    private func nearestHandle<Handle>(
        in handles: [Handle], to point: NSPoint, center: (Handle) -> NSPoint
    ) -> (handle: Handle, distance: CGFloat)? {
        var nearest: (handle: Handle, distance: CGFloat)?
        for handle in handles {
            let position = center(handle)
            let distance = hypot(point.x - position.x, point.y - position.y)
            guard distance <= AppConstants.cornerRadiusHandleHitTolerance else { continue }
            if let nearest, nearest.distance <= distance { continue }
            nearest = (handle, distance)
        }
        return nearest
    }

    // MARK: - Aspect Ratio Resolution

    /// アスペクト比プリセットから正規化比率を解決する
    /// - Returns: 正規化されたアスペクト比（ratio / boundsRatio）。フリーの場合はnil
    func resolveLockedAspectRatio() -> CGFloat? {
        guard let preset = AspectRatioPreset.from(presetName: cropRect.aspectRatioPreset),
              let imageRatio = GeometryUtils.aspectRatio(of: effectiveImageSize) else { return nil }
        if preset == .original { return 1 }
        guard let ratio = preset.ratio else { return nil }
        let normalized = ratio / imageRatio
        return normalized.isFinite && normalized > 0 ? normalized : nil
    }

    // MARK: - Handle Resize

    func handleResize(
        position: HandlePosition, currentPoint: NSPoint
    ) {
        let deltaX = currentPoint.x - dragStartPoint.x
        let deltaY = currentPoint.y - dragStartPoint.y
        let imgRect = dragStartImageDrawRect
        let start = dragStartCropRect

        if let normalizedRatio = resolveLockedAspectRatio() {
            // アスペクト比固定リサイズ（正規化座標ベース）
            let sizeDelta = position.sizeDelta(for: CGVector(
                dx: deltaX / dragStartCropFrame.width * start.width,
                dy: deltaY / dragStartCropFrame.height * start.height
            ))

            // 長辺が最小サイズになるまで、短辺も同じ比率で縮められるようにする。
            let minSize = min(start.width, start.height, AppConstants.cropMinProportion * min(normalizedRatio, 1 / normalizedRatio))
            let input = CropGeometry.ConstrainedResizeInput(
                start: start, newWidth: start.width + sizeDelta.width, newHeight: start.height + sizeDelta.height,
                handle: position, normalizedRatio: normalizedRatio, minSize: minSize,
                bounds: normalizedResizeBounds(imageRect: imgRect)
            )
            let result = CropGeometry.constrainedResize(input: input)
            let candidate = cropRect.with(
                x: result.originX, y: result.originY,
                width: result.width, height: result.height
            )
            guard canResize(to: candidate) else { return }
            cropRect = candidate

            // ピクセルベースのcropFrameを計算（リフィット防止）
            activeDragCropFrame = NSRect(
                x: imgRect.minX + cropRect.x * imgRect.width,
                y: imgRect.minY + cropRect.y * imgRect.height,
                width: cropRect.width * imgRect.width,
                height: cropRect.height * imgRect.height
            )
        } else {
            // フリーリサイズ（ピクセルベース、キャンバス内に制限）
            let minSize = CGSize(
                width: Swift.min(AppConstants.cropMinProportion * imgRect.width, dragStartCropFrame.width),
                height: Swift.min(AppConstants.cropMinProportion * imgRect.height, dragStartCropFrame.height)
            )
            let newFrame = CropGeometry.freeResizedFrame(
                start: dragStartCropFrame, handle: position,
                delta: CGVector(dx: deltaX, dy: deltaY), minSize: minSize, limit: bounds
            )
            let normalized = CropGeometry.viewRectToNormalizedCrop(
                cropFrame: newFrame, imageRect: imgRect
            )
            let candidate = cropRect.with(
                x: normalized.x, y: normalized.y,
                width: normalized.width, height: normalized.height
            )
            guard canResize(to: candidate) else { return }
            activeDragCropFrame = newFrame
            cropRect = candidate
        }
        onCropRectChanged?(cropRect)
    }

    private func canResize(to rect: CropRect) -> Bool {
        max(rect.width, rect.height) <= CropRect.maxExtent && CropGeometry.canRender(rect, sourcePixels: sourcePixels)
    }

    /// アスペクト比固定リサイズで使える範囲（正規化座標）。画像内かつキャンバス内に収める
    private func normalizedResizeBounds(imageRect: NSRect) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard imageRect.width > 0, imageRect.height > 0 else { return unit }
        let canvas = CropGeometry.viewRectToNormalizedCrop(cropFrame: bounds, imageRect: imageRect)
        let visible = unit.intersection(
            CGRect(x: canvas.x, y: canvas.y, width: canvas.width, height: canvas.height)
        )
        return visible.isNull ? unit : visible
    }

    // MARK: - Corner Radius Drag

    func handleCornerRadiusDrag(corner: CropGeometry.Corner, currentPoint: NSPoint) {
        let cropFrame = dragStartCropFrame
        // ハンドルの端をつかんでも半径が飛ばないよう、開始時の中心から移動量を測る。
        let center = CropGeometry.cornerRadiusHandlePosition(
            corner: corner, cropFrame: cropFrame,
            normalizedRadius: dragStartCropRect.cornerRadii.radius(for: corner)
        )
        let movedCenter = CGPoint(
            x: center.x + (currentPoint.x - dragStartPoint.x),
            y: center.y + (currentPoint.y - dragStartPoint.y)
        )
        let newRadius = CropGeometry.cornerRadiusFromDrag(
            corner: corner, cropFrame: cropFrame, dragPoint: movedCenter
        )

        let newRadii: CornerRadii
        if cornersLinked {
            newRadii = CornerRadii.uniform(newRadius)
        } else {
            newRadii = cornerRadii.with(corner: corner, radius: newRadius)
        }
        cropRect = cropRect.with(cornerRadii: newRadii)
        onCropRectChanged?(cropRect)
    }
}
