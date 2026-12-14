import Combine
import Foundation
import Sparkle
import Testing
@testable import Sobani

/// SparkleManagerのシングルトン一貫性・プロパティアクセスを検証するテスト
@Suite @MainActor struct SparkleManagerTests {

    /// sharedインスタンスが同一オブジェクトであることを検証
    @Test func sharedInstanceIsSingleton() {
        #expect(SparkleManager.shared === SparkleManager.shared)
    }

    /// checkForUpdatesActionが有効なSelectorを返すことを検証
    @Test func checkForUpdatesActionIsValidSelector() {
        let action = SparkleManager.shared.checkForUpdatesAction
        #expect(action == #selector(SparkleManager.checkForUpdates(_:)))
    }

    /// updaterTargetがSparkleManagerインスタンスであることを検証
    @Test func updaterTargetIsExpectedType() {
        let target = SparkleManager.shared.updaterTarget
        #expect(target is SparkleManager)
    }

    /// isInstallingUpdateの初期値がfalseであることを検証
    @Test func isInstallingUpdateDefaultsToFalse() {
        #expect(SparkleManager.shared.isInstallingUpdate == false)
    }

    /// canCheckForUpdatesがBoolを返すことを検証
    @Test func canCheckForUpdatesReturnsBool() {
        // canCheckForUpdates はUpdater起動前なので具体値は環境依存だが、呼び出し可能であることを確認
        _ = SparkleManager.shared.canCheckForUpdates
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

    /// checkForUpdatesActionがresponds(to:)で確認可能であることを検証
    @Test func checkForUpdatesActionIsResponded() {
        let action = SparkleManager.shared.checkForUpdatesAction
        #expect(SparkleManager.shared.responds(to: action))
    }

    /// supportsGentleScheduledUpdateRemindersがfalseであることを検証
    @Test func supportsGentleScheduledUpdateReminders() {
        #expect(SparkleManager.shared.supportsGentleScheduledUpdateReminders == false)
    }

    /// willInstallUpdateでisInstallingUpdateが同期的にtrueになることを検証
    /// （非同期だと同じランループ内の終了要求が applicationShouldTerminate で拒否されうる）
    @Test func willInstallUpdateSetsFlagSynchronously() {
        let manager = SparkleManager()
        let updater = SPUUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil),
            delegate: nil
        )
        #expect(!manager.isInstallingUpdate)

        manager.updater(updater, willInstallUpdate: SUAppcastItem.empty())

        #expect(manager.isInstallingUpdate)

        manager.updater(updater, didAbortWithError: CocoaError(.userCancelled))
        #expect(!manager.isInstallingUpdate)
        #expect(Bundle.main.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false)
    }
}
