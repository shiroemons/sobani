# Liquid Glass の画面別対応表と導入計画

「設定…」→「外観」の「Liquid Glass を使う」で、Sobani 独自の画面をまとめて切り替える。
macOS 標準の画面はシステムの外観に従う。
操作手順は[操作ガイド](usage.md)を参照。

## オンとオフで変わるところ

macOS 26 以降では初期値をオンとし、新規利用者とアップデートした利用者に同じ外観を提供する。
オフにすると、Sobani が追加した効果を外す。標準部品には OS 側の効果が残る場合がある。

| 場所 | オンのとき | オフのとき |
| --- | --- | --- |
| 設定 | タイトルまで連続した背景。フォームには標準のスイッチや入力欄を使用 | 標準のウィンドウ背景 |
| 管理パネル共通 | タイトルまで連続した背景に現在のタブ名を表示 | 標準背景。タイトルと選択を維持 |
| 管理画面 | 一覧、詳細、ミニマップの各領域に標準マテリアルを適用 | 通常の区切りと背景 |
| 表示画像管理 | 一括操作と画像追加のボタンに適用 | 現在のアイコンボタン |
| レイアウト管理 | 一覧上部の保存と新規作成に適用 | 現在のアイコンボタン |
| 登録済み画像管理 | 一覧上部の追加ボタンに適用 | 現在のアイコンボタン |
| ログ | 検索と操作を一列のガラスバーにまとめ、一覧と詳細は標準マテリアルで区切る | 操作と検索の二段表示 |
| 画像追加ポップオーバー | 本文に標準マテリアル、新規追加にガラスボタン | 不透明な本文と通常のボタン |
| レイアウト名の入力シート | 本文に標準マテリアル、操作にガラスボタン | 不透明な本文と標準ボタン |
| ログの説明ポップオーバー | 本文に標準マテリアル | 不透明な本文 |
| 使い方ガイド | 全ページ共通の半透明背景とガラスボタン | 標準背景と通常のボタン |
| 表示の調整 | 半透明背景とリセット用のガラスボタン | 標準背景と通常のボタン |
| 切り取り編集 | タイトルと上下の操作部を透かし、上部の操作にガラスを適用 | 明暗に応じた不透明な背景 |
| フローティングメニュー | メニュー全体に一枚のガラスを使い、小さな文字の背後を補正 | 不透明な背景 |
| メニュー横の画像プレビュー | 画像の背面と余白に共通の半透明背景 | 標準背景 |
| デスクトップの画像・編集キャンバス | 画像、透明度、切り取り範囲、編集履歴を維持 | 同左 |
| ステータスメニュー・クイック設定・右クリックメニュー | macOS 標準 | macOS 標準 |
| ファイル選択・保存・確認・警告・アプリ情報 | macOS 標準 | macOS 標準 |
| 更新確認・インストール | Sparkle の標準画面 | Sparkle の標準画面 |

タイトルバーとサイドバーの外観は macOS に任せ、アプリが加える Liquid Glass は操作部に限る。
本文やプレビュー画像には直接効果をかけない。
効果の切り替えはデスクトップ上の画像ウィンドウ、ゴーストモードの不透明度、メニューバーには影響させない。

### 管理パネルの配色

操作部と[サイドバー][sidebars]には macOS のアクセントカラーを使い、項目ごとの装飾色は加えない。
選択中のタブは背景と太字で示す。選択行の文字色はフォーカスに合わせてシステムが調整する。
設定の見出しは単色の線画を使う。警告は記号と文言で伝え、削除にはシステムの破壊的操作の役割を指定する。
背景の色は背後のウィンドウや壁紙に応じて変わる。タイトル付近では白または黒の半透明の層を少し濃くし、本文へ向かって徐々に薄くする。
[AppKit のウィンドウ背後のぼかし][backdrop]を背景にだけ適用し、文字や画像、操作部は透過させない。
ダークモードでは背後が白い場合にも標準のタイトルを読みやすくするため、背景の明るさを抑える。

### 対応環境とアクセシビリティ

- 最低対応は macOS 14 のまま。macOS 14・15 では新しい配色を使い、ガラス効果のスイッチは表示しない。
- macOS の「透明度を下げる」が有効なら、追加効果を休止して不透明な背景を確保する。
  スイッチには保存値を表示したまま、休止理由を添える。システム設定を戻すと選択が再び反映される。
- コントラストを上げる設定では背後の色を取り込まず、標準のウィンドウ背景を使う。
- ライトとダークは macOS の外観に従う。旧バージョンで指定したテーマの保存値は削除せず、外観には適用しない。

## 調査結果と設計の根拠

管理パネルは `ManagementPanelController.swift` が再利用する `NSPanel` に、
`NSHostingController` で SwiftUI の `ManagementPanelView` を載せている。
設定は [Apple の設定画面の指針][settings]に合わせて「Sobani の設定」という単一の設定ウィンドウにまとめる。
メニューバー専用アプリのため、ステータスメニューに「設定…」を置き、従来の直接操作は「クイック設定」に残す。
管理パネルのサイドバーと `Command+,` からも同じウィンドウを開く。選択中のタブは維持する。

- [Apple の導入ガイド][adoption]と[macOS の解説][mac]によると、新しい SDK でビルドすると対応する標準部品は自動で新しい外観になる。
  [サイドバーの指針][sidebars]に沿い、ログを他のタブと同じ選択リストに入れ、下端に操作を固定しない。
- [スイッチの指針][toggles]に従い、単一の設定にはミニサイズ、ホットキー全体の有効化には標準サイズを使う。
- [アクセシビリティの指針][accessibility]に沿い、効果を休止した理由をスイッチの説明にも反映する。
- [互換性キー][compatibility]はアプリ全体のビルド設定で、macOS 27 SDK 以降でビルドすると無視される。
  パネル内で切り替える用途には使えない。オフでも OS 標準のガラス表現は残り得る。
- [Human Interface Guidelines][materials] に沿い、本文には標準マテリアルを使う。
  [カスタムビューの指針][custom]に従い、表示画像管理とレイアウト管理の隣接するボタンを `GlassEffectContainer` でまとめる。
- Apple の[配色の指針][color]と[ツールバーの指針][toolbars]に沿い、タイトルに独自のガラス装飾を重ねない。
  [ダークモードの指針][dark]を参考に、明暗両方で小さな文字と背景のコントラスト比を 4.5:1 以上、目標を 7:1 とする。
- ビルドには macOS 26 SDK 以降が必要。ローカルの macOS 27.3 SDK で `GlassButtonStyle`、
  `glassEffect`、`GlassEffectContainer` が macOS 26 以降で利用可能なことを確認した。
  CI はランナー標準の Xcode を使い、リリースではインストール済みの最新の正式版を選ぶ。

## 実装の進め方

1. **操作の優先度を示す。** `WindowListView.swift` の一括操作と画像の追加には標準の[ガラスボタン][button]を使う。
   設定のスイッチには効果の範囲を示す説明を添える。
2. **設定を保存して共有する。** `Constants.swift` に保存キーを定義し、初期値は `PanelGlass.storage(in:)` に集約する。
   独自画面では同じキーと設定ストアを指定した [`@AppStorage`][storage] を使う。
   「外観」の言語の下にスイッチを置き、ラベルと説明を `Localizable.xcstrings` に日英で追加する。
   保存と再表示をテストし、システムの外観や別の設定ストアに変更が及ばないことを確かめる。
3. **管理パネルと設定ウィンドウに反映する。** 親ビューで保存値とシステム設定
   [`accessibilityReduceTransparency`][transparency] から実際に使う外観を決め、
   `PanelGlass` の状態（オフ・有効・一時停止）を SwiftUI の環境値で子ビューに渡す。
   `SharedViews.swift` の共通修飾子で `if #available(macOS 26, *)` を使い、新 API の参照を分離する。
   パネルの再生成や `languageRefreshId` の変更を避け、切り替え前後で選択とスクロール位置を確認する。
4. **各タブに展開する。** `ToolbarIconButton` を通じて表示画像・レイアウト・登録済み画像の各一覧に適用する。
   設定フォーム内の更新確認は標準のボタンとし、更新確認の可否に連動させる。
   `PositionLogView.swift` では検索と操作群をまとめて `glassEffect` を適用し、オンの間は既存の `.bar` 背景を外す。
   オフ時はログのバー背景を戻す。メニューと削除確認の動作を検証する。
5. **AppKit の独自パネルに反映する。** `NSPanel+FloatingConfig.swift` で操作部の背面に共通背景を配置する。
   ガイドと表示の調整には [AppKit のガラスボタン][bezel]、編集操作には [NSGlassEffectView][glass-view] を使う。
   画面を再生成せず、入力中の値や取り消し履歴を保つ。画像の不透明度や描画処理には設定を渡さない。
6. **回帰確認と利用ガイドの更新を行う。** 下記の検証後に `usage.md` の「外観」に対応 OS、切り替え範囲、休止条件を記載する。
   標準幅と最小サイズの設定画面、管理パネルのログ画面を操作ガイドに掲載する。

## 完了条件

- Swift Testing で初期値、オンとオフの保存、再起動相当の読み直し、別セッションとの分離、透明度設定の優先と解除を検証する。
- `SettingsViewTests.swift` のスイッチが常に 3 個という前提や並び順への依存を解消する。
  操作対象を識別できるようにし、既存の言語・外観の継承、ログイン、スナップ、ホットキーの検証も維持する。
- macOS 26・27 で切り替え直後、タブ移動後、パネル再表示後に表のとおり描画される。
  macOS 14・15 では従来どおり操作できる。確認できなかった OS は検証結果に明記する。
- 設定の幅 420〜780 pt と管理パネルの幅 1200 pt 以上で、日英、ライト・ダーク、コントラストを上げた状態を確認する。
  キーボード操作、VoiceOver の読み上げ、無効なボタンの判別、画像追加のポップオーバーに支障がない。
- 各段階でビルド後に対象テストと SwiftLint を実行する。最終版で全体テストと共有ロジックのカバレッジを確認する。
  一覧スクロールとパネルのリサイズで描画の引っかかりが増えた場合は Instruments で比較する。

## Apple の指針との照合結果

macOS 27.2.1 で設定、管理パネル、ログ画面を確認した。
使い方ガイド、表示の調整、切り取り編集、フローティングメニュー、画像プレビューでも、ライトとダークでオンとオフを比較した。
設定変更前後の入力値、画像の透明度、プレビューの画像と表示位置、切り取り範囲と取り消し操作をテストで確認した。

| 指針 | 実装と確認内容 |
| --- | --- |
| [設定][settings] | 単一画面のためタイトルは「Sobani の設定」。最小化と拡大を無効にし、管理パネルとメニューから同じウィンドウを開く。 |
| [サイドバー][sidebars]・[配色][color] | 記号には共通のアクセントカラーを使う。ログも標準の選択背景と太字で示し、「設定…」を開いても選択を保つ。 |
| [素材][materials]・[ツールバー][toolbars] | ガラスは操作部に使い、本文や画像と区別する。ウィンドウの背景だけをタイトルまで広げる。 |
| [ダークモード][dark] | システムの外観に追従する。旧テーマを保存した状態で両ウィンドウがアプリの外観を継承することをテストした。 |
| [スイッチ][toggles]・[アクセシビリティ][accessibility] | 設定スイッチの表示名とアクセシビリティラベルの一致、透明度を下げた場合の説明と保存値をテストした。 |

設定は日英で幅 420、480、560、640、780 pt、ログは幅 1200、1440、1680 pt で表示を確認した。
設定は 420 × 360 pt で末尾までスクロールし、タイトルと本文が重ならないことを確認した。
設定の最小幅では、明暗それぞれの高コントラスト用の外観も指定して確認した。

下表は標準の青いアクセントカラーを使い、青から紫、オレンジに変化するテスト用ウィンドウを背後に置いた測定例。
元の画面キャプチャを sRGB に変換し、文字と背景を含む領域の最大・最小相対輝度から概算した。
すべての壁紙やアクセントカラーでの最小値を保証するものではない。

| 文字 | ライト | ダーク |
| --- | --- | --- |
| サイドバーの選択行「ログ」 | 5.44:1 | 6.26:1 |
| 「ログ記録をオンにする」 | 10.65:1 | 6.90:1 |
| Liquid Glass の説明 | 10.77:1 | 6.77:1 |
| 設定のタイトル | 5.62:1 | 6.32:1 |

数値はウィンドウがアクティブなときの測定例。非アクティブ時には macOS が標準タイトルを薄く表示する。
背景を黒一色にしたライト表示と白一色にしたダーク表示で、設定のタイトルはそれぞれ 5.11:1 と 4.80:1 だった。

macOS 14・15・26 での実機動作と VoiceOver の音声読み上げは未確認。

[settings]: https://developer.apple.com/design/human-interface-guidelines/settings
[bezel]: https://developer.apple.com/documentation/appkit/nsbutton/bezelstyle-swift.enum/glass
[glass-view]: https://developer.apple.com/documentation/appkit/nsglasseffectview
[backdrop]: https://developer.apple.com/documentation/appkit/nsvisualeffectview
[adoption]: https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
[mac]: https://developer.apple.com/videos/play/wwdc2025/310/
[compatibility]: https://developer.apple.com/documentation/bundleresources/information-property-list/uidesignrequirescompatibility
[materials]: https://developer.apple.com/design/human-interface-guidelines/materials
[color]: https://developer.apple.com/design/human-interface-guidelines/color
[dark]: https://developer.apple.com/design/human-interface-guidelines/dark-mode
[custom]: https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views
[button]: https://developer.apple.com/documentation/swiftui/glassbuttonstyle
[storage]: https://developer.apple.com/documentation/swiftui/appstorage
[transparency]: https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducetransparency
[sidebars]: https://developer.apple.com/design/human-interface-guidelines/sidebars
[toolbars]: https://developer.apple.com/design/human-interface-guidelines/toolbars
[toggles]: https://developer.apple.com/design/human-interface-guidelines/toggles
[accessibility]: https://developer.apple.com/design/human-interface-guidelines/accessibility
