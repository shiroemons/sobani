import Foundation

struct PictureSelection: Codable, Equatable, Sendable {
    enum Order: String, Codable, CaseIterable {
        case fixed = "固定"
        case sequential = "順番"
        case shuffle = "シャッフル"
    }

    var order = Order.sequential
    // 未指定なら後から追加した画像も自動的に含める。
    var ids: Set<UUID> = []
    var seed = UInt64.random(in: 1...UInt64.max)

    func includes(_ id: UUID) -> Bool { ids.isEmpty || ids.contains(id) }

    func candidates(from active: [SetPicture]) -> [SetPicture] {
        // 指定した画像がすべて一時除外中でも、指定は残して有効な画像で再生を続ける。
        guard !ids.isEmpty else { return active }
        let selected = active.filter { ids.contains($0.id) }
        return selected.isEmpty ? active : selected
    }

    mutating func toggle(_ id: UUID) {
        if order == .fixed {
            ids = [id]
        } else if !ids.insert(id).inserted {
            ids.remove(id)
        }
    }
}

struct PictureSlot: Equatable {
    let selection: PictureSelection
    let ordinal: Int
    let rule: UUID?

    func picture(in pictures: [SetPicture], seed: UInt64) -> SetPicture? {
        guard pictures.count > 1, selection.order != .fixed else { return pictures.first }
        let count = pictures.count
        let shifted = ordinal + Int(seed % UInt64(count))
        let index = (shifted % count + count) % count
        if selection.order == .sequential { return pictures[index] }

        // 周回ごとの順序を保存済みシードから再現し、再起動・早送り・別窓の表示を一致させる。
        let cycle = (ordinal - (ordinal % count + count) % count) / count
        var state = selection.seed ^ seed ^ UInt64(bitPattern: Int64(cycle))
        var shuffled = pictures
        for end in stride(from: count - 1, through: 1, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            shuffled.swapAt(end, Int((state >> 16) % UInt64(end + 1)))
        }
        return shuffled[(ordinal % count + count) % count]
    }
}

struct DailySlot: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var minute: Int
    var selection = PictureSelection()
    var title = ""

    static var dayParts: [Self] {
        [Self(minute: 420, title: "朝"), Self(minute: 720, title: "昼"), Self(minute: 1080, title: "夜")]
    }
}

/// 適用するまでは、編集途中の時刻や候補を表示中のウィンドウに反映しない。
struct ScheduleTemplateDraft {
    enum Kind: String, CaseIterable {
        case dayParts = "朝・昼・夜"
        case daily = "日替わり"
        case shuffle = "シャッフル"
        case anniversary = "記念日"
    }

    var kind = Kind.dayParts
    var slots: [DailySlot]
    var minute = 0
    var anniversary: ScheduleException
    let pictures: [SetPicture]
    let playback: SetPlayback?
    private let anchor: ScheduleDay
    private let daily = PictureSelection()

    init(items: [SetPicture], preferred: UUID?, now: Date = Date(), playback: SetPlayback? = nil) {
        let active = items.filter(\.enabled)
        let day = ScheduleDay(date: now)
        anchor = day
        pictures = active
        self.playback = playback
        slots = DailySlot.dayParts
        if !active.isEmpty {
            for index in slots.indices {
                slots[index].selection = .init(order: .fixed, ids: [active[index % active.count].id])
            }
        }
        let chosen = active.first { $0.id == preferred } ?? active.first
        anniversary = ScheduleException(
            title: "記念日", kind: .annual, startDay: day, endDay: day,
            selection: .init(order: .fixed, ids: Set([chosen?.id].compactMap { $0 }))
        )
    }

    var timesAreOrdered: Bool {
        zip(slots, slots.dropFirst()).allSatisfy { $0.minute < $1.minute }
    }

    var canApply: Bool { !pictures.isEmpty && (kind != .dayParts || timesAreOrdered) }

    private var dailySelection: PictureSelection {
        var selection = daily
        selection.order = kind == .shuffle ? .shuffle : .sequential
        return selection
    }

    var firstPictures: [SetPicture] {
        (0..<min(3, pictures.count)).compactMap { index in
            PictureSlot(selection: dailySelection, ordinal: index, rule: nil).picture(in: pictures, seed: playback?.independentSeed ?? 0)
        }
    }

    func applying(to original: ImageSchedule) -> ImageSchedule {
        guard canApply else { return original }
        var updated = original
        switch kind {
        case .dayParts:
            updated.mode = .times
            updated.times = slots
        case .daily, .shuffle:
            updated.mode = .daily
            updated.anchor = anchor
            updated.minute = minute
            updated.selection = dailySelection
        case .anniversary:
            var rule = anniversary
            if rule.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { rule.title = "記念日" }
            updated.exceptions.insert(rule, at: 0)
        }
        return updated
    }
}

struct ScheduleException: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case period = "日付・期間"
        case annual = "毎年"
        case weekly = "曜日"
    }

    var id = UUID()
    var title = ""
    var enabled = true
    var kind = Kind.weekly
    var weekdays: Set<Int> = [1, 7]
    var startDay = ScheduleDay(date: Date()) {
        didSet { updateEndDay(previousStart: oldValue) }
    }
    var endDay = ScheduleDay(date: Date()) {
        didSet {
            if kind == .period, endDay.key < startDay.key { endDay = startDay }
        }
    }
    var start = 0
    var end = 1440
    var selection = PictureSelection(order: .fixed)

    var displayTitle: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? kind.rawValue : name
    }

    var allDay: Bool {
        get { start == 0 && end == 1440 }
        set {
            start = newValue ? 0 : 540
            end = newValue ? 1440 : 1080
        }
    }

    private mutating func updateEndDay(previousStart: ScheduleDay) {
        if previousStart == endDay || (kind == .period && endDay.key < startDay.key) {
            endDay = startDay
        }
    }

    var isValid: Bool {
        (0..<1440).contains(start) && (0...1440).contains(end) && startDay.isValid && endDay.isValid
            && weekdays.isSubset(of: Set(1...7))
            && (kind != .period || startDay.key <= endDay.key)
    }

    func occurrence(on day: ScheduleDay, minute: Int, weekday: Int) -> Int? {
        if kind != .weekly, startDay == endDay, end <= start {
            let late = minute >= start
            guard late || minute < end else { return nil }
            let origin = late ? day : ScheduleDay(date: day.date.addingTimeInterval(-1))
            if kind == .period { return origin == startDay ? 0 : nil }
            return origin.monthDay == startDay.monthDay ? origin.year - startDay.year : nil
        }
        return regularOccurrence(on: day, minute: minute, weekday: weekday)
    }

    private func regularOccurrence(on day: ScheduleDay, minute: Int, weekday: Int) -> Int? {
        switch kind {
        case .weekly:
            let overnight = end <= start && minute < end
            let target = overnight ? (weekday + 5) % 7 + 1 : weekday
            guard weekdays.contains(target), overnight || (minute >= start && (end <= start || minute < end)) else {
                return nil
            }
            let weeks = (day.number - (overnight ? 1 : 0) - target + 1) / 7
            return weeks * weekdays.count + weekdays.count(where: { $0 < target })
        case .period:
            let point = day.key * 1440 + minute
            guard point >= startDay.key * 1440 + start, point < endDay.key * 1440 + end else { return nil }
            return max(0, day.number - startDay.number - (minute < start ? 1 : 0))
        case .annual:
            let point = day.monthDay * 1440 + minute
            let lower = startDay.monthDay * 1440 + start
            let upper = endDay.monthDay * 1440 + end
            let wraps = upper < lower
            let matches = wraps ? point >= lower || point < upper : point >= lower && point < upper
            guard matches else { return nil }
            let originYear = day.year - (wraps && point < upper ? 1 : 0)
            return originYear - startDay.year
        }
    }
}

/// カレンダー上の日付を保存し、移動先のタイムゾーンでも同じ月日を使う。
struct ScheduleDay: Codable, Equatable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(date: Date) {
        let calendar = Self.calendar
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    static var calendar: Calendar { Calendar(identifier: .gregorian) }

    static func clockTime(_ minute: Int, on day: Date) -> Date {
        guard let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) else { return day }
        return time
    }

    var daysInMonth: Int {
        guard let days = Self.calendar.range(of: .day, in: .month, for: date) else { return 0 }
        return days.count
    }
    var monthDay: Int { month * 100 + day }
    var key: Int { year * 10000 + monthDay }
    var date: Date {
        get {
            guard let value = Self.calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return .distantPast }
            return value
        }
        set { self = Self(date: newValue) }
    }
    var isValid: Bool {
        (1...9999).contains(year) && (1...12).contains(month) && (1...31).contains(day) && Self(date: date) == self
    }
    var number: Int {
        let calendar = Self.calendar
        guard let sunday = calendar.date(from: DateComponents(year: 2000, month: 12, day: 31)),
              let days = calendar.dateComponents([.day], from: sunday, to: date).day else { return 0 }
        return days
    }
}

struct ImageSchedule: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable {
        case daily = "日替わり"
        case times = "時刻指定"
        case interval = "一定間隔"
    }

    var mode = Mode.daily
    var anchor = ScheduleDay(date: Date())
    var minute = 0
    var interval = 120 {
        didSet { interval = min(10080, max(1, interval)) }
    }
    var selection = PictureSelection()
    var times = DailySlot.dayParts
    var exceptions: [ScheduleException] = []

    var usesAnchorDate: Bool {
        // 一定間隔は日をまたぐと切り替え時刻も基準日で変わる。
        if mode == .interval { return true }
        if mode == .times, !times.isEmpty { return times.contains { $0.selection.order != .fixed } }
        return selection.order != .fixed
    }

    mutating func moveException(_ id: UUID, by delta: Int) {
        guard let index = exceptions.firstIndex(where: { $0.id == id }),
              exceptions.indices.contains(index + delta) else { return }
        exceptions.swapAt(index, index + delta)
    }

    mutating func removeException(_ id: UUID) {
        exceptions.removeAll { $0.id == id }
    }

    mutating func removeTime(_ id: UUID) {
        if times.count > 1 { times.removeAll { $0.id == id } }
    }

    mutating func addTime() {
        let current = times.last?.minute ?? minute
        times.append(DailySlot(minute: (current + 60) % 1440))
    }

    var isValid: Bool {
        anchor.isValid && (1...10080).contains(interval) && (0..<1440).contains(minute)
            && times.allSatisfy { (0..<1440).contains($0.minute) }
            && exceptions.allSatisfy(\.isValid)
            && Set(times.map(\.id)).count == times.count && Set(exceptions.map(\.id)).count == exceptions.count
    }

    mutating func remove(_ ids: Set<UUID>) {
        selection.ids.subtract(ids)
        for index in times.indices { times[index].selection.ids.subtract(ids) }
        for index in exceptions.indices { exceptions[index].selection.ids.subtract(ids) }
    }

    func matches(at date: Date) -> [PictureSlot] {
        let calendar = ScheduleDay.calendar
        let day = ScheduleDay(date: date)
        let weekday = calendar.component(.weekday, from: date)
        let minute = Self.minute(of: date)
        return ScheduleException.Kind.allCases.flatMap { kind in
            exceptions.compactMap { rule -> PictureSlot? in
                guard rule.enabled, rule.kind == kind,
                      let ordinal = rule.occurrence(on: day, minute: minute, weekday: weekday) else { return nil }
                return PictureSlot(selection: rule.selection, ordinal: ordinal, rule: rule.id)
            }
        }
    }

    func slot(at date: Date) -> PictureSlot {
        if let special = matches(at: date).first { return special }
        let days = ScheduleDay(date: date).number - anchor.number
        let now = Self.minute(of: date)
        if mode == .times, !times.isEmpty {
            let ordered = Dictionary(times.map { ($0.minute, $0) }, uniquingKeysWith: { _, last in last })
                .values.sorted { $0.minute < $1.minute }
            let current = ordered.last { $0.minute <= now } ?? ordered[ordered.count - 1]
            let group = ordered.filter { $0.selection.ids == current.selection.ids && $0.selection.order == current.selection.order }
            let dayIndex = days - (current.minute > now ? 1 : 0)
            let ordinal = dayIndex * group.count + group.count(where: { $0.minute < current.minute })
            // グループには必ず現在の時間帯が含まれる。先頭のシードで一巡分を共有する。
            return PictureSlot(selection: group[0].selection, ordinal: ordinal, rule: current.id)
        }
        let step = mode == .interval ? max(1, interval) : 1440
        let ordinal = Int(floor(Double(days * 1440 + now - minute) / Double(step)))
        return PictureSlot(selection: selection, ordinal: ordinal, rule: nil)
    }

    struct Explanation {
        let title: String
        var priority: String?
        var exceptionID: UUID?
    }

    func explanation(at date: Date) -> Explanation {
        let rules = matches(at: date).compactMap { match in exceptions.first { $0.id == match.rule } }
        if let first = rules.first {
            let others = rules.dropFirst().map(\.displayTitle).joined(separator: "、")
            let priority = others.isEmpty ? nil : "「\(first.displayTitle)」を「\(others)」より優先"
            return Explanation(title: first.displayTitle, priority: priority, exceptionID: first.id)
        }
        if mode == .times {
            let id = slot(at: date).rule
            if let slot = times.first(where: { $0.id == id }), !slot.title.isEmpty {
                return Explanation(title: slot.title)
            }
        }
        return Explanation(title: mode.rawValue)
    }

    /// 深夜に始まらない記念日も、実際にその予定が優先される時刻を探して予告する。
    func tomorrowSpecial(after date: Date) -> ScheduleException? {
        guard exceptions.contains(where: { $0.enabled && $0.kind != .weekly }),
              let tomorrow = ScheduleDay.calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        for time in boundaries(on: tomorrow, onlyExceptions: true) {
            let winner = matches(at: time).first?.rule
            if let rule = exceptions.first(where: { $0.id == winner && $0.kind != .weekly }) { return rule }
        }
        return nil
    }

    static func minute(of date: Date) -> Int {
        let calendar = ScheduleDay.calendar
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    /// 時刻境界だけを調べる。日をまたぐ期間中は通常の予定で手動表示を解除しない。
    func boundaries(on date: Date, onlyExceptions: Bool = false, after: Date? = nil) -> [Date] {
        let calendar = ScheduleDay.calendar
        let day = calendar.startOfDay(for: date)
        var minutes: Set<Int> = [0]
        if !onlyExceptions { minutes.formUnion(regularMinutes(on: date)) }
        for rule in exceptions where rule.enabled {
            minutes.insert(rule.start)
            minutes.insert(rule.end % 1440)
        }
        if let after, calendar.isDate(day, inSameDayAs: after) {
            let now = Self.minute(of: after)
            minutes = minutes.filter { $0 > now }
        }
        return minutes.sorted().compactMap { value in
            calendar.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: day)
        }
    }

    private func regularMinutes(on date: Date) -> [Int] {
        switch mode {
        case .daily: return [minute]
        case .times: return times.isEmpty ? [minute] : times.map(\.minute)
        case .interval:
            let step = max(1, interval)
            let offset = minute - (ScheduleDay(date: date).number - anchor.number) * 1440
            return Array(stride(from: (offset % step + step) % step, to: 1440, by: step))
        }
    }

    func changes(on date: Date) -> [Date] {
        boundaries(on: date).filter { slot(at: $0) != slot(at: $0.addingTimeInterval(-1)) }
    }

    func previewEvents(on date: Date) -> [Date] {
        let conflicts = boundaries(on: date, onlyExceptions: true).filter { time in
            let current = matches(at: time)
            return current.count > 1 && current != matches(at: time.addingTimeInterval(-1))
        }
        return Set(changes(on: date) + conflicts + [ScheduleDay.calendar.startOfDay(for: date)]).sorted()
    }

    func nextChange(after date: Date) -> Date? {
        let calendar = ScheduleDay.calendar
        let current = slot(at: date)
        let special = exceptions.contains { $0.id == current.rule }
        let start = calendar.startOfDay(for: date)
        var days = Set((0...8).compactMap { calendar.date(byAdding: .day, value: $0, to: start) })
        if special { days.formUnion(exceptionDates(after: start)) }
        return days.sorted().lazy.compactMap { day in
            boundaries(on: day, onlyExceptions: special, after: date).first { $0 > date && slot(at: $0) != current }
        }.first
    }

    private func exceptionDates(after date: Date) -> Set<Date> {
        var dates: Set<Date> = []
        let year = ScheduleDay(date: date).year
        for rule in exceptions where rule.enabled && rule.kind != .weekly {
            for var day in [rule.startDay, rule.endDay] {
                let years = rule.kind == .annual ? [year, year + 1] : [day.year]
                for candidate in years {
                    day.year = candidate
                    guard day.date >= date else { continue }
                    dates.insert(day.date)
                    if let next = ScheduleDay.calendar.date(byAdding: .day, value: 1, to: day.date) {
                        dates.insert(next)
                    }
                }
            }
        }
        return dates
    }
}
