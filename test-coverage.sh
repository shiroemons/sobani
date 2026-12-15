#!/bin/bash
# テストカバレッジ計測スクリプト
set -e
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TMP_DIR="$SCRIPT_DIR/tmp"
XCRESULT="$TMP_DIR/test-result.xcresult"
COVERAGE_JSON="$TMP_DIR/coverage-report.json"
COVERAGE_DETAILS="$TMP_DIR/coverage-details.json"
TEST_LOG="$TMP_DIR/xcodebuild-test.log"

# tmp ディレクトリ準備
mkdir -p "$TMP_DIR"
rm -rf "$XCRESULT"

# テスト実行（カバレッジ有効）
echo "🧪 テスト実行中..."
TEST_EXIT_CODE=0
xcodebuild test \
  -project "$SCRIPT_DIR/Sobani.xcodeproj" \
  -scheme Sobani \
  -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED="${CODE_SIGNING_ALLOWED:-YES}" \
  SOBANI_SWIFTLINT_COMPLETED="${SOBANI_SWIFTLINT_COMPLETED:-NO}" \
  -enableCodeCoverage YES \
  -resultBundlePath "$XCRESULT" \
  2>&1 | tee "$TEST_LOG" || TEST_EXIT_CODE=$?

# テスト失敗チェック
if [ "$TEST_EXIT_CODE" -ne 0 ] || grep -q "TEST.*FAILED" "$TEST_LOG" 2>/dev/null; then
  echo ""
  echo "⚠️  テスト失敗あり:"
  grep -E "error:|TEST.*FAILED|Executed.*with.*failure|Test run with" "$TEST_LOG" || true
  echo ""
  exit $(( TEST_EXIT_CODE != 0 ? TEST_EXIT_CODE : 1 ))
fi

# カバレッジレポート生成
echo "📊 カバレッジレポート生成中..."
COVERAGE_TMP=$(mktemp "$TMP_DIR/coverage-report.XXXXXX")
trap 'rm -f "$COVERAGE_TMP"' EXIT
xcrun xccov view --report --json "$XCRESULT" > "$COVERAGE_TMP"

# 従来の参考値だけに適用する。100% の達成判定とファイル一覧には UI も含める。
EXCLUDE_UI_FILES=(
  "main.swift"
  "AppDelegate.swift"
  "AppDelegate+StatusBarMenu.swift"
  "AppDelegate+LayoutPreset.swift"
  "AppDelegate+ScreenRestoration.swift"
  "AppDelegate+Services.swift"
  "ImageWindow.swift"
  "ImageWindow+OtherSubmenu.swift"
  "DraggableImageView.swift"
  "AdjustmentPanelController.swift"
  "FloatingMenuController.swift"
  "OnboardingWindowController.swift"
  "ImagePreviewPanel.swift"
  "CropEditorToolbarView.swift"
  "CropEditorPanelController.swift"
  "CropEditorCanvasView.swift"
  "AspectRatioSelectorView.swift"
  "StraightenSliderView.swift"
  "NSPanel+FloatingConfig.swift"
  "NSMenu+RegisteredImages.swift"
  "AlertFactory.swift"
  "UnconstrainedWindow.swift"
)

# jq用の除外フィルタを構築
EXCLUDE_FILTER=$(printf '"%s",' "${EXCLUDE_UI_FILES[@]}")
EXCLUDE_FILTER="[${EXCLUDE_FILTER%,}]"

# サマリー表示
jq -er --argjson exclude "$EXCLUDE_FILTER" '
  def percent($covered; $total):
    if $total == 0 then "—"
    elif $covered == $total then "100%"
    elif $covered / $total >= 0.9995 then "99.9%超"
    else "\($covered / $total * 1000 | round / 10)%" end;
  def summary($label; $covered; $total):
    if ($total | type) != "number" or $total <= 0 then error($label + "の実行可能行がありません")
    elif ($covered | type) != "number" or $covered < 0 or $covered > $total then error($label + "の通過行数が不正です")
    else "\($label): \(percent($covered; $total)) (\($covered)/\($total) lines)" end;
  def file_summary($label): summary($label; map(.coveredLines) | add; map(.executableLines) | add);
  [.targets[] | select(.name == "Sobani.app")] |
  if length == 1 then .[0] else error("Sobani.app ターゲットが1件必要です。検出数: \(length)") end |
  summary("📊 全体カバレッジ"; .coveredLines; .executableLines),
  (if .coveredLines == .executableLines then "🎯 全体の行カバレッジ 100% 達成"
   else "🎯 全体の行カバレッジ 100% まで残り \(.executableLines - .coveredLines) 行" end),
  (.files | map(select(.name | test("^(AppDelegate\\+ScreenRestoration|ScreenRestoration.*|WindowStateManager|LayoutPresetManager|CropGeometry.*|CropImageProcessor)\\.swift$"))) |
    file_summary("🎯 復元・プリセット保存・クロップ計算")),
  (.files | map(select(.name as $n | $exclude | index($n) | not)) |
    file_summary("参考値（UI系ファイルを除く）")),
  "ファイル（UIを含む）\t未通過行\tカバレッジ\t通過行/実行可能行",
  (.files | sort_by(.coveredLines - .executableLines, .name) | .[] |
    [.name, (.executableLines - .coveredLines), percent(.coveredLines; .executableLines),
     "\(.coveredLines)/\(.executableLines)\(if .lineCoverage < 0.3 then " ⚠️" else "" end)"] | @tsv)
' "$COVERAGE_TMP"
mv "$COVERAGE_TMP" "$COVERAGE_JSON"

# 既存の計測結果から生成し、詳細の取得にテストを再実行しない。
xcrun xccov view --archive --json "$XCRESULT" |
  jq -e --slurpfile report "$COVERAGE_JSON" -f "$SCRIPT_DIR/coverage-details.jq" > "$COVERAGE_DETAILS"
jq -er '
  "未通過箇所（ソース行と関数の開始行）",
  (.files[] | select(.coveredLines < .executableLines) |
    "\(.path) 未通過行: \(.uncoveredLines | if length == 0 then "行情報なし" else join(", ") end)",
    (.functions[] | select(.coveredLines < .executableLines) |
      "  L\(.lineNumber) \(.name)（未通過 \(.executableLines - .coveredLines) 行）"))
' "$COVERAGE_DETAILS"

echo ""
echo "✅ カバレッジレポート完了"
echo "📍 ログ: $TEST_LOG"
echo "📍 レポート: $COVERAGE_JSON"
