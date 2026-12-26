import AppKit
import Combine
import SwiftUI
import Testing
@testable import Sobani

@Suite struct ImageSetTests {
    private let white = SetPicture(file: "white.png")
    private let black = SetPicture(file: "black.png")
    private let calico = SetPicture(file: "calico.png")

    private func date(_ day: Int, _ hour: Int = 0, minute: Int = 0, month: Int = 1, year: Int = 2027) throws -> Date {
        try #require(ScheduleDay.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func cats() throws -> ImageSet {
        var set = ImageSet(name: "ねこ", items: [white, black, calico])
        set.schedule.anchor = ScheduleDay(date: try date(4))
        return set
    }

    @Test func dailyRestoresTheCalendarDayAndKeepsIndependentWindowsSeparate() throws {
        var set = try cats()
        set.schedule.minute = 420
        let monday = try date(4, 7)
        let wednesday = try date(6, 7)
        #expect(set.selection(at: monday) == white)
        #expect(set.selection(at: wednesday) == calico)
        #expect(set.selection(at: wednesday.addingTimeInterval(-1)) == black)
        let options = SetPlayback(setID: set.id, independentSeed: 1)
        #expect(set.selection(at: monday, playback: options) == black)
        #expect(set.schedule.nextChange(after: monday) == (try date(5, 7)))
    }

    @Test func nonDivisorIntervalsContinueThroughMidnight() throws {
        var set = try cats()
        set.schedule.mode = .interval
        set.schedule.interval = 100
        let time = try date(5, 0, minute: 59)
        #expect(set.selection(at: time) == calico)
        #expect(set.schedule.nextChange(after: time) == (try date(5, 1)))
        #expect(set.selection(at: time.addingTimeInterval(60)) == white)
    }

    @Test func shuffleUsesEveryCandidateOnceAndMatchesSavedPreview() throws {
        var set = try cats()
        set.schedule.selection.order = .shuffle
        let restored = try JSONDecoder().decode(ImageSet.self, from: JSONEncoder().encode(set))
        for start in [1, 4, 7, 10] {
            let days = try (start..<(start + 3)).map { try date($0) }
            let ids = days.compactMap { set.selection(at: $0)?.id }
            #expect(Set(ids).count == 3)
            #expect(ids == days.compactMap { restored.selection(at: $0)?.id })
        }
    }

    @Test func eachTimeOfDayHasItsOwnCandidatesAndOvernightSlot() throws {
        var set = try cats()
        set.schedule.mode = .times
        set.schedule.times = [
            DailySlot(minute: 420, selection: PictureSelection(ids: [white.id, black.id])),
            DailySlot(minute: 1080, selection: PictureSelection(order: .fixed, ids: [calico.id]))
        ]
        #expect(try set.selection(at: date(4, 6)) == calico)
        #expect(try set.selection(at: date(4, 7)) == white)
        #expect(try set.selection(at: date(5, 17)) == black)
        #expect(try set.selection(at: date(5, 18)) == calico)
        set.items[2].enabled = false
        #expect(try set.selection(at: date(5, 18)) != calico)
        set.remove([white.id])
        #expect(set.schedule.times[0].selection.ids == [black.id])
    }

    @Test func overnightWeekdayAnnualAndOneOffHaveStablePrecedence() throws {
        var set = try cats()
        let friday = try date(1, 22)
        let saturday = try date(2, 6)
        let day = ScheduleDay(date: friday)
        let first = ScheduleException(kind: .weekly, weekdays: [6], start: 1080, end: 420, selection: .init(ids: [black.id]))
        let annual = ScheduleException(
            kind: .annual, startDay: ScheduleDay(date: try date(31, month: 12)), endDay: day, selection: .init(ids: [calico.id])
        )
        let special = ScheduleException(kind: .period, startDay: day, endDay: day, start: 1200, selection: .init(ids: [white.id]))
        set.schedule.exceptions = [first, annual, special]
        #expect(set.schedule.matches(at: friday).map(\.rule) == [special.id, annual.id, first.id])
        #expect(set.selection(at: friday) == white)
        #expect(try set.selection(at: date(1, 18)) == calico)
        #expect(set.selection(at: saturday) == black)
        #expect(try set.schedule.nextChange(after: friday) == date(2))
        #expect(try set.schedule.nextChange(after: saturday) == date(2, 7))
        #expect(try set.selection(at: date(1, 22, year: 2028)) == calico)
        var earlier = special
        earlier.id = UUID()
        earlier.selection.ids = [black.id]
        set.schedule.exceptions.insert(earlier, at: 0)
        #expect(set.selection(at: friday) == black)
    }

    @Test func alignmentUsesVisibleBottomAndRelativeSize() {
        let canvas = CGSize(width: 400, height: 400)
        let sample = PictureAlignment.Sample(size: canvas, bounds: CGRect(x: 20, y: 50, width: 100, height: 200))
        var adjustment = PictureAdjustment()
        let target = CGRect(x: 40, y: 40, width: 120, height: 300)
        PictureAlignment().apply(to: &adjustment, sample: sample, canvas: canvas, target: target)
        let result = sample.rect(adjustment, canvas: canvas)
        #expect(result.midX == 200)
        #expect(result.maxY == target.maxY)
        #expect(result.height == target.height)
        #expect(sample.rect(adjustment, canvas: CGSize(width: 200, height: 200)).height == 150)
    }

    @Test func annualOvernightEndsTheNextMorning() throws {
        var set = try cats()
        let christmas = ScheduleDay(date: try date(24, month: 12))
        set.schedule.exceptions = [
            ScheduleException(kind: .annual, startDay: christmas, endDay: christmas, start: 1080, end: 420)
        ]
        let start = try date(24, 18, month: 12, year: 2028)
        let end = try date(25, 7, month: 12, year: 2028)
        #expect(set.schedule.matches(at: start.addingTimeInterval(-1)).isEmpty)
        #expect(set.schedule.matches(at: start).count == 1)
        #expect(set.schedule.nextChange(after: start) == end)
        #expect(set.schedule.matches(at: end).isEmpty)
    }

    @Test func previewWarnsAboutOverlapsWithoutChangingTheDisplayedSlot() throws {
        var set = try cats()
        let day = ScheduleDay(date: try date(4))
        let normal = ScheduleException(kind: .weekly, weekdays: [2], start: 420, end: 1080)
        let priority = ScheduleException(kind: .period, startDay: day, endDay: day)
        set.schedule.exceptions = [normal, priority]
        let events = set.schedule.previewEvents(on: day.date)
        #expect(try events == [day.date, date(4, 7)])
        #expect(try set.schedule.nextChange(after: day.date) == date(5))
    }

    @Test func windowOverridesDoNotChangeTheSharedSchedule() throws {
        let set = try cats()
        var interval = set.schedule
        interval.mode = .interval
        interval.interval = 90
        let options = SetPlayback(setID: set.id, customSchedule: interval)
        let morning = try date(4, 1, minute: 30)
        #expect(set.selection(at: morning) == white)
        #expect(set.selection(at: morning, playback: options) == black)
    }
}

extension WindowSessionTests {
    func makeCats() throws -> ImageSet {
        let data = try createTestPNGData()
        let items = try ["白ねこ", "黒ねこ", "三毛ねこ"].map { name in
            let file = try #require(images.registerPNGData(data, name: name))
            return SetPicture(file: file, name: name)
        }
        var set = ImageSet(name: "ねこ", items: items)
        set.transition.style = .instant
        try #require(images.sets.put(set))
        return set
    }

    @Test func imageSetRoundTripIncludesPicturesAndAvoidsNameCollisions() throws {
        var set = try makeCats()
        set.items[0].adjustment.scale = 0.4
        set.items[1].note = "朝"
        set.schedule.selection.ids = [set.items[0].id]
        try #require(images.sets.put(set))
        let restored = ImageManager(baseDirectory: directory)
        #expect(restored.sets[set.id] == set)
        let archive = directory.appendingPathComponent("ねこ.sobaniset")
        try images.sets.export(set, to: archive, images: images)
        let copy = try images.sets.loadArchive(from: archive, images: images)
        #expect(copy.id != set.id)
        #expect(copy.name != set.name)
        #expect(copy.items[0].file != set.items[0].file)
        #expect(copy.items[0].adjustment == set.items[0].adjustment)
        #expect(copy.selection(at: Date())?.id == set.items[0].id)
        #expect(images.registeredImageNames().count == 6)
        #expect(images.sets.save([copy]))
        #expect(images.registeredImageNames().count == 6)
    }

    @Test func damagedImageSetFileIsNeverOverwritten() throws {
        let file = directory.appendingPathComponent("image_sets.json")
        let invalid = Data("invalid".utf8)
        try invalid.write(to: file)
        let restored = ImageSetLibrary(directory: directory)
        #expect(!restored.put(ImageSet(name: "新規")))
        #expect(try Data(contentsOf: file) == invalid)
    }

    @Test func imageSetDeletionStopsIfTheLibraryCannotBeSaved() throws {
        let set = try makeCats()
        let file = directory.appendingPathComponent("image_sets.json")
        try JSONEncoder().encode([set, set]).write(to: file)
        #expect(!ImageSetLibrary(directory: directory).put(set))
        #expect(!ImageSetLibrary(directory: nil).put(set))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let deletion = try #require(RegisteredImageDeletion(
            name: set.items[0].file, windows: [], presets: session.presetManager, images: images
        ))
        #expect(!deletion.perform(notifying: session))
        #expect(images.sets[set.id] == set)
        #expect(images.registeredImageNames().count == 3)
    }

    @Test func incompleteArchiveRollsBackOnlyNewImages() throws {
        let set = try makeCats()
        let archive = directory.appendingPathComponent("ねこ.sobaniset")
        try images.sets.export(set, to: archive, images: images)
        let data = try Data(contentsOf: archive)
        var fields = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        var payload = try #require(fields["images"] as? [String: Data])
        payload.removeValue(forKey: set.items[1].file)
        fields["images"] = payload
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0).write(to: archive)
        let names = images.registeredImageNames()
        #expect(throws: CocoaError.self) { try images.sets.loadArchive(from: archive, images: images) }
        #expect(images.registeredImageNames() == names)
        #expect(images.sets.collections == [set])

        // 読み込みの取り消しより先に登録先が変更された場合は、競合した画像名を伝える。
        let observer = images.changedImageNames.sink { [images] changed in
            for name in changed where images.registeredFile(named: name) != nil && !names.contains(name) {
                #expect(images.removeRegisteredImage(named: name))
            }
        }
        defer { observer.cancel() }
        do {
            _ = try images.sets.loadArchive(from: archive, images: images)
            Issue.record("画像不足のアーカイブが読み込まれました")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteNoPermission)
            #expect(error.localizedDescription.contains("白ねこ"))
        }
    }
}
