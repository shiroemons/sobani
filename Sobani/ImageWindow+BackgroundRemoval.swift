import Cocoa
import os.log

// MARK: - ImageWindow + Background Removal

extension ImageWindow {
    private static let backgroundRemovalLogger = Logger(category: "BackgroundRemoval")

    @objc func removeBackground() {
        // メニューを開いたまま画像が差し替わると、表示時の有効状態は古くなる。
        guard isRemoveBackgroundAvailable else { return }
        removeBackground(completion: nil)
    }

    func removeBackground(
        using processor: BackgroundRemovalManager = .shared,
        completion: (@MainActor @Sendable () -> Void)?
    ) {
        guard !isRemovingBackground, !isEditingCrop else { return }
        // クロップ済みの表示画像ではなく元画像を処理する（クロップは結果に再適用する）
        guard let sourceImage = imageView.sourceImage else { return }
        let token = UUID()
        backgroundRemovalToken = token
        showSpinner()
        backgroundRemovalRequest = processor.removeBackground(from: sourceImage) { [weak self, weak sourceImage] result in
            defer { completion?() }
            guard let self, self.backgroundRemovalToken == token else { return }
            self.backgroundRemovalRequest = nil
            self.hideSpinner()
            self.isRemovingBackground = false
            guard self.backgroundRemovalToken == token else { return }
            guard let sourceImage, self.imageView.sourceImage === sourceImage else {
                Self.backgroundRemovalLogger.notice("Discarded stale background removal result")
                return
            }
            switch result {
            case .success(let removal):
                self.applyBackgroundRemovedImage(removal)
            case .failure(.cancelled):
                break
            case .failure(let error):
                self.showBackgroundRemovalError(error.localizedDescription)
            }
        }
        // 状態通知の購読側でもキャンセルできるよう、先にリクエストを保持する。
        isRemovingBackground = true
    }

    func cancelPendingBackgroundRemoval() {
        guard isRemovingBackground else { return }
        backgroundRemovalToken = UUID()
        backgroundRemovalRequest?.cancel()
        backgroundRemovalRequest = nil
        hideSpinner()
        isRemovingBackground = false
    }

    /// 背景除去済みの画像を登録し、クロップを保ったまま元画像として差し替える。
    ///
    /// PNG へのエンコードは処理キューで済んでいるため、ここではファイルの書き込みと画像の差し替えだけを行う。
    private func applyBackgroundRemovedImage(_ removal: BackgroundRemovalResult) {
        // URL(fileURLWithPath:) は相対名をカレントディレクトリ基準で解決するため、文字列だけで分割する
        let baseName = PathSanitizer.splitExtension(PathSanitizer.lastPathComponent(of: displayName)).base
        // 同名ファイルがあると自動リネームされるため、戻り値の名前を使う
        guard let savedName = imageManager.registerPNGData(
            removal.pngData, name: "\(baseName)_nobg.png", original: removal.image
        ) else {
            Self.backgroundRemovalLogger.error("Failed to register background-removed image")
            showBackgroundRemovalError(L("background_removal.error.save_failed"))
            return
        }
        guard imageView.setOriginalImage(removal.image) else {
            if !imageManager.removeRegisteredImage(named: savedName) {
                Self.backgroundRemovalLogger.error("Failed to roll back background removal registration")
            }
            showBackgroundRemovalError(L("crop.apply_failed"))
            return
        }
        displayName = savedName
        notifyStateDidChange(.image)
    }

    private func showBackgroundRemovalError(_ message: String) {
        let alert = AlertFactory.make(
            style: .warning,
            messageText: L("background_removal.error.title"),
            informativeText: message
        )
        _ = (delegate?.presentAlert ?? AlertFactory.present)(alert)
    }

    private func showSpinner() {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.sizeToFit()
        if let contentView = window.contentView {
            spinner.frame.origin = NSPoint(
                x: (contentView.bounds.width - spinner.frame.width) / 2,
                y: (contentView.bounds.height - spinner.frame.height) / 2
            )
            spinner.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            contentView.addSubview(spinner)
            spinner.startAnimation(nil)
        }
        spinnerOverlay = spinner
    }

    private func hideSpinner() {
        spinnerOverlay?.stopAnimation(nil)
        spinnerOverlay?.removeFromSuperview()
        spinnerOverlay = nil
    }
}
