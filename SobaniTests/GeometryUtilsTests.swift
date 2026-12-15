import AppKit
import Testing
@testable import Sobani

/// 回転バウンディングボックス計算と角度正規化の正確性を検証するテスト
@Suite @MainActor struct GeometryUtilsTests {
    @Test func screenLookupUsesTheCurrentMainScreenOnlyWhenNoCandidateMatches() throws {
        let screen = try #require(NSScreen.screens.first)
        #expect(NSScreen.orMain(screen) === screen)
        #expect(NSScreen.orMain(nil) === NSScreen.main)
        let unknown = ScreenInfo(frame: screen.frame, displayID: nil, isMain: false)
        #expect(unknown.displayID == AppConstants.unknownDisplayID)
        #expect(unknown.displayUUID == nil)
        #expect(ScreenInfo.mainFrame(from: [unknown]) == screen.frame)
        let info = ScreenInfo.current()
        #expect(info.map(\.frame) == NSScreen.screens.map(\.frame))
        #expect(info.first(where: \.isMain)?.frame == NSScreen.main?.frame)
    }

    @Test func mainFrameUsesPrimaryThenFirstThenFallback() {
        let left = ScreenInfo(frame: CGRect(x: -800, y: 0, width: 800, height: 600), displayID: 2, isMain: false)
        let primary = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), displayID: 1, isMain: true)
        #expect(ScreenInfo.mainFrame(from: [left, primary]) == primary.frame)
        #expect(ScreenInfo.mainFrame(from: [left]) == left.frame)
        #expect(ScreenInfo.mainFrame(from: []) == CGRect(origin: .zero, size: AppConstants.fallbackScreenSize))
    }

    @Test func auxiliaryPanelStaysOnNegativeCoordinateDisplay() {
        let screen = CGRect(x: -800, y: -100, width: 800, height: 600)
        func origin(_ window: CGRect, height: CGFloat = 200) -> CGPoint {
            NSPanel.auxiliaryPanelOrigin(near: window, panelSize: CGSize(width: 200, height: height), gap: 10, screenFrame: screen)
        }
        #expect(origin(CGRect(x: -780, y: -100, width: 80, height: 80)) == CGPoint(x: -690, y: -100))
        #expect(origin(CGRect(x: -100, y: 400, width: 80, height: 80)) == CGPoint(x: -310, y: 300))
        #expect(origin(screen) == CGPoint(x: -500, y: 100))
        #expect(origin(screen, height: 700) == CGPoint(x: -500, y: -200))
    }

    @Test func aspectRatioRejectsInvalidAndOverflowingDimensions() {
        #expect(GeometryUtils.aspectRatio(of: CGSize(width: 3, height: 2)) == 1.5)
        for size in [
            CGSize.zero, CGSize(width: -1, height: -2), CGSize(width: CGFloat.nan, height: 1),
            CGSize(width: 1, height: CGFloat.infinity),
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: 0.5),
            CGSize(width: CGFloat.leastNonzeroMagnitude, height: 2)
        ] {
            #expect(GeometryUtils.aspectRatio(of: size) == nil)
            #expect(AspectRatioPreset.original.ratio(forImageSize: size) == nil)
        }
    }

    @Test func normalizeAngleCanonicalZero() {
        for angle in [CGFloat.nan, .infinity, -360, -.leastNonzeroMagnitude] {
            let normalized = GeometryUtils.normalizeAngle(angle)
            #expect(normalized == 0)
            #expect(normalized.sign == .plus)
        }
    }

    // MARK: - rotatedBoundingBox Parameterized Tests

    /// 基本角度(0, 90, 180, 270度)でバウンディングボックスが正しいことを検証
    @Test(arguments: [
        (0.0, 100.0, 50.0, 100.0, 50.0),
        (90.0, 100.0, 50.0, 50.0, 100.0),
        (180.0, 100.0, 50.0, 100.0, 50.0),
        (270.0, 100.0, 50.0, 50.0, 100.0),
    ])
    func rotatedBoundingBox_BasicAngles(
        angle: Double, width: Double, height: Double, expectedWidth: Double, expectedHeight: Double
    ) {
        let size = GeometryUtils.rotatedBoundingBox(
            width: CGFloat(width), height: CGFloat(height), angleDegrees: CGFloat(angle)
        )
        #expect(abs(size.width - CGFloat(expectedWidth)) < AppConstants.floatingPointTolerance)
        #expect(abs(size.height - CGFloat(expectedHeight)) < AppConstants.floatingPointTolerance)
    }

    /// 正方形の45度回転で対角線長のバウンディングボックスになることを検証
    @Test func rotatedBoundingBox_45Degrees() {
        let size = GeometryUtils.rotatedBoundingBox(width: 100, height: 100, angleDegrees: 45)
        let expected = 100 * sqrt(2.0)
        #expect(abs(size.width - expected) < AppConstants.floatingPointTolerance)
        #expect(abs(size.height - expected) < AppConstants.floatingPointTolerance)
    }

    /// 非正方形の45度回転でバウンディングボックスが正しく計算されることを検証
    @Test func rotatedBoundingBox_45Degrees_NonSquare() {
        let size = GeometryUtils.rotatedBoundingBox(width: 200, height: 100, angleDegrees: 45)
        #expect(abs(size.width - 212.13) < AppConstants.floatingPointTolerance)
        #expect(abs(size.height - 212.13) < AppConstants.floatingPointTolerance)
    }

    /// 負の角度と正の角度で同じバウンディングボックスになることを検証
    @Test func rotatedBoundingBox_NegativeAngle() {
        let positive = GeometryUtils.rotatedBoundingBox(width: 100, height: 50, angleDegrees: 30)
        let negative = GeometryUtils.rotatedBoundingBox(width: 100, height: 50, angleDegrees: -30)
        #expect(abs(positive.width - negative.width) < AppConstants.floatingPointTolerance)
        #expect(abs(positive.height - negative.height) < AppConstants.floatingPointTolerance)
    }

    // MARK: - normalizeAngle Parameterized Tests

    /// 各種角度が正しく0-359度の範囲に正規化されることを検証
    @Test(arguments: [
        (0.0, 0.0), (45.0, 45.0), (359.0, 359.0),
        (-90.0, 270.0), (-360.0, 0.0), (-1.0, 359.0),
        (360.0, 0.0), (450.0, 90.0), (720.0, 0.0),
        (-720.0, 0.0), (-270.0, 90.0),
    ])
    func normalizeAngle_MultipleAngles(input: Double, expected: Double) {
        #expect(
            abs(GeometryUtils.normalizeAngle(CGFloat(input)) - CGFloat(expected))
                < AppConstants.floatingPointTolerance
        )
    }

    // MARK: - isApproximatelyZero Tests

    @Test func isApproximatelyZero_ExactlyZero() {
        #expect(GeometryUtils.isApproximatelyZero(0.0))
    }

    @Test func isApproximatelyZero_WithinTolerance() {
        #expect(GeometryUtils.isApproximatelyZero(0.005))
        #expect(GeometryUtils.isApproximatelyZero(-0.005))
    }

    @Test func isApproximatelyZero_AtToleranceBoundary() {
        #expect(!GeometryUtils.isApproximatelyZero(AppConstants.floatingPointTolerance))
        #expect(!GeometryUtils.isApproximatelyZero(-AppConstants.floatingPointTolerance))
    }

    @Test func isApproximatelyZero_BeyondTolerance() {
        #expect(!GeometryUtils.isApproximatelyZero(0.1))
        #expect(!GeometryUtils.isApproximatelyZero(-0.1))
    }

    // MARK: - isApproximatelyEqual Tests

    @Test func isApproximatelyEqual_SameValues() {
        #expect(GeometryUtils.isApproximatelyEqual(1.0, 1.0))
        #expect(GeometryUtils.isApproximatelyEqual(0.0, 0.0))
        #expect(GeometryUtils.isApproximatelyEqual(-5.0, -5.0))
    }

    @Test func isApproximatelyEqual_WithinTolerance() {
        #expect(GeometryUtils.isApproximatelyEqual(1.0, 1.005))
        #expect(GeometryUtils.isApproximatelyEqual(1.005, 1.0))
    }

    @Test func isApproximatelyEqual_AtToleranceBoundary() {
        #expect(!GeometryUtils.isApproximatelyEqual(0.0, AppConstants.floatingPointTolerance))
        #expect(!GeometryUtils.isApproximatelyEqual(AppConstants.floatingPointTolerance, 0.0))
    }

    @Test func isApproximatelyEqual_BeyondTolerance() {
        #expect(!GeometryUtils.isApproximatelyEqual(1.0, 1.1))
        #expect(!GeometryUtils.isApproximatelyEqual(1.0, 2.0))
    }

    // MARK: - centeredOrigin / downscaleFactor

    /// 中央配置がコンテナの原点オフセット（負の座標のサブディスプレイ）を考慮することを検証
    @Test func centeredOriginRespectsContainerOrigin() {
        let origin = GeometryUtils.centeredOrigin(
            size: CGSize(width: 200, height: 100),
            in: CGRect(x: -2560, y: 0, width: 2560, height: 1440)
        )
        #expect(abs(origin.x - (-1380)) < AppConstants.floatingPointTolerance)
        #expect(abs(origin.y - 670) < AppConstants.floatingPointTolerance)
    }

    /// 長辺が上限を超えるときだけ縮小率を返し、拡大はしないことを検証
    @Test(arguments: [
        (CGSize(width: 4096, height: 1024), 2048.0, 0.5),
        (CGSize(width: 1000, height: 3000), 1500.0, 0.5),
        (CGSize(width: 1024, height: 512), 2048.0, 1.0),
        (CGSize(width: 2048, height: 2048), 2048.0, 1.0),
        (CGSize.zero, 2048.0, 1.0),
    ])
    func downscaleFactor(size: CGSize, maxDimension: CGFloat, expected: CGFloat) {
        let factor = GeometryUtils.downscaleFactor(for: size, maxDimension: maxDimension)
        #expect(abs(factor - expected) < AppConstants.floatingPointTolerance)
    }
}
