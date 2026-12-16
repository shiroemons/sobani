import AppKit
import Combine
import Foundation
import Sparkle
import SwiftUI
import Testing
@testable import Sobani

@MainActor
final class RecordingUpdater: SPUUpdater {
    static func make() -> RecordingUpdater {
        RecordingUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil),
            delegate: nil
        )
    }

    var allowsChecking = false
    var onStart: (() throws -> Void)?
    var onCheck: (() -> Void)?

    override var canCheckForUpdates: Bool { allowsChecking }

    override func start() throws {
        try onStart?()
    }

    override func checkForUpdates() {
        onCheck?()
    }
}

@MainActor
private final class RecordingUpdateApplication: UpdateApplicationActivating {
    private(set) var policies: [NSApplication.ActivationPolicy] = []
    private(set) var activationCount = 0

    func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool {
        policies.append(policy)
        return true
    }

    func activate() {
        activationCount += 1
    }
}

@Suite @MainActor struct SparkleManagerTests {
    /// sharedインスタンスが同一オブジェクトであることを検証
    @Test func sharedInstanceIsSingleton() {
        let shared = SparkleManager.shared
        #expect(shared === SparkleManager.shared)
        #expect(shared !== SparkleManager())
    }

    @Test func menuActionTargetsTheUpdaterAndCanBeDispatched() throws {
        let manager = SparkleManager()
        let target = try #require(manager.updaterTarget as? NSObject)
        let action = manager.checkForUpdatesAction
        #expect(target === manager)
        #expect(action == #selector(SparkleManager.checkForUpdates(_:)))
        #expect(target.responds(to: action))
    }

    /// canCheckForUpdatesPublisher が購読時に現在値を流すことを検証
    /// （設定画面はポーリングせずにこのパブリッシャーで初期値と変化を受け取る）
    @Test func canCheckForUpdatesPublisherEmitsCurrentValueOnSubscribe() {
        let manager = SparkleManager()
        var received: [Bool] = []
        let cancellable = manager.canCheckForUpdatesPublisher.sink { received.append($0) }
        cancellable.cancel()

        #expect(received == [manager.canCheckForUpdates])
    }

    /// supportsGentleScheduledUpdateRemindersがfalseであることを検証
    @Test func supportsGentleScheduledUpdateReminders() {
        #expect(SparkleManager.shared.supportsGentleScheduledUpdateReminders == false)
    }

    @Test(arguments: [true, false])
    func startingResetsOnlySparkleOverridesBeforeStartingUpdater(fails: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Date(), forKey: "SULastCheckTime")
        defaults.set(true, forKey: "SUAutomaticallyUpdate")
        defaults.set(true, forKey: "SUEnableAutomaticChecks")
        let updater = RecordingUpdater.make()
        var starts = 0
        updater.onStart = {
            starts += 1
            let settings = defaults.persistentDomain(forName: suite)
            #expect(settings?["SULastCheckTime"] == nil)
            #expect(settings?["SUAutomaticallyUpdate"] == nil)
            #expect(settings?["SUEnableAutomaticChecks"] as? Bool == true)
            if fails { throw CocoaError(.fileReadUnknown) }
        }
        let manager = SparkleManager(updater: updater, defaults: defaults, application: RecordingUpdateApplication())

        manager.startUpdater()

        #expect(starts == 1)
        #expect(!manager.isInstallingUpdate)
    }

    @Test(arguments: [true, false], [true, false])
    func settingsButtonDispatchesOnlyAvailableChecks(available: Bool, glass: Bool) async throws {
        let updater = RecordingUpdater.make()
        updater.allowsChecking = available
        let application = RecordingUpdateApplication()
        let manager = SparkleManager(updater: updater, application: application)
        var checks = 0
        updater.onCheck = { checks += 1 }
        let host = ManagementPanelTestHost(
            UpdateCheckButton(manager: manager)
                .environment(\.panelGlass, PanelGlass(enabled: glass, reduceTransparency: false)),
            size: CGSize(width: 260, height: 50)
        )
        defer { host.panel.close() }
        await Task.yield()
        host.view.layoutSubtreeIfNeeded()
        try host.click(host.view)
        await Task.yield()
        #expect(checks == (available ? 1 : 0))
        #expect(application.activationCount == checks)
    }

    @Test(arguments: [true, false])
    func manualCheckActivatesAndResetsInstallationOnlyWhenAvailable(available: Bool) {
        let updater = RecordingUpdater.make()
        let application = RecordingUpdateApplication()
        let manager = SparkleManager(updater: updater, application: application)
        manager.updater(updater, willInstallUpdate: .empty())
        updater.allowsChecking = available
        var checks = 0
        updater.onCheck = { [weak manager] in
            checks += 1
            #expect(manager?.isInstallingUpdate == false)
            #expect(application.policies == [.regular])
            #expect(application.activationCount == 1)
        }

        manager.checkForUpdates(nil)

        #expect(checks == (available ? 1 : 0))
        #expect(manager.isInstallingUpdate == !available)
        #expect(application.activationCount == checks)
        #expect(application.policies == (available ? [.regular] : []))
    }

    @Test(arguments: [true, false])
    func scheduledUpdateActivatesOnlyWhenSparkleShowsIt(showsUpdate: Bool) throws {
        let application = RecordingUpdateApplication()
        let manager = SparkleManager(updater: RecordingUpdater.make(), application: application)
        let archive = NSKeyedArchiver(requiringSecureCoding: true)
        archive.encode(SPUUserUpdateStage.notDownloaded.rawValue, forKey: "SPUUserUpdateStateStage")
        archive.encode(false, forKey: "SPUUserUpdateStateUserInitiated")
        archive.finishEncoding()
        let decoder = try NSKeyedUnarchiver(forReadingFrom: archive.encodedData)
        let state = try #require(SPUUserUpdateState(coder: decoder))
        decoder.finishDecoding()

        manager.standardUserDriverWillHandleShowingUpdate(showsUpdate, forUpdate: .empty(), state: state)

        #expect(application.policies == (showsUpdate ? [.regular] : []))
        #expect(application.activationCount == (showsUpdate ? 1 : 0))
    }

    @Test(arguments: [true, false])
    func installationAndSessionEndUpdateStateSynchronously(aborted: Bool) {
        let updater = RecordingUpdater.make()
        let application = RecordingUpdateApplication()
        let manager = SparkleManager(updater: updater, application: application)
        #expect(!manager.isInstallingUpdate)

        manager.updaterDidNotFindUpdate(updater)
        #expect(!manager.isInstallingUpdate)
        #expect(application.policies.isEmpty)
        manager.standardUserDriverWillShowModalAlert()
        #expect(application.policies == [.regular])
        #expect(application.activationCount == 1)
        let item = SUAppcastItem.empty()
        manager.updater(updater, didFindValidUpdate: item)
        #expect(!manager.isInstallingUpdate)
        manager.updater(updater, willInstallUpdate: item)

        #expect(manager.isInstallingUpdate)

        if aborted {
            manager.updater(updater, didAbortWithError: CocoaError(.userCancelled))
        } else {
            manager.standardUserDriverWillFinishUpdateSession()
        }
        #expect(application.policies == [.regular, .accessory])
        #expect(!manager.isInstallingUpdate)
    }

    @Test func automaticInstallationIsDisabled() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false)
    }
}
