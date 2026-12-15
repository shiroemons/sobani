import AppKit
import Observation

@MainActor @Observable
final class LayoutPresetBrowser {
    enum Toast: Equatable {
        case deleted(LayoutPreset)
        case success(String)
    }

    private(set) var toast: Toast?
    private let toastDebouncer: Debouncer
    private(set) var presets: [LayoutPreset] = []
    private(set) var selected: LayoutPreset?
    private(set) var selectedIndex: Int?
    private(set) var previews: [CroppedImageHelper.Preview] = []
    private(set) var states: [WindowState] = []
    private var screens: [ScreenInfo] = []
    private let images: ImageManager

    init(images: ImageManager = .shared, toastDebouncer: Debouncer = Debouncer(delay: AppConstants.layoutUndoTimeoutSeconds)) {
        self.images = images
        self.toastDebouncer = toastDebouncer
    }

    isolated deinit {
        toastDebouncer.cancel()
    }

    // タブを離れても削除の取り消し期限は延長も短縮もしない。
    func showToast(_ toast: Toast) {
        self.toast = toast
        toastDebouncer.schedule { [weak self] in self?.toast = nil }
    }

    func dismissToast() {
        toastDebouncer.cancel()
        toast = nil
    }

    func reload(_ updated: [LayoutPreset]) {
        if updated != presets {
            let latest = selected?.selectionAfterReload(from: presets, to: updated)
            presets = updated
            select(latest)
        } else if let selected, previews.isEmpty {
            select(selected)
        }
    }

    func select(_ preset: LayoutPreset?) {
        let sameWindows = selected?.id == preset?.id && selected?.states == preset?.states
        if !sameWindows {
            selectedIndex = preset.flatMap { updated in
                guard let selected, selected.id == updated.id, let selectedIndex else { return nil }
                let id = selected.state(atFrontIndex: selectedIndex).windowId
                // 旧形式の窓や重複 ID は、並び替え後に同じ窓だと特定できない。
                guard id > 0, selected.uniqueFrontIndex(of: id) != nil else { return nil }
                return updated.uniqueFrontIndex(of: id)
            }
        }
        selected = preset
        guard let preset else {
            releasePreviews()
            return
        }
        guard !sameWindows || previews.isEmpty else { return }
        previews = CroppedImageHelper.previews(
            for: preset.frontToBackStates, selectedIndex: selectedIndex, in: images
        )
        updateScreens(ScreenInfo.current())
    }

    func openPreset(_ row: LayoutPreset) {
        // クリック直前に一覧が更新された場合も、同名で作り直されたプリセットは開かない。
        guard let current = presets.first(where: { $0.id == row.id && $0.name == row.name }) else { return }
        select(current)
    }

    func releasePreviews() {
        previews = []
        states = []
        screens = []
    }

    func selectWindow(_ index: Int?) {
        guard !states.isEmpty, index != selectedIndex else { return }
        if let index, !states.indices.contains(index) { return }
        let previous = selectedIndex
        selectedIndex = index
        refresh(.selection(previous: previous))
    }

    func updateScreens(_ screens: [ScreenInfo]) {
        guard let selected else { return }
        self.screens = screens
        states = previews.indices.map { resolvedState(in: selected, at: $0) }
    }

    private func resolvedState(in preset: LayoutPreset, at index: Int) -> WindowState {
        preset.state(atFrontIndex: index)
            .forDisplayedImage(named: previews[index].displayName)
            .resolvedForRestore(on: screens).state
    }

    func refresh(_ change: CroppedImageHelper.PreviewChange) {
        guard let selected else { return }
        let changed = CroppedImageHelper.updatePreviews(
            &previews, for: selected, selectedIndex: selectedIndex, change: change, in: images
        )
        for index in changed {
            states[index] = resolvedState(in: selected, at: index)
        }
    }
}

private extension LayoutPreset {
    func uniqueFrontIndex(of windowId: Int) -> Int? {
        var match: Int?
        for (index, state) in frontToBackStates.enumerated() where state.windowId == windowId {
            guard match == nil else { return nil }
            match = index
        }
        return match
    }
}
