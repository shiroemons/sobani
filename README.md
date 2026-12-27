# Sobani（そばに）

[![最新リリース][release-badge]][latest] [![CI][ci-badge]][ci] [![macOS 14 以降][macos-badge]](#インストール) [![Swift 6][swift-badge]](#開発) [![MIT License][license-badge]](#ライセンス)

[release-badge]: https://img.shields.io/github/v/release/shiroemons/sobani?logo=github
[latest]: https://github.com/shiroemons/sobani/releases/latest
[ci-badge]: https://github.com/shiroemons/sobani/actions/workflows/ci.yml/badge.svg?branch=main
[ci]: https://github.com/shiroemons/sobani/actions/workflows/ci.yml
[macos-badge]: https://img.shields.io/badge/macOS-14%2B-333333?logo=apple
[swift-badge]: https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white
[license-badge]: https://img.shields.io/badge/License-MIT-blue

Sobani は、お気に入りの写真や参考画像をほかのアプリの手前に表示できる、無料の macOS アプリです。透過 PNG をデスクトップに飾ったり、作業中の資料を横に並べたりできます。画像の下をクリックしたいときは、`Option + G` でゴーストモードに切り替えられます。

**[最新版をダウンロード][latest]** · [Homebrew でインストール](#インストール) · [操作ガイド](docs/guide/usage.md) · [公式サイト](https://xn--xckxf.jp/sobani/)

## スクリーンショット

<p align="center">
  <img src="docs/screenshots/sobani-first-launch.png" alt="初回起動時にマスコットと自分の画像から選ぶ画面" width="48%">
  <img src="docs/screenshots/sobani-first-launch-tips.png" alt="画像の横に表示される操作案内と選び直しボタン" width="43%">
</p>

## こんな使い方ができます

- **推しキャラのアクスタ風表示** — 透過PNGや背景除去で、推しをデスクトップに常駐。作業中もモチベーションアップ
- **デザイン・イラスト制作の参考画像** — 参考資料を最前面に固定して、アプリを切り替えずに確認
- **ペット・家族の写真** — お気に入りの写真をデジタルフォトフレームのように常時表示
- **配信・動画制作のオーバーレイ** — VTuber配信や動画制作で、画像素材を画面上に重ねて表示
- **学習・作業の資料表示** — 教材やチートシートを最前面に置いて、ながら学習・作業に

## 機能

- **最前面フローティングウィンドウ** — 透明な背景で画像を常に最前面に表示。全仮想デスクトップ対応
- **複数ウィンドウ** — 好きなだけ並べて表示。重ね順の管理、Option キー一括操作
- **直感的な操作** — ドラッグ移動、スクロールリサイズ、右クリックメニュー、ダブルクリックでフローティングツールバー
- **画像の管理** — PNG/JPEG/GIF/TIFF/HEIC 対応。登録・切り替え・デフォルト画像のカスタマイズ
- **[画像セット](docs/guide/usage.md#画像セット-タブ)** — 朝・昼・夜や日替わりのテンプレートで1枚ずつ自動表示。記念日の追加、画像ごとのサイズ調整と一括整列、カレンダーでの確認、ウィンドウ別の予定に対応
- **表示の調整** — 回転（0〜360°）、不透明度（10%〜100%）、左右反転をウィンドウごとに設定
- **画像の切り取り** — iPhone 写真アプリ風クロップエディタ。アスペクト比プリセット、傾き・パースペクティブ補正、Undo/Redo。非破壊編集
- **ゴーストモード** — ウィンドウをクリック透過にして半透明表示。Option+G で一括切り替え。不透明度のカスタマイズ可能
- **簡易背景除去** — 写真から被写体をワンクリック切り抜き（macOS 標準 Vision フレームワーク使用）
- **管理パネル** — ミニマップ上で画像をドラッグして移動。位置やサイズの数値入力、複数画像の不透明度の調整、ホットキーの変更にも対応
- **レイアウトプリセット** — ウィンドウ配置を保存・ワンクリック復元。Undo 付き削除
- **ウィンドウ状態の保持** — 画像ごとの位置・サイズ・回転・不透明度・ゴーストモードに加え、重ね順や表示・非表示も保存し、次回起動時に復元
- **画面復元** — スリープ復帰時や外部モニターの再接続時に画像の配置を復元。モニターの再接続はスリープ時間を除いて最大 5 分間待機
- **画面位置の診断ログ** — ウィンドウ位置の復元問題をデバッグするための診断ログ。JSONL/JSONエクスポート対応
- **アップデート** — Sparkle が新しいバージョンを自動で確認。インストールは確認画面から実行

## インストール

**macOS 14（Sonoma）以降**で動作します。Apple Silicon と Intel の両方に対応したユニバーサルアプリです。

### Homebrew（推奨）

```sh
brew install --cask shiroemons/tap/sobani
```

### 手動インストール

[最新リリース][latest]から、署名・公証済みのアプリをダウンロードできます。

- [DMG をダウンロード](https://github.com/shiroemons/sobani/releases/latest/download/Sobani-universal.dmg) — 開いて `Sobani.app` を「アプリケーション」フォルダにドラッグ
- [ZIP をダウンロード](https://github.com/shiroemons/sobani/releases/latest/download/Sobani-universal.zip) — 解凍して `Sobani.app` を「アプリケーション」フォルダに移動

### アップデート

メニューバーの Sobani アイコンから「更新を確認...」を選びます。Homebrew でインストールした場合は、次のコマンドでも更新できます。

```sh
brew upgrade --cask shiroemons/tap/sobani
```

## クイックスタート

1. `Sobani.app` を初めて起動したら、「マスコットで始める」をクリックします。自分の画像を使う場合は「自分の画像を選ぶ…」をクリックするか、選択画面に画像を1枚ドロップし、プレビューを確認して「この画像で始める」をクリックします。
2. 画像をドラッグして移動し、画像の上でスクロールして大きさを調整します。右クリックでメニューを開けます。画像を替えたいときは、横の案内で「選び直す」をクリックします。
3. 表示中の画像に別の画像をドロップすると、もう1枚追加できます。`Option` を押しながらドロップすると、元の画像を差し替えられます。

デフォルト画像をあとから変更するには、メニューバーの人型アイコンから「クイック設定」を開きます。操作に迷ったら、同じアイコンから「使い方ガイドを表示」を選んでください。

### よく使うショートカット

| 操作 | すべての画面 | 現在の画面のみ |
|---|---|---|
| 画像の表示・非表示を切り替える | `Option + H` | `Option + Shift + H` |
| ゴーストモードを切り替える | `Option + G` | `Option + Shift + G` |

ゴーストモード中はクリックが画像の下のアプリに届きます。もう一度同じキーを押すと解除できます。メニューバーの「設定…」からショートカットを変更できます。管理パネルでは `Command + ,` でも設定を開けます。

> 詳しい操作方法は [操作ガイド](docs/guide/usage.md) をご覧ください。

## 対応画像形式

PNG（推奨）・JPEG / JPG・GIF・TIFF・HEIC

> スマホ写真（JPEG/HEIC）もそのまま使えます。背景を消したい場合は右クリック →「背景を除去」でワンクリック切り抜き。透過 PNG なら背景なしの最前面表示に。

## ドキュメント

詳細なガイドを `docs/guide/` に用意しています。

### ユーザー向け

- [操作ガイド](docs/guide/usage.md) — メニュー構造、画像管理、調整パネル、ゴーストモード、クロップエディタ
- [アップデートと画面復元](docs/guide/update-and-restore.md) — 自動アップデートの仕組み、モニター復元
- [トラブルシューティング](docs/guide/troubleshooting.md) — ログの確認方法と問題解決

### 開発者向け

- [アーキテクチャ](docs/guide/architecture.md) — コンポーネント関係、ライフサイクル、ウィンドウ構造
- [データフロー](docs/guide/data-flow.md) — ウィンドウ状態の保存・復元、画像管理のデータの流れ

## 開発

macOS 26 以降の SDK を含む Xcode と [SwiftLint](https://github.com/realm/SwiftLint)（`brew install swiftlint`）を使用します。アプリは macOS 14 以降で動作します。

```sh
# Developer ID 署名を省略してローカルでビルド
SKIP_CODESIGN=1 ./build.sh

# テストとカバレッジ計測
./test-coverage.sh
```

## SNSで共有

Sobaniを使っている様子をぜひSNSでシェアしてください！

- **#SobaniApp** — アプリの感想やスクリーンショットに
- **#デスクトップアクスタ** — 推しキャラのアクスタ風表示に
- **#SobaniDesktop** — あなたのデスクトップを見せてください

## ライセンス

本プロジェクトのソースコードは [MIT License](https://opensource.org/licenses/MIT) のもとで公開されています。
