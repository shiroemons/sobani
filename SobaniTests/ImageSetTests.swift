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

    @Test func thumbnailHelpShowsTheFullNameFileAndNoteWithoutRepeatingTheFile() {
        var picture = white
        #expect(picture.thumbnailHelp == "white.png")
        picture.name = picture.file
        picture.note = "庭の桜\n朝の散歩"
        #expect(picture.thumbnailHelp == "white.png\n庭の桜\n朝の散歩")
        picture.name = "季節の写真 01"
        #expect(picture.thumbnailHelp == "季節の写真 01\nwhite.png\n庭の桜\n朝の散歩")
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

    @Test func anchorDateOnlyAppearsWhenItCanAffectTheSchedule() {
        var plan = ImageSchedule()
        #expect(plan.usesAnchorDate)
        plan.selection.order = .fixed
        #expect(!plan.usesAnchorDate)
        plan.mode = .interval
        plan.interval = 100
        #expect(plan.usesAnchorDate)
        plan.mode = .times
        plan.times = [DailySlot(minute: 420, selection: .init(order: .fixed))]
        #expect(!plan.usesAnchorDate)
        plan.times.append(DailySlot(minute: 1080, selection: .init(order: .shuffle)))
        #expect(plan.usesAnchorDate)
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

    @Test func dayPartsTemplateUsesEnabledPicturesAndSupportsReplacingEachChoice() throws {
        var set = try cats()
        let monday = try date(4)
        var draft = ScheduleTemplateDraft(items: set.items, preferred: nil, now: monday)
        #expect(draft.slots.map(\.title) == ["朝", "昼", "夜"])
        set.schedule = draft.applying(to: set.schedule)
        #expect(try set.selection(at: date(4, 6)) == calico)
        #expect(try set.selection(at: date(4, 7)) == white)
        #expect(try set.selection(at: date(5, 12)) == black)
        #expect(try set.selection(at: date(6, 18)) == calico)
        draft.slots[0].minute = 720
        #expect(!draft.canApply)
        #expect(draft.applying(to: set.schedule) == set.schedule)
        draft.slots[0].minute = 480
        draft.slots[0].selection.toggle(calico.id)
        set.schedule = draft.applying(to: set.schedule)
        #expect(try set.selection(at: date(4, 8)) == calico)
        set.items[1].enabled = false
        let pair = ScheduleTemplateDraft(items: set.items, preferred: black.id)
        #expect(pair.slots.map(\.selection.ids) == [[white.id], [calico.id], [white.id]])
        #expect(pair.anniversary.selection.ids == [white.id])
        #expect(!ScheduleTemplateDraft(items: [set.items[1]], preferred: nil).canApply)
    }

    @Test func dailyTemplatesKeepSpecialDaysAndMatchTheFirstCyclePreview() throws {
        var set = try cats()
        let start = try date(4)
        let special = ScheduleException(kind: .weekly, weekdays: [1])
        set.schedule.exceptions = [special]
        var draft = ScheduleTemplateDraft(items: set.items, preferred: nil, now: start)
        draft.minute = 540
        for kind in [ScheduleTemplateDraft.Kind.daily, .shuffle] {
            draft.kind = kind
            let preview = draft.firstPictures
            set.schedule = draft.applying(to: set.schedule)
            #expect(set.schedule.exceptions == [special])
            #expect(set.schedule.selection.order == (kind == .daily ? .sequential : .shuffle))
            #expect(set.schedule.minute == 540)
            let pictures = try (4...6).compactMap { try set.selection(at: date($0, 9)) }
            #expect(pictures == preview)
            #expect(Set(pictures.map(\.id)).count == 3)
        }
    }

    @Test func independentTemplatePreviewMatchesTheWindowAndLeavesTheCommonPlanIntact() throws {
        let set = try cats()
        let start = try date(4)
        var options = SetPlayback(setID: set.id, independentSeed: 1)
        var draft = ScheduleTemplateDraft(items: set.items, preferred: nil, now: start, playback: options)
        for kind in [ScheduleTemplateDraft.Kind.daily, .shuffle] {
            draft.kind = kind
            options.customSchedule = draft.applying(to: set.schedule)
            let actual = try (4...6).compactMap { try set.selection(at: date($0), playback: options) }
            #expect(draft.firstPictures == actual)
            #expect(set.selection(at: start) == white)
        }
    }

    @Test func anniversaryTemplateAddsOneDayWithoutReplacingOtherRules() throws {
        var set = try cats()
        let day = ScheduleDay(date: try date(4))
        set.schedule.mode = .times
        let other = ScheduleException(kind: .annual, startDay: day, endDay: day)
        let override = ScheduleException(kind: .period, startDay: day, endDay: day, selection: .init(ids: [black.id]))
        set.schedule.exceptions = [other, override]
        let initial = set.schedule
        var draft = ScheduleTemplateDraft(items: set.items, preferred: calico.id, now: try date(1))
        draft.kind = .anniversary
        draft.anniversary.title = "  "
        draft.anniversary.startDay.date = day.date
        set.schedule = draft.applying(to: initial)
        #expect(set.schedule.exceptions.first?.title == "記念日")
        #expect(set.selection(at: day.date) == black)
        #expect(try set.selection(at: date(4, 23, year: 2028)) == calico)
        #expect(try set.schedule.matches(at: date(5, year: 2028)).isEmpty)
        set.schedule.exceptions.removeFirst()
        #expect(set.schedule == initial)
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

    @Test func forecastNamesTheCurrentSlotAndTheNextWinningException() throws {
        var set = try cats()
        set.schedule.mode = .times
        let tomorrow = ScheduleDay(date: try date(5))
        let holiday = ScheduleException(title: "冬休み", kind: .weekly, weekdays: [3])
        let birthday = ScheduleException(
            title: "誕生日", kind: .annual, startDay: tomorrow, endDay: tomorrow, selection: .init(order: .fixed, ids: [white.id])
        )
        set.schedule.exceptions = [holiday, birthday]
        let morning = try date(4, 8)
        let plan = try #require(SetForecast(set: set, at: morning))
        #expect(plan.current.picture == white)
        #expect(plan.current.reason.title == "朝")
        #expect(plan.next?.reason.title == "昼")
        #expect(plan.next?.picture == black)
        #expect(plan.next?.date == (try date(4, 12)))
        #expect(plan.next?.timeLabel(relativeTo: morning) == (try date(4, 12).formatted(date: .omitted, time: .shortened)))
        #expect(plan.tomorrow == birthday)
        let evening = try date(4, 19)
        let later = try #require(SetForecast(set: set, at: evening))
        #expect(later.next?.date == tomorrow.date)
        #expect(later.next?.timeLabel(relativeTo: evening).hasPrefix("明日") == true)
        #expect(later.next?.reason.priority == "「誕生日」を「冬休み」より優先")
        #expect(later.tomorrow == nil)
        let special = try #require(SetForecast(set: set, at: tomorrow.date))
        #expect(special.current.picture == later.next?.picture)
        #expect(special.current.reason.title == "誕生日")
        #expect(special.tomorrow == nil)
    }

    @Test func forecastUsesEveningExceptionsAndOnlyAnnouncesTheWinner() throws {
        var set = try cats()
        let christmas = ScheduleDay(date: try date(24, month: 12))
        let before = try date(23, 10, month: 12)
        let eve = ScheduleException(
            title: "イブ", kind: .annual, startDay: christmas, endDay: christmas, start: 1080, end: 420
        )
        set.schedule.exceptions = [eve]
        #expect(set.schedule.tomorrowSpecial(after: before) == eve)
        let override = ScheduleException(kind: .period, startDay: christmas, endDay: christmas)
        set.schedule.exceptions.append(override)
        #expect(set.schedule.tomorrowSpecial(after: before)?.displayTitle == "日付・期間")
        set.schedule.exceptions[1].enabled = false
        let midnight = try #require(SetForecast(set: set, at: date(24, 23, month: 12)))
        #expect(midnight.current.reason.title == "イブ")
        #expect(midnight.tomorrow == nil)
        #expect(try midnight.next?.date == date(25, 7, month: 12))
    }

    @Test func forecastFollowsOverridesAndManualPlaybackWithoutChangingTheSet() throws {
        let set = try cats()
        let today = try date(4)
        var weekly = set.schedule
        weekly.mode = .interval
        weekly.interval = 10080
        let playback = SetPlayback(setID: set.id, independentSeed: 1, customSchedule: weekly)
        let preview = try #require(SetForecast(set: set, at: today, playback: playback))
        #expect(preview.current.picture == black)
        let next = try #require(preview.next)
        #expect(try next.date == date(11))
        #expect(next.timeLabel(relativeTo: today) == next.date.formatted(date: .abbreviated, time: .shortened))
        #expect(next.picture == calico)
        let manual = try #require(SetForecast(set: set, at: today, playback: playback, manualPicture: white))
        #expect(manual.current.picture == white)
        #expect(manual.current.reason.title == "手動で表示中")
        #expect(manual.next?.picture == calico)
        let paused = SetPlayback(setID: set.id, paused: calico.id)
        let frozen = try #require(SetForecast(set: set, at: today, playback: paused))
        #expect(frozen.current.picture == calico)
        #expect(frozen.current.reason.title == "一時停止中")
        #expect(frozen.next == nil)
        #expect(set.selection(at: today) == white)
        #expect(SetForecast(set: ImageSet(name: "空"), at: today) == nil)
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

    @Test func imageSetWindowRecoversFromDisabledOrMissingImages() throws {
        var set = try makeCats()
        session.addSetWindow(ImageSet(name: "空"))
        #expect(session.zOrderedWindows.isEmpty)
        try #require(session.createNewWindow())
        let window = try #require(session.zOrderedWindows.first)
        let sender = NSMenuItem()
        sender.representedObject = set.id
        window.selectSet(sender)
        let timer = try #require(window.setTimer)
        timer.fire()
        #expect(window.setTimer !== timer)
        window.previousPicture()
        #expect(window.displayedPicture == set.items[2])
        window.toggleSetPause()
        window.nextPicture()
        #expect(window.playback?.paused == set.items[0].id)
        set.items[0].enabled = false
        set.items[1].file = "missing.png"
        set.items[2].adjustment.crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        try #require(images.sets.put(set))
        #expect(window.playback?.paused == nil)
        #expect(window.displayedPicture == set.items[2])
        set.items[2].enabled = false
        try #require(images.sets.put(set))
        #expect(window.displayName == AppConstants.defaultImageName)
        #expect(window.displayedPicture == nil)
        let menu = NSMenu()
        session.updateChangeImageMenu(menu, windowId: window.windowId) { [] }
        #expect(menu.item(withTitle: L("image.default_reset"))?.isEnabled == true)
        #expect(menu.item(withTitle: "次の画像")?.isEnabled == false)
        #expect(window.localizedDisplayName.contains("画像なし"))
        let context = try #require(window.imageView.menu)
        window.menuNeedsUpdate(context)
        let submenu = try #require(context.items.first?.submenu)
        window.menuNeedsUpdate(submenu)
        #expect(submenu.item(withTitle: L("image.default_reset"))?.isEnabled == true)
        set.items[0].enabled = true
        try #require(images.sets.put(set))
        #expect(window.displayedPicture == set.items[0])
        window.animatePicture(SetTransition(style: .fade), reduceMotion: false)
        let layer = try #require(window.imageView.layer)
        #expect((layer.animation(forKey: kCATransition) as? CATransition)?.type == .fade)
        #expect(window.window.contentView?.layer?.animation(forKey: "setOpacity") != nil)
        window.animatePicture(SetTransition(style: .slide), reduceMotion: false)
        #expect((layer.animation(forKey: kCATransition) as? CATransition)?.type == .push)
    }

    @Test func imageSetPickerAndEditActionOpenTheDisplayedPicture() throws {
        let set = try makeCats()
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let picker = RegisteredImagePicker(viewModel: model, isPresented: .constant(true))
        let host = ManagementPanelTestHost(picker)
        defer {
            host.panel.close()
            model.setPanelVisible(false)
        }
        let choices = ManagementPanelTestHost(picker.setChoices())
        defer { choices.panel.close() }
        setAction(set, picker.addSet)()
        let window = try #require(session.zOrderedWindows.first)
        let previews = CroppedImageHelper.previews(for: session.captureCurrentWindowStates(), in: images)
        #expect(previews.first?.displayName == set.name)
        model.selectedWindowIds = [window.windowId]
        let detail = ManagementPanelTestHost(WindowDetailView(viewModel: model))
        defer { detail.panel.close() }
        window.nextPicture()
        window.enterCropMode()
        let editor = try #require(NSApp.windows.compactMap {
            $0.contentViewController as? NSHostingController<ManagementPanelView>
        }.first { $0.rootView.viewModel.appDelegate === session })
        defer { editor.view.window?.performClose(nil) }
        #expect(editor.rootView.viewModel.selectedTab == .sets)
        #expect(editor.rootView.viewModel.selectedPictures == [set.items[1].id])
    }

    @Test func compactWeekShowsThroughSaturdayWithoutScrolling() async throws {
        let set = try makeCats()
        let cursor = SetCalendarCursor()
        let saturday = try #require(ScheduleDay.calendar.date(from: DateComponents(year: 2026, month: 8, day: 15)))
        cursor.select(saturday)
        let calendar = SetCalendarView(set: set, images: images, cursor: cursor)
        let host = ManagementPanelTestHost(calendar, size: CGSize(width: 598, height: 350))
        defer { host.panel.close() }
        cursor.weekly = true
        try await host.waitForLayout {
            host.view.descendants(of: NSScrollView.self).contains { scroll in
                guard scroll.convert(scroll.bounds, to: host.view).midX < host.view.bounds.midX,
                      let document = scroll.documentView, document.bounds.height > 0 else { return false }
                return document.bounds.height <= scroll.contentSize.height
            }
        }
        #expect(cursor.date == saturday)
    }

    @Test func picturePreviewClipsTheImageButKeepsCornerHandlesOutsideTheFrame() throws {
        let image = try #require(NSImage(data: createTestPNGData()))
        let size = CGSize(width: 200, height: 200)
        func render(_ adjustment: PictureAdjustment) throws -> NSBitmapImageRep {
            let canvas = PictureCanvas(image: image, canvas: size, adjustment: .constant(adjustment))
            let renderer = ImageRenderer(content: canvas.preview(in: size))
            return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        }

        let inset = Int(PictureDragView.inset)
        let center = inset + Int(size.height) / 2
        for change in [PictureAdjustment(offset: CGPoint(x: -0.25, y: 0)), PictureAdjustment(scale: 1.5), PictureAdjustment(angle: 30)] {
            let bitmap = try render(change)
            #expect(try #require(bitmap.colorAt(x: inset - 6, y: center)).alphaComponent == 0)
            #expect(try #require(bitmap.colorAt(x: inset + 6, y: center)).alphaComponent > 0.9)
        }
        let fitted = try render(PictureAdjustment())
        #expect(try #require(fitted.colorAt(x: inset - 3, y: inset - 3)).alphaComponent > 0.9)
    }

    @Test func missingPictureKeepsItsScheduleAndAllowsSelectingAReadablePicture() async throws {
        var set = try makeCats()
        set.items[0].file = "未登録.png"
        set.schedule.selection = PictureSelection(order: .fixed, ids: [set.items[0].id])
        try #require(images.sets.put(set))
        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedPictures = [set.items[0].id]
        let host = ManagementPanelTestHost(ImageSetDetail(model: model, set: set), size: CGSize(width: 630, height: 560))
        defer { host.panel.close() }
        #expect(host.view.descendants(of: PictureDragView.self).isEmpty)
        model.setSection = 2
        try await host.waitForLayout { !host.view.descendants(of: NSDatePicker.self).isEmpty }
        #expect(set.selection(at: Date()) == set.items[0])
        model.setSection = 0
        model.selectedPictures = [set.items[1].id]
        try await host.waitForLayout { !host.view.descendants(of: PictureDragView.self).isEmpty }
        #expect(images.sets[set.id] == set)
    }

    @Test func batchAlignmentSkipsMissingFilesAndRequiresAReadableReference() async throws {
        var pictures = try makeCats().items
        pictures[0].file = "見つからない画像.png"
        var changes: [UUID: PictureAdjustment]?
        func presented(_ items: [SetPicture], reference: UUID) async throws -> ManagementPanelTestHost {
            let preview = SetAlignmentPreview()
            let sheet = SetAlignmentView(
                items: items, reference: reference, canvas: CGSize(width: 400, height: 400), images: images, preview: preview
            ) { changes = $0 }
            let host = ManagementPanelTestHost(sheet, size: CGSize(width: 620, height: 560))
            try await host.waitForLayout { !preview.isLoading }
            return host
        }

        let missing = try await presented(pictures, reference: pictures[0].id)
        defer { missing.panel.close() }
        try missing.confirmSetDialog()
        #expect(changes == nil)
        let unavailable = try await presented([pictures[0]], reference: pictures[0].id)
        defer { unavailable.panel.close() }
        try unavailable.confirmSetDialog()
        #expect(changes == nil)

        let valid = try await presented(pictures, reference: pictures[1].id)
        defer { valid.panel.close() }
        try valid.confirmSetDialog()
        try await valid.waitForLayout { changes != nil }
        let edited = try #require(changes)
        #expect(Set(edited.keys) == [pictures[1].id, pictures[2].id])
    }

    @Test func excludedScheduleChoicesMatchPlaybackAndReturnWhenEnabled() throws {
        var set = try makeCats()
        let first = set.items[0]
        let second = set.items[1]
        set.schedule.selection = PictureSelection(order: .fixed, ids: [first.id])
        func picker() -> SelectionPicker {
            SelectionPicker(value: .constant(set.schedule.selection), items: set.items, images: images)
        }

        #expect(picker().summary.title == first.title)
        set.items[0].enabled = false
        #expect(picker().summary.picture == second)
        #expect(picker().summary.title == "代わりに \(second.title)")
        #expect(set.selection(at: Date()) == second)
        let choices = ManagementPanelTestHost(picker().choices())
        defer { choices.panel.close() }
        for order in [PictureSelection.Order.sequential, .shuffle] {
            set.schedule.selection.order = order
            #expect(picker().summary.title == "代わりに有効な2枚")
            #expect(set.selection(at: Date()) != first)
        }
        set.items[0].enabled = true
        #expect(set.schedule.selection.ids == [first.id])
        #expect(picker().summary.title == "選択した1枚")
        #expect(picker().summary.picture == first)
        #expect(set.selection(at: Date()) == first)
    }

    @Test func excludingEveryPictureOffersAPathBackToTheCurrentImage() async throws {
        var set = try makeCats()
        for index in set.items.indices { set.items[index].enabled = false }
        try #require(images.sets.put(set))
        let picker = SelectionPicker(value: .constant(set.schedule.selection), items: set.items, images: images)
        #expect(picker.summary.picture == nil)
        #expect(picker.summary.title == "有効な画像なし")
        #expect(set.selection(at: Date()) == nil)

        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedPictures = [set.items[1].id]
        model.setSection = 1
        let detail = ImageSetDetail(model: model, set: set)
        let host = ManagementPanelTestHost(detail, size: CGSize(width: 630, height: 560))
        defer { host.panel.close() }
        try await host.waitForLayout { !host.view.descendants(of: NSScrollView.self).isEmpty }
        detail.showPictures()
        try await host.waitForLayout { !host.view.descendants(of: PictureDragView.self).isEmpty }
        #expect(model.selectedPictures == [set.items[1].id])
        #expect(images.sets[set.id] == set)
    }

    @Test func clearingAnEmptySetSearchKeepsTheCurrentEdit() async throws {
        let set = try makeCats()
        try #require(images.sets.put(ImageSet(name: "旅の花")))
        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedSetID = set.id
        model.selectedPictures = [set.items[1].id]
        model.setSection = 1
        let list = ImageSetsView(model: model)
        let host = ManagementPanelTestHost(list, size: CGSize(width: 860, height: 600))
        defer { host.panel.close() }
        let table = try #require(host.view.descendants(of: NSTableView.self).first { $0.numberOfRows == 2 })
        model.setSearch = "の花"
        try await host.waitForLayout { table.numberOfRows == 1 }
        model.setSearch = "きつね"
        try await host.waitForLayout { table.numberOfRows == 0 }
        list.clearSearch()
        try await host.waitForLayout { table.numberOfRows == 2 }
        #expect(model.selectedSetID == set.id)
        #expect(model.selectedPictures == [set.items[1].id])
        #expect(model.setSection == 1)
    }

    @Test func openingAnImageFromAWindowClearsOnlyAConflictingSetSearch() throws {
        let set = try makeCats()
        let controller = ManagementPanelController(appDelegate: session)
        controller.showSet(set.id, picture: set.items[0].id)
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller })
        let host = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let model = host.rootView.viewModel
        model.setSearch = "ね"
        controller.showSet(set.id, picture: set.items[1].id)
        #expect(model.setSearch == "ね")
        model.setSearch = "きつね"
        controller.showSet(set.id, picture: set.items[2].id)
        #expect(model.setSearch.isEmpty)
        #expect(model.filteredSets.map(\.id) == [set.id])
        #expect(model.selectedPictures == [set.items[2].id])
    }

    @Test func imageSetContextMenuOpensSettingsForTheClickedWindow() async throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let target = try #require(session.zOrderedWindows.first)
        session.addSetWindow(set)
        let menu = try #require(target.imageView.menu)
        target.menuNeedsUpdate(menu)
        let entry = try #require(menu.item(withTitle: "このウィンドウの個別設定…"))
        #expect(entry.isEnabled)
        menu.performActionForItem(at: menu.index(of: entry))
        let editor = try #require(NSApp.windows.compactMap {
            $0.contentViewController as? NSHostingController<ManagementPanelView>
        }.first { $0.rootView.viewModel.appDelegate === session })
        let panel = try #require(editor.view.window as? NSPanel)
        let model = editor.rootView.viewModel
        defer {
            model.setWindowRequest = nil
            panel.performClose(nil)
        }
        #expect(model.setWindowRequest?.windowID == target.windowId)
        #expect(model.selectedSetID == set.id)
        let host = ManagementPanelTestHost(panel: panel, view: editor.view)
        try await host.waitForLayout { panel.attachedSheet != nil && target.window.contentView?.layer?.borderWidth == 3 }
        model.setWindowRequest = nil
        #expect(target.window.contentView?.layer?.borderWidth == 0)
        try await host.waitForLayout { panel.attachedSheet == nil }
    }

    @Test func imageSetPauseAndLayoutSurviveDiskRestore() throws {
        let set = try makeCats()
        session.addSetWindow(set)
        session.addSetWindow(set)
        let left = try #require(session.zOrderedWindows.first)
        let right = try #require(session.zOrderedWindows.last)
        let frame = left.imageFrameInScreen
        #expect(left.displayedPicture == right.displayedPicture)
        left.nextPicture()
        #expect(left.displayedPicture != right.displayedPicture)
        left.toggleSetPause()
        #expect(left.playback?.paused == set.items[1].id)
        #expect(right.playback?.paused == nil)
        let states = session.captureCurrentWindowStates()
        try #require(session.stateManager.saveStates(states))
        #expect(session.stateManager.loadStates() == states)
        try #require(session.presetManager.savePreset(name: "セット", states: states))
        let layout = try #require(session.presetManager.loadPresets().first)
        session.applyLayout(layout)
        let restored = try #require(session.zOrderedWindows.first)
        #expect(restored.playback == left.playback)
        #expect(restored.displayedPicture == set.items[1])
        #expect(restored.imageFrameInScreen.size == frame.size)
        restored.toggleSetPause()
        #expect(restored.displayedPicture == set.items[0])
        #expect(restored.selectRegisteredImage(named: set.items[0].file))
        #expect(restored.playback == nil)
    }

    @Test func imageSetChangesRefreshAtBoundariesAndDeletionWarns() throws {
        let set = try makeCats()
        session.addSetWindow(set)
        let window = try #require(session.zOrderedWindows.first)
        let today = set.schedule.anchor.date
        window.stepPicture(-1, at: today)
        window.refreshSet(at: today.addingTimeInterval(40))
        #expect(window.displayedPicture == set.items[2])
        let next = try #require(set.schedule.nextChange(after: today))
        window.refreshSet(at: next)
        #expect(window.displayedPicture == set.items[1])
        let deletion = try #require(RegisteredImageDeletion(
            name: set.items[1].file, windows: [window], presets: session.presetManager, images: images
        ))
        #expect(deletion.message.contains(set.name))
        #expect(deletion.perform(notifying: session))
        #expect(images.sets[set.id]?.items.count == 2)
        #expect(window.playback?.setID == set.id)
        #expect(images.sets.save([]))
        #expect(window.playback == nil)
        #expect(window.displayName == AppConstants.defaultImageName)
    }

    @Test func imageSetRenderingPreservesTheFrameAndTransparentPadding() throws {
        let set = try makeCats()
        var picture = set.items[0]
        picture.adjustment.scale = 0.5
        picture.adjustment.offset = CGPoint(x: 0.25, y: -0.25)
        let image = try #require(SetImageRenderer.render(picture, canvas: set.canvas, images: images, limit: 400))
        #expect(image.size == set.canvas)
        #expect(SetImageRenderer.visibleBounds(image) == CGRect(x: 200, y: 0, width: 200, height: 200))
    }

    @Test func imageSetPanelShowsTheEditorAndSchedule() async throws {
        var set = try makeCats()
        set.schedule.mode = .times
        set.schedule.exceptions = [ScheduleException(title: "休日")]
        try #require(images.sets.put(set))
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        model.selectedTab = .sets
        model.selectedSetID = set.id
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { !host.view.descendants(of: RotationDialView.self).isEmpty }
        let dial = try #require(host.view.descendants(of: RotationDialView.self).first)
        dial.onAngleChanged?(45)
        try await host.waitForLayout { self.images.sets[set.id]?.items.first?.adjustment.angle == 45 }
        model.setSection = 1
        try await host.waitForLayout { host.view.descendants(of: RotationDialView.self).isEmpty }
        model.setSection = 2
        try await host.waitForLayout { host.panel.title == "画像セット" }
        let saved = try #require(ImageSetLibrary(directory: directory)[set.id])
        #expect(saved.items.map(\.adjustment.angle) == [45, 0, 0])
    }

    @Test func imageSetMenusAndShortcutsAffectOnlyTheFrontSet() throws {
        let set = try makeCats()
        let menu = NSMenu()
        menu.appendSets(from: session)
        let submenu = try #require(menu.items.first?.submenu)
        submenu.performActionForItem(at: 0)
        let previous = try #require(session.zOrderedWindows.first)
        session.addSetWindow(set)
        let front = try #require(session.zOrderedWindows.first)
        session.performKeyboardAction(.nextSetPicture)
        #expect(front.displayedPicture == set.items[1])
        #expect(previous.displayedPicture == set.items[0])
        session.performKeyboardAction(.pauseSet)
        let context = try #require(front.imageView.menu)
        front.menuNeedsUpdate(context)
        let resume = try #require(context.item(withTitle: "自動切り替えを再開"))
        context.performActionForItem(at: context.index(of: resume))
        #expect(front.playback?.paused == nil)
        #expect(front.displayedPicture == previous.displayedPicture)
        if let active = context.item(withTitle: "次の画像") {
            context.performActionForItem(at: context.index(of: active))
            #expect(front.displayedPicture != previous.displayedPicture)
        }
    }
}
