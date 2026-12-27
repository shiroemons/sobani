import AppKit
import QuartzCore

extension AppDelegate {
    @objc func refreshImageSets() {
        let now = Date()
        for window in zOrderedWindows where window.playback != nil {
            window.refreshSet(at: now)
        }
    }

    func addSetWindow(_ set: ImageSet) {
        guard let item = set.selection(at: Date()),
              let image = SetImageRenderer.render(item, canvas: set.canvas, images: imageManager, limit: 1600) else {
            ImageFileDialog.showLoadFailedAlert(fileNames: [set.name], using: presentAlert)
            return
        }
        let window = makeImageWindow(image: image, displayName: item.file, windowId: issueWindowId(), in: imageManager)
        window.playback = SetPlayback(setID: set.id)
        window.displayedPicture = item
        window.renderedCanvas = set.canvas
        let frame = window.imageFrameInScreen
        window.placeImage(center: CGPoint(x: frame.midX, y: frame.midY), size: set.canvas)
        window.refreshSet(at: Date(), animated: false)
        addImageWindows([window])
    }

    @objc func addSetFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let set = imageManager.sets[id] else { return }
        addSetWindow(set)
    }
}

extension ImageWindow {
    var currentSet: ImageSet? { imageManager.sets[playback?.setID] }

    func leaveSet() {
        setTimer?.invalidate()
        setTimer = nil
        playback = nil
        displayedPicture = nil
        manualSlot = nil
        renderedCanvas = nil
    }

    func configureSet(_ configuration: SetPlayback) {
        guard imageManager.sets[configuration.setID] != nil else { return }
        if !keepsManualPicture(configuration) { manualSlot = nil }
        playback = configuration
        refreshSet(at: Date())
        notifyStateDidChange(.image)
    }

    func pendingSetSettings(_ draft: SetPlayback) -> SetPlayback? {
        guard let playback, playback.setID == draft.setID else { return nil }
        // 編集中のホットキー操作による一時停止を、開いた時点の状態に巻き戻さない。
        var updated = draft
        updated.paused = playback.paused
        return updated
    }

    func setForecast(in set: ImageSet, at date: Date, settings: SetPlayback) -> SetForecast? {
        guard set.id == settings.setID, let updated = pendingSetSettings(settings) else { return nil }
        let plan = updated.customSchedule ?? set.schedule
        let manual = keepsManualPicture(updated) && manualSlot == plan.slot(at: date)
        return SetForecast(set: set, at: date, playback: updated, manualPicture: manual ? displayedPicture : nil)
    }

    private func keepsManualPicture(_ settings: SetPlayback) -> Bool {
        // 演出の変更だけなら「次の画像」で選んだ画像を予定の境界まで維持する。
        guard manualSlot != nil, var current = playback else { return false }
        current.transition = settings.transition
        return current == settings
    }

    @objc func selectSet(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, imageManager.sets[id] != nil else { return }
        configureSet(SetPlayback(setID: id))
    }

    @objc func editSet() {
        guard let playback else { return }
        (delegate as? AppDelegate)?.showSetEditor(playback.setID, picture: displayedPicture?.id)
    }

    @objc func editSetWindow() {
        guard let playback else { return }
        (delegate as? AppDelegate)?.showSetEditor(playback.setID, picture: displayedPicture?.id, settingsFor: windowId)
    }

    @objc func toggleSetPause() {
        guard var options = playback else { return }
        options.paused = options.paused == nil ? displayedPicture?.id : nil
        configureSet(options)
    }

    @objc func nextPicture() { stepPicture(1) }
    @objc func previousPicture() { stepPicture(-1) }

    func stepPicture(_ direction: Int, at date: Date = Date()) {
        guard let set = currentSet, let playback else { return }
        let choices = set.active
        guard let index = choices.firstIndex(where: { $0.id == displayedPicture?.id }) else { return }
        let next = choices[(index + choices.count + direction) % choices.count]
        if playback.paused != nil {
            self.playback?.paused = next.id
        } else {
            manualSlot = (playback.customSchedule ?? set.schedule).slot(at: date)
        }
        showPicture(next, in: set, animated: true)
    }

    func refreshSet(at date: Date, animated: Bool = true) {
        setTimer?.invalidate()
        setTimer = nil
        guard var options = playback else { return }
        guard let set = currentSet else {
            leaveSet()
            resetToDefault()
            return
        }
        if let paused = options.paused, !set.active.contains(where: { $0.id == paused }) {
            options.paused = nil
            playback = options
        }
        let plan = options.customSchedule ?? set.schedule
        if options.paused == nil, let next = plan.nextChange(after: date) {
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSet(at: Date()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            setTimer = timer
        }
        if manualSlot == plan.slot(at: date), let item = set.active.first(where: { $0.id == displayedPicture?.id }) {
            showPicture(item, in: set, animated: animated)
            return
        }
        manualSlot = nil
        if let item = set.selection(at: date, playback: options), showPicture(item, in: set, animated: animated) { return }
        for other in set.active where showPicture(other, in: set, animated: animated) { return }
        if let image = imageManager.defaultImage() {
            displayedPicture = nil
            renderedCanvas = nil
            displayName = AppConstants.defaultImageName
            applyImage(image)
        }
    }

    @discardableResult
    private func showPicture(_ item: SetPicture, in set: ImageSet, animated: Bool) -> Bool {
        guard item != displayedPicture || set.canvas != renderedCanvas else { return true }
        let limit = max(1200, max(imageView.frame.width, imageView.frame.height) * 2)
        guard let image = SetImageRenderer.render(item, canvas: set.canvas, images: imageManager, limit: limit) else { return false }
        if animated { animatePicture(playback?.transition ?? set.transition) }
        displayName = item.file
        displayedPicture = item
        renderedCanvas = set.canvas
        applyImage(image)
        return true
    }

    func animatePicture(_ transition: SetTransition, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        guard transition.style != .instant, transition.duration > 0, !reduceMotion else { return }
        let effect = CATransition()
        effect.duration = min(5, transition.duration)
        effect.type = transition.style == .slide ? .push : .fade
        effect.subtype = .fromRight
        if transition.style == .fade {
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [1, 0, 1]
            opacity.duration = effect.duration
            window.contentView?.layer?.add(opacity, forKey: "setOpacity")
            effect.timingFunction = CAMediaTimingFunction(controlPoints: 0.95, 0, 0.05, 1)
        }
        imageView.layer?.add(effect, forKey: kCATransition)
    }
}

extension NSMenu {
    @MainActor func appendSets(from app: AppDelegate?, replacing window: ImageWindow? = nil) {
        guard let app else { return }
        let sets = app.imageManager.sets.collections
        guard !sets.isEmpty else { return }
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let parent = addItem(withTitle: "画像セット", action: nil, keyEquivalent: "")
        parent.image = SFSymbolUtils.icon("photo.stack.fill")
        parent.submenu = submenu
        for set in sets {
            let action = window == nil ? #selector(AppDelegate.addSetFromMenu(_:)) : #selector(ImageWindow.selectSet(_:))
            let item = submenu.addItem(withTitle: set.name, action: action, keyEquivalent: "")
            item.target = (window as AnyObject?) ?? app
            item.representedObject = set.id
            item.state = window?.playback?.setID == set.id ? .on : .off
            item.isEnabled = !set.active.isEmpty
        }
    }

    @MainActor func appendPlaybackActions(for window: ImageWindow) {
        guard let playback = window.playback else { return }
        addItem(.separator())
        let pause = playback.paused == nil ? "この画像で一時停止" : "自動切り替えを再開"
        for (label, action, icon) in [
            ("前の画像", #selector(ImageWindow.previousPicture), "backward.end"),
            ("次の画像", #selector(ImageWindow.nextPicture), "forward.end"),
            (pause, #selector(ImageWindow.toggleSetPause), playback.paused == nil ? "pause" : "play"),
            ("このウィンドウの個別設定…", #selector(ImageWindow.editSetWindow), "macwindow"),
            ("この画像だけ調整…", #selector(ImageWindow.editSet), "slider.horizontal.3")
        ] {
            let item = addItem(withTitle: label, action: action, keyEquivalent: "")
            item.target = window
            item.image = SFSymbolUtils.icon(icon)
            let editing = action == #selector(ImageWindow.editSet) || action == #selector(ImageWindow.editSetWindow)
            item.isEnabled = window.displayedPicture != nil || editing
        }
    }
}
