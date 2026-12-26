import Foundation

struct ImageSet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var items: [SetPicture] = []
    var schedule = ImageSchedule()
    var transition = SetTransition()
    var canvas = CGSize(width: 400, height: 400)

    var active: [SetPicture] { items.filter(\.enabled) }

    var isValid: Bool {
        let dimensions = [canvas.width, canvas.height]
        return dimensions.allSatisfy { (100...6000).contains($0) }
            && Set(items.map(\.id)).count == items.count
            && items.allSatisfy(\.isValid) && schedule.isValid
            && (0...5).contains(transition.duration)
    }

    func selection(at date: Date, playback: SetPlayback? = nil) -> SetPicture? {
        let choices = active
        if let locked = playback?.paused, let picture = choices.first(where: { $0.id == locked }) {
            return picture
        }
        let plan = playback?.customSchedule ?? schedule
        let slot = plan.slot(at: date)
        let pool = choices.filter { slot.selection.includes($0.id) }
        return slot.picture(in: pool.isEmpty ? choices : pool, seed: playback?.independentSeed ?? 0)
    }

    mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        schedule.remove(ids)
    }
}

struct SetPicture: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var file: String
    var name = ""
    var note = ""
    var enabled = true
    var adjustment = PictureAdjustment()

    var title: String { name.isEmpty ? file : name }
    var isValid: Bool {
        !file.isEmpty && !file.contains("/") && !file.contains("\0")
            && ImageManager.isSupportedExtension(String(PathSanitizer.splitExtension(file).ext.dropFirst()))
            && adjustment.isValid
    }
}

struct PictureAdjustment: Codable, Equatable, Sendable {
    // 枠の大きさが違うウィンドウでも、中心からの距離とフィット時の倍率を共通にする。
    var offset = CGPoint.zero
    var scale: CGFloat = 1
    var angle: CGFloat = 0
    var flipped = false
    var opacity: CGFloat = 1
    var crop = CropRect.full

    var isValid: Bool {
        abs(offset.x) <= 20 && abs(offset.y) <= 20 && (0.01...40).contains(scale)
            && abs(angle) <= 360 && (0.01...1).contains(opacity)
    }

    func frame(for image: CGSize, in canvas: CGSize) -> CGRect {
        let fit = min(canvas.width / max(1, image.width), canvas.height / max(1, image.height))
        let size = CGSize(width: image.width * fit * scale, height: image.height * fit * scale)
        return CGRect(
            x: canvas.width * (0.5 + offset.x) - size.width / 2,
            y: canvas.height * (0.5 + offset.y) - size.height / 2,
            width: size.width, height: size.height
        )
    }
}

struct SetTransition: Codable, Equatable, Sendable {
    enum Style: String, Codable, CaseIterable {
        case instant = "即時"
        case dissolve = "クロスフェード"
        case fade = "フェードアウト・イン"
        case slide = "スライド"
    }

    var style = Style.dissolve
    var duration = 0.5
}

struct SetPlayback: Codable, Equatable, Sendable {
    var setID: UUID
    var paused: UUID?
    var independentSeed: UInt64?
    var customSchedule: ImageSchedule?
    var transition: SetTransition?
}
