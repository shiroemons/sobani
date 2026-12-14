import Foundation

enum FormatUtils {
    /// 不透明度（0–1）をパーセント文字列に変換（例: 0.75 → "75%"）
    static func formatOpacity(_ opacity: CGFloat) -> String {
        guard opacity.isFinite else { return "0%" }
        let percent = integerString(opacity * 100)
        return percent.isEmpty ? "0%" : "\(percent)%"
    }

    /// 幅と高さを "W×H px" 形式の文字列に変換（例: 400×300 px）
    static func formatDimensions(width: CGFloat, height: CGFloat) -> String {
        "\(integerString(width, rule: .towardZero))×\(integerString(height, rule: .towardZero)) px"
    }

    /// 数値を整数の文字列にする。非有限値や `Int` の範囲外は空文字を返す（`Int(_:)` のトラップを避ける）。
    static func integerString(
        _ value: CGFloat,
        rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero
    ) -> String {
        Int(exactly: value.rounded(rule)).map(String.init) ?? ""
    }

    /// テキスト入力を有限の数値に変換する（前後の空白は無視）。
    /// 数値でない・非有限・絶対値が `maxMagnitude` を超える場合は nil。
    static func parseFiniteNumber(
        _ text: String,
        maxMagnitude: CGFloat = AppConstants.maxNumericInputMagnitude
    ) -> CGFloat? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)),
              value.isFinite, abs(value) <= maxMagnitude else { return nil }
        return CGFloat(value)
    }
}
