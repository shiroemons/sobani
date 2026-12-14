import Cocoa

// MARK: - Testable Static Methods

extension AppDelegate {

    /// 1 回の復元中は、欠損時の代替画像も含めて同じ名前を一度だけ解決する。
    func createImageWindows(from states: [WindowState], in manager: ImageManager = .shared) -> [ImageWindow] {
        var sources: [String: (image: NSImage, displayName: String)] = [:]
        return states.map { state in
            let name = state.imageName
            let resolved = sources[name] ?? Self.resolvedImage(named: name, in: manager)
            sources[name] = resolved
            return makeImageWindow(image: resolved.image, displayName: resolved.displayName, windowId: state.windowId)
        }
    }

    /// ウィンドウに表示する画像と表示名を画像名から決める。
    ///
    /// 登録画像は `ImageManager` のキャッシュから読む（NSImage は変更しないためウィンドウ間で共有してよい）。
    /// 読み込めない名前はデフォルト画像にし、表示名もデフォルトに戻す（存在しない名前を保存させないため）。
    static func resolvedImage(
        named imageName: String,
        in imageManager: ImageManager = .shared
    ) -> (image: NSImage, displayName: String) {
        if imageName != AppConstants.defaultImageName, let registered = imageManager.registeredImage(named: imageName) {
            return registered
        }
        return (imageManager.defaultImage() ?? NSImage(), AppConstants.defaultImageName)
    }

    /// ImageWindow を生成し、delegate・表示名・ウィンドウ ID を設定して返す。
    /// `zOrderedWindows` への追加は呼び出し側で行うこと。
    func makeImageWindow(image: NSImage, displayName: String, windowId: Int) -> ImageWindow {
        let imageWindow = ImageWindow(image: image)
        imageWindow.delegate = self
        imageWindow.displayName = displayName
        imageWindow.windowId = windowId
        return imageWindow
    }

    /// 新しいウィンドウ ID を払い出す
    func issueWindowId() -> Int {
        let issued = nextWindowId
        if issued == Int(Int32.max) {
            reservedWindowIds = Set(zOrderedWindows.map(\.windowId))
        }
        nextWindowId = Self.nextAvailableId(after: issued, excluding: reservedWindowIds)
        return issued
    }

    private nonisolated static func nextAvailableId(after previous: Int, excluding reserved: Set<Int>) -> Int {
        var candidate = previous
        repeat {
            candidate = candidate == Int(Int32.max) ? 1 : candidate + 1
        } while reserved.contains(candidate)
        return candidate
    }

    /// 旧形式・重複・不正な ID を置き換える。通常の ID は先に出現したものを維持する。
    /// - Parameters:
    ///   - existingIds: 現在のウィンドウID配列（インデックス順）
    ///   - legacyId: 移行対象のレガシーID値（通常は0）
    /// - Returns: assignments: レガシーIDを持つ要素の(インデックス, 新ID)タプル配列、nextId: 次に使用すべきID
    nonisolated static func migrateWindowIds(
        existingIds: [Int],
        legacyId: Int
    ) -> (assignments: [(oldIndex: Int, newId: Int)], nextId: Int) {
        // 壊れた保存値でも次の ID を安全に払い出せるだけの余地を確保する。
        let validIDs = 1...Int(Int32.max)
        let reserved = Set(existingIds.filter { validIDs.contains($0) && $0 != legacyId })
        var currentId = nextAvailableId(after: reserved.max() ?? 0, excluding: reserved)
        var assignments: [(oldIndex: Int, newId: Int)] = []
        var seen: Set<Int> = []

        for (index, windowId) in existingIds.enumerated() {
            if windowId != legacyId, validIDs.contains(windowId), seen.insert(windowId).inserted { continue }
            assignments.append((oldIndex: index, newId: currentId))
            currentId = nextAvailableId(after: currentId, excluding: reserved)
        }

        return (assignments, currentId)
    }
}
