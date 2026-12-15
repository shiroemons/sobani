import Cocoa

// MARK: - Image Window Creation

extension AppDelegate {

    /// 1 回の復元中は、欠損時の代替画像も含めて同じ名前を一度だけ解決する。
    func createImageWindows(from states: [WindowState], in manager: ImageManager = .shared) -> [ImageWindow] {
        var sources: [String: (image: NSImage, displayName: String)] = [:]
        return states.map { state in
            let name = state.imageName
            let resolved = sources[name] ?? Self.resolvedImage(named: name, in: manager)
            sources[name] = resolved
            return makeImageWindow(image: resolved.image, displayName: resolved.displayName, windowId: state.windowId, in: manager)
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
    func makeImageWindow(image: NSImage, displayName: String, windowId: Int, in manager: ImageManager = .shared) -> ImageWindow {
        let imageWindow = ImageWindow(image: image, imageManager: manager)
        imageWindow.delegate = self
        imageWindow.displayName = displayName
        imageWindow.windowId = windowId
        return imageWindow
    }
}

struct WindowIDAllocator {
    private static let maximum = Int(Int32.max)
    private var lastID = 0
    private var reserved: Set<Int> = []

    /// 後続の有効な ID を先取りしないよう、旧形式や重複の補正は全件の確認後に行う。
    mutating func restore(_ states: inout [WindowState]) {
        var used: Set<Int> = []
        var missing: [Int] = []
        for index in states.indices {
            let id = states[index].windowId
            if !(1...Self.maximum).contains(id) || !used.insert(id).inserted {
                missing.append(index)
            }
        }
        reserved = []
        lastID = used.max() ?? 0
        for index in missing {
            states[index].windowId = issue(reservingOnWrap: used)
        }
    }

    /// 通常は連番で発行し、上限を越えて先頭に戻るときだけ使用中の ID を収集する。
    mutating func issue(reservingOnWrap used: @autoclosure () -> Set<Int>) -> Int {
        repeat {
            if lastID == Self.maximum {
                reserved = used()
                lastID = 0
            }
            lastID += 1
        } while reserved.contains(lastID)
        return lastID
    }
}
