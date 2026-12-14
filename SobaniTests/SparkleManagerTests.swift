import AppKit
import Combine
import Foundation
import Sparkle
import Testing
@testable import Sobani

/// SparkleManagerのシングルトン一貫性・プロパティアクセスを検証するテスト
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
    func installationAndSessionEndUpdateStateSynchronously(aborted: Bool) {
        let originalPolicy = NSApp.activationPolicy()
        defer { NSApp.setActivationPolicy(originalPolicy) }
        let manager = SparkleManager()
        let updater = SPUUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil),
            delegate: nil
        )
        #expect(!manager.isInstallingUpdate)

        manager.standardUserDriverWillShowModalAlert()
        #expect(NSApp.activationPolicy() == .regular)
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
        #expect(NSApp.activationPolicy() == .accessory)
        #expect(!manager.isInstallingUpdate)
    }

    @Test func automaticInstallationIsDisabled() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false)
    }
}
