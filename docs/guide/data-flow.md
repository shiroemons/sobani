# データの流れ

Sobani のデータ永続化とファイル管理の仕組みを解説します。

[← 目次](README.md)

---

## 保存先一覧

すべての永続化データは以下のディレクトリに格納されます。

```
~/Library/Application Support/Sobani/
├── images/                      # 登録済み画像
│   ├── foo.png
│   └── bar.jpg
├── default.png                  # カスタムデフォルト画像（任意）
├── image_sets.json              # 画像セットの構成・画像ごとの調整・予定
├── window_states.json           # ウィンドウ状態（自動生成）
├── pending_restorations.json    # 画面復元待ちキュー（自動生成・一時的）
├── position_log.jsonl           # 画面位置の診断ログ（有効時のみ生成）
└── layouts/                     # レイアウトプリセット（プリセットごとに1つのJSONファイル）
```

| ファイル / ディレクトリ | 管理クラス | 説明 |
|---|---|---|
| `images/` | `ImageManager` | ユーザーが登録した画像を保持する |
| `image_sets.json` | `ImageSetLibrary` | 登録画像のファイル名、セット内の識別子、表示枠、調整値、予定、シャッフルのシードを保存する |
| `default.png` | `ImageManager` | カスタムデフォルト画像。存在しない場合は内蔵の `default_image` アセットを使用 |
| `window_states.json` | `WindowStateManager` | 終了時にウィンドウの位置・サイズ・状態を保存し、次回起動時に復元する |
| `pending_restorations.json` | `ScreenRestorationManager` | モニター切断・スリープ後の復元待ちキュー。復元完了後は削除される |
| `position_log.jsonl` | `PositionLogger` | 画面位置の診断ログ。JSONL形式でイベントごとに1行。有効時のみ生成される |
| `layouts/` | `LayoutPresetManager` | レイアウトプリセット。プリセットごとに1つのJSONファイルを保持する |

画像セットを表示しているウィンドウでは、`WindowState.playback` にセットの識別子、一時停止中の画像、個別の予定・演出・選択設定を保存します。通常の画像ではこの項目を省略します。起動・レイアウトの適用・スリープ復帰時には現在日時から表示画像を選びます。一時停止中は保存した画像を優先します。

セットの編集と表示には同じ登録画像を使用します。書き出した `.sobaniset` ファイルには画像データも含まれます。読み込み時は画像を登録し直し、同名のファイルがあれば自動で別名を付けます。

---

## ウィンドウ状態の保存・復元

### WindowState の構造

`WindowStateManager` が扱う `WindowState` 構造体のフィールドは以下のとおりです。

| フィールド | 型 | 説明 | デフォルト |
|---|---|---|---|
| `imageName` | `String` | 画像名（`"default"` または登録名） | — |
| `originX` | `CGFloat` | 画像領域の左下 X 座標（ウィンドウ中心と画像サイズから算出） | — |
| `originY` | `CGFloat` | 画像領域の左下 Y 座標（ウィンドウ中心と画像サイズから算出） | — |
| `width` | `CGFloat` | 表示中の画像幅 | — |
| `height` | `CGFloat` | 表示中の画像高さ | — |
| `isFlippedHorizontally` | `Bool` | 左右反転状態 | `false` |
| `rotationAngle` | `CGFloat` | 回転角度（0–360°） | `0` |
| `opacityLevel` | `CGFloat` | 不透明度（0.1–1.0） | `1.0` |
| `windowId` | `Int` | ウィンドウ識別子（旧バージョン互換用デフォルト 0） | `0` |
| `cropRect` | `CropRect?` | クロップ状態（詳細は下記の CropRect 構造体を参照）、nilはクロップなし | `nil` |
| `isGhostMode` | `Bool` | ゴーストモード（クリックスルー）の状態 | `false` |
| `customGhostAlpha` | `CGFloat?` | ゴーストモード個別不透明度（nilはグローバル設定に従う） | `nil` |
| `isHidden` | `Bool` | ウィンドウ非表示状態（一時的な非表示操作時の保存用） | `false` |

> **注**: `cropRect` は `decodeIfPresent` を使用してデコードされるため、cropRectフィールドが無い既存JSONも正常に読み込み可能です（後方互換性）。

> **注**: `isGhostMode` と `customGhostAlpha` も `decodeIfPresent` でデコードされるため、旧バージョンのJSONとの後方互換性があります。

> **注**: Z-order はウィンドウ状態の配列順で表現されます（構造体のフィールドではありません）。保存時は背面→前面の順で格納され、復元時に逆順にすることで正しい重なり順を再現します。

### CropRect の構造

`CropRect` は画像のクロップ状態を表す構造体です。`WindowState` 内にオプショナルとして保持され、クロップ編集の全情報を永続化します。

| フィールド | 型 | 説明 | デフォルト |
|---|---|---|---|
| `x` | `CGFloat` | クロップ領域の正規化 X 座標（0.0〜1.0） | — |
| `y` | `CGFloat` | クロップ領域の正規化 Y 座標（0.0〜1.0） | — |
| `width` | `CGFloat` | クロップ領域の正規化幅（0.0〜1.0） | — |
| `height` | `CGFloat` | クロップ領域の正規化高さ（0.0〜1.0） | — |
| `straightenAngle` | `CGFloat` | 傾き補正角度（-45°〜+45°） | `0` |
| `quarterTurns` | `Int` | 90度回転回数（0〜3） | `0` |
| `isFlippedInCrop` | `Bool` | クロップ内での水平反転フラグ | `false` |
| `aspectRatioPreset` | `String?` | 選択中のアスペクト比プリセット名 | `nil` |
| `verticalPerspective` | `CGFloat` | 垂直パースペクティブ補正（-45°〜+45°） | `0` |
| `horizontalPerspective` | `CGFloat` | 水平パースペクティブ補正（-45°〜+45°） | `0` |
| `shape` | `CropShape?` | クロップ形状（`.rectangle` / `.ellipse` / `.roundedRectangle`）。未知の値は `.rectangle` にフォールバック | `.rectangle` |
| `cornerRadii` | `CornerRadii?` | 角丸の半径（各角独立: `topLeft`, `topRight`, `bottomLeft`, `bottomRight`） | `.zero` |
| `cornersLinked` | `Bool` | 角丸半径を4隅連動させるかどうか | `true` |

> **注**: すべてのフィールドは `decodeIfPresent` でデコードされるため、旧バージョンで保存されたJSONファイル（フィールドが不足するもの）も正常に読み込めます（後方互換性）。

> **注**: `CropRect.full`（x=0, y=0, width=1, height=1、その他デフォルト値）は画像全体を示す特別な値です。

### 保存・復元フロー

終了時には Z-order を保ちながら各ウィンドウの状態をキャプチャして JSON に書き込みます。起動時は JSON を読み込み、画面外に位置するウィンドウを `ScreenRestorationManager` に委譲しつつ各ウィンドウを再生成します。

```mermaid
sequenceDiagram
    participant App as AppDelegate
    participant WSM as WindowStateManager
    participant CW as ImageWindow
    participant FS as window_states.json
    participant SRM as ScreenRestorationManager

    Note over App,FS: 終了時の保存
    App->>App: zOrderedWindows を逆順取得
    loop 各ウィンドウ
        App->>App: WindowStateManager.captureState(from: window)
        App-->>App: WindowState
    end
    App->>WSM: saveStates(states)
    WSM->>FS: JSON エンコード & アトミック書き込み

    Note over App,FS: 起動時の復元
    App->>WSM: loadStates()
    WSM->>FS: JSON 読み込み & デコード（レガシー正規化含む）
    WSM-->>App: [WindowState]
    loop 各 WindowState
        App->>CW: restore(from: state)
        Note right of CW: 内部で adjustToVisibleArea を呼び出し
        CW-->>App: wasAdjusted: Bool
        alt wasAdjusted == true
            App->>App: WindowStateManager.adjustToVisibleArea(state)
            Note right of App: 調整後の座標を取得
            App->>SRM: addPending(windowId:originalState:displayID:)
        end
    end
```

#### レガシー正規化

`loadStates()` はデコード後に後方互換性のための正規化を行います。旧バージョンで使用されていた `"デフォルト"` という画像名は、読み込み時に自動的に `"default"` へ変換されます。

#### 可視性チェックの条件

`isPositionVisible` は、ウィンドウの矩形がいずれかのスクリーンと **50×50px 以上** 交差している場合に `true` を返します。この閾値は `AppConstants.screenIntersectionThreshold` で定義されています。画面外と判定された場合は `WindowStateManager.adjustToVisibleArea` でメイン画面の中央付近に移動したうえで、元の状態を `ScreenRestorationManager` の復元待ちキューに追加します。

---

## 画像管理のデータフロー

`ImageManager` はシングルトンとして動作し、画像の登録・読み込み・削除・デフォルト画像の管理を一元的に担います。

```mermaid
flowchart LR
    subgraph 入力
        URL["ファイル選択<br/>(URL)"]
        BI["内蔵画像<br/>(default_image)"]
    end

    subgraph ImageManager
        EC["拡張子チェック<br/>PNG/JPEG/JPG/GIF/<br/>TIFF/HEIC"]
        CP["images/ に<br/>コピー"]
        RN["重複チェック<br/>& リネーム<br/>(_1, _2...)"]
        LD["画像読み込み<br/>loadRegisteredImage"]
        DEL["画像削除<br/>removeRegisteredImage"]
        DF["デフォルト画像<br/>defaultImage()"]
    end

    subgraph 保存先["~/Library/Application Support/Sobani/"]
        IMG["images/<br/>登録済み画像"]
        DFLT["default.png<br/>カスタムデフォルト"]
    end

    subgraph 出力
        WIN["ImageWindow<br/>に表示"]
        MENU["メニューに<br/>画像名表示"]
    end

    URL --> EC --> CP --> RN --> IMG
    IMG --> LD --> WIN
    IMG --> MENU
    IMG --> DEL
    BI --> DF --> WIN
    DFLT --> DF
    URL -->|setCustomDefault| DFLT
```

> **注**: クロップ編集は非破壊的です。元画像は `images/` にそのまま保持され、`CropRect` の各フィールド（座標、回転、傾き補正、パースペクティブ補正、反転）に基づいて表示が変更されます。確定時に `CropImageProcessor` が画像処理パイプライン（90度回転 → 反転 → パース補正 → 傾き補正 → クロップ）を適用します。

#### 主な操作

| メソッド | 説明 |
|---|---|
| `registerImage(from:)` | 拡張子チェック後に `images/` へコピー。ファイル名が重複する場合は `_1`, `_2` のサフィックスを付与して登録名を返す |
| `loadRegisteredImage(named:)` | パストラバーサル対策を行いつつ `images/` から画像を読み込む |
| `removeRegisteredImage(named:)` | パストラバーサル対策後に `images/` からファイルを削除する |
| `defaultImage()` | `default.png` が存在すればそれを返し、なければ内蔵の `default_image` アセットを返す |
| `registeredImageNames()` | 登録済み画像名をソート済みリストで返す。メニューへの画像名表示に使用 |
| `setCustomDefault(from:)` | 指定 URL のファイルを `default.png` としてコピーする |
| `resetCustomDefault()` | `default.png` を削除して内蔵画像に戻す |

---

## レイアウトプリセットの保存・読み込み

`LayoutPresetManager` はシングルトンとして動作し、ウィンドウ配置のプリセットを `layouts/` ディレクトリにJSON形式で永続化します。

### 保存フロー

1. ユーザーがメニューバー →「レイアウト」→「現在のレイアウトを保存...」を選択
2. `AppDelegate` が全ウィンドウの `WindowState` を取得
3. `LayoutPresetManager.savePreset(name:states:)` でJSON形式で保存
4. 保存先: `~/Library/Application Support/Sobani/layouts/{name}.json`

### 読み込みフロー

1. ユーザーがメニューバー →「レイアウト」→ プリセット名を選択
2. `LayoutPresetManager.loadPreset(named:)` でJSONを読み込み
3. `AppDelegate.applyLayout(_:)` で既存ウィンドウをすべて閉じ、プリセットのウィンドウ状態を復元

### データ構造

`LayoutPreset` 構造体のフィールドは以下のとおりです。

| フィールド | 型 | 説明 |
|---|---|---|
| `name` | `String` | プリセット名 |
| `createdAt` | `Date` | 作成日時（ISO 8601 形式でエンコード） |
| `states` | `[WindowState]` | 保存時の全ウィンドウ状態 |

- ファイル名はプリセット名をサニタイズした文字列 + `.json`
- サニタイズではパストラバーサル防止と禁止文字（`/\:*?"<>|`）の置換を行う

### 主な操作

| メソッド | 説明 |
|---|---|
| `savePreset(name:states:)` | プリセットを JSON にエンコードし `layouts/` にアトミック書き込み |
| `loadPresets()` | `layouts/` 内の全 JSON を読み込み、作成日時の降順でソートして返す |
| `loadPreset(named:)` | 指定名のプリセットを1件読み込む |
| `deletePreset(named:)` | 指定名のプリセットファイルを削除する |
| `presetExists(named:)` | 指定名のプリセットが存在するか確認する |

---

## クロップエディタのデータフロー

クロップエディタは `CropEditorPanelController` が統括し、キャンバス・ツールバー・履歴管理の各コンポーネントを連携させます。

### コンポーネント構成

```mermaid
flowchart TD
    CEP["CropEditorPanelController<br/>（統括コントローラ）"]
    CCV["CropEditorCanvasView<br/>（画像プレビュー・クロップ枠）"]
    CTV["CropEditorToolbarView<br/>（補正UI・モード切替）"]
    CEH["CropEditHistory<br/>（Undo/Redo）"]
    CIP["CropImageProcessor<br/>（画像処理パイプライン）"]
    CR["CropRect<br/>（クロップ状態）"]
    ASV["AspectRatioSelectorView<br/>（プリセット選択）"]
    SSV["StraightenSliderView<br/>（ルーラーダイヤル）"]

    CEP --> CCV
    CEP --> CTV
    CEP --> CEH
    CTV --> ASV
    CTV --> SSV
    CCV --> CR
    CEH --> CR
    CEP -.-> |確定時| CIP
```

### 編集フロー

```mermaid
sequenceDiagram
    participant User as ユーザー
    participant CEP as CropEditorPanelController
    participant CCV as CropEditorCanvasView
    participant CTV as CropEditorToolbarView
    participant CEH as CropEditHistory
    participant CW as ImageWindow

    User->>CEP: クロップエディタを開く
    CEP->>CCV: 画像と初期CropRectを設定
    CEP->>CTV: 補正値を同期（syncAngles）

    alt クロップ枠の調整
        User->>CCV: ハンドルをドラッグ
        CCV->>CEP: cropRectが更新
        CEP->>CEH: record(newState)
    else 補正の調整
        User->>CTV: ルーラーダイヤルを操作
        CTV->>CEP: onStraightenAngleChanged
        CEP->>CCV: CropRectを更新・再描画
        CEP->>CEH: record(newState)
    else アスペクト比の選択
        User->>CTV: プリセットを選択
        CTV->>CEP: onAspectRatioSelected
        CEP->>CCV: CropRectを更新・再描画
        CEP->>CEH: record(newState)
    else Undo/Redo
        User->>CEP: Undo/Redoボタン
        CEP->>CEH: undo() / redo()
        CEH-->>CEP: 復元されたCropRect
        CEP->>CCV: CropRectを反映・再描画
        CEP->>CTV: 補正値を同期
    end

    User->>CEP: 確定（✓）
    CEP->>CW: cropEditorDidConfirm(cropRect)
```

---

## ホットキー設定の永続化

`HotkeySettings` はホットキーの割り当てを `UserDefaults` に保存します。起動時は `AppDelegate` が有効な設定を登録します。設定ウィンドウでの編集時は `HotkeyEditor` が保存後の設定を一度読み、表示と再登録に使います。

### 保存キーと対応するアクション

| アクション | キーコードキー | 修飾キーキー | デフォルト |
|---|---|---|---|
| 表示/非表示切り替え | `hotkeyToggleVisibilityKeyCode` | `hotkeyToggleVisibilityModifiers` | `Option+H` |
| 現在の画面の表示/非表示切り替え | `hotkeyToggleScreenVisKeyCode` | `hotkeyToggleScreenVisModifiers` | `Option+Shift+H` |
| ゴーストモード切り替え | `hotkeyToggleGhostModeKeyCode` | `hotkeyToggleGhostModeModifiers` | `Option+G` |
| 現在の画面のゴーストモード切り替え | `hotkeyToggleScreenGhostKeyCode` | `hotkeyToggleScreenGhostModifiers` | `Option+Shift+G` |
| 管理パネル切り替え | `hotkeyToggleManagementKeyCode` | `hotkeyToggleManagementModifiers` | `Option+M` |

各キーは `UserDefaults.standard` に `Int` 型で保存されます（キーコードは `UInt16`、修飾キーは `NSEvent.ModifierFlags.rawValue`）。

### 設定変更フロー

```mermaid
sequenceDiagram
    participant SV as SettingsView
    participant HS as HotkeySettings (UserDefaults)
    participant HE as HotkeyEditor
    participant CM as CarbonHotkeyManager

    SV->>HE: 入力開始
    HE->>CM: unregisterAll()
    SV->>HE: 入力確定
    HE->>HS: キーコードと修飾キーを保存
    HE->>HS: buildConfig()
    HS-->>HE: 保存後の割り当て
    HE-->>SV: 変更された行を更新
    HE->>CM: registerAll(config:)
```

入力を取り消すと保存済みの割り当てを再登録します。個別リセットと全件リセットでは対象の割り当てにデフォルト値を書き戻します。ホットキーを無効にすると入力を終了し、すべての登録を解除します。

---

## 管理パネルのステート管理

`ManagementPanelViewModel` は `@Observable` マクロを使用した MVVM の ViewModel で、`AppDelegate` への weak 参照を通じて実際のウィンドウ操作を委譲します。

### 主要な状態

| プロパティ | 型 | 説明 |
|---|---|---|
| `selectedTab` | `ManagementTab?` | 現在選択中のタブ（`.images` / `.layouts` / `.registeredImages` / `.sets` / `.logs` / `.defaultImage` / `.settings`） |
| `selectedWindowIds` | `Set<Int>` | ウィンドウリストで選択中のウィンドウ ID 集合（複数選択対応） |
| `selectedRegisteredImageName` | `String?` | Registered Images タブで選択中の画像名 |
| `windows` | `[WindowInfo]` | `zOrderedWindows` から生成したスナップショット配列 |
| `windowCountByImageName` | `[String: Int]` | 各画像名を使用しているウィンドウ数（使用状況バッジに利用） |
| `windowImages` | `[String: NSImage]` | ミニマップ・サムネイル描画用の画像キャッシュ |

### 登録画像の使用状況追跡

`windowCountByImageName` は `windows` から `Dictionary(grouping:by:)` で構築されます。`imageWindowListDidChange` 通知を受け取るたびに `rebuildAll()` が呼ばれ、`rebuildWindows()` と `rebuildImageCaches()` が実行されます。状態変更のみの場合（位置・不透明度・ゴーストモードの変更など）は `triggerRefresh()` が `rebuildWindows()` だけを呼び、画像キャッシュは変更しません。

### 通知とリフレッシュ

| 通知名 | 発火タイミング | ViewModel の処理 |
|---|---|---|
| `imageWindowStateDidChange` | 個別ウィンドウの状態変更時 | `triggerRefresh()`（ウィンドウ一覧のみ再構築） |
| `imageWindowListDidChange` | ウィンドウの追加・削除時 | `rebuildAll()`（ウィンドウ一覧＋画像キャッシュを再構築） |
| `registeredImagesDidChange` | 登録画像の変更時 | 登録画像名リストの更新＋`CroppedImageHelper` のキャッシュ無効化 |
| `languageDidChange` | 言語切り替え時 | `languageRefreshId` を更新してビュー全体を再描画 |

---

## 画面位置の診断ログ

`PositionLogger` はシングルトンとして動作し、スクリーン変更・スリープ/復帰・ウィンドウ復元などのイベントを JSONL 形式で記録します。

### LogEntry の構造

| フィールド | 型 | 説明 |
|---|---|---|
| `id` | `UUID` | エントリの一意識別子 |
| `timestamp` | `Date` | イベント発生時刻（ISO 8601 形式） |
| `event` | `String` | イベント名（`screen_change`, `wake`, `sleep`, `restore` 等） |
| `screens` | `[ScreenSnapshot]?` | 記録時のスクリーン状態（オプション） |
| `windows` | `[WindowSnapshot]?` | 記録時のウィンドウ状態（オプション） |
| `context` | `[String: String]?` | 追加のコンテキスト情報（オプション） |

### ScreenSnapshot

| フィールド | 型 | 説明 |
|---|---|---|
| `displayID` | `UInt32` | ディスプレイ ID |
| `originX` / `originY` | `CGFloat` | スクリーン原点座標 |
| `width` / `height` | `CGFloat` | スクリーンサイズ |
| `isMain` | `Bool` | メインディスプレイかどうか |

### WindowSnapshot

| フィールド | 型 | 説明 |
|---|---|---|
| `windowId` | `Int` | ウィンドウ ID |
| `originX` / `originY` | `CGFloat` | ウィンドウ左上座標 |
| `width` / `height` | `CGFloat` | フレームサイズ |
| `imageWidth` / `imageHeight` | `CGFloat` | 画像ビューのサイズ |
| `displayID` | `UInt32?` | 対応するディスプレイ ID（オプション） |

### 記録フロー

```mermaid
sequenceDiagram
    participant AD as AppDelegate
    participant PL as PositionLogger
    participant FS as position_log.jsonl

    Note over AD,FS: イベント発生時（スリープ・復帰・スクリーン変更等）
    AD->>PL: log(event:screens:windows:context:)
    PL->>PL: isEnabled チェック
    alt 有効
        PL->>PL: LogEntry を生成
        PL->>PL: JSON エンコード（1行）
        PL->>FS: ファイル末尾に追記
        PL->>PL: entryCount を更新
        alt entryCount > 1000
            PL->>FS: 全エントリ読み込み → 最新 900 件に削減 → 書き戻し
        end
    end
```

> **プライバシー**: ログには画像ファイル名・パス・内容は一切記録されません。純粋にウィンドウの配置情報（座標・サイズ）とスクリーン構成のみが記録されます。

---

## Z-order 管理

`AppDelegate` は `zOrderedWindows` 配列でウィンドウの重なり順を管理します。OS のウィンドウ順序ではなく、この配列を正とします。

```
zOrderedWindows[0]  →  最前面（frontmost）
zOrderedWindows[1]
...
zOrderedWindows[N]  →  最背面（backmost）
```

| 操作 | 内部処理 |
|---|---|
| `moveWindowToFront` | 対象をインデックス 0 へ移動 |
| `moveWindowForward` | 対象のインデックスを −1 |
| `moveWindowBackward` | 対象のインデックスを +1 |
| `moveWindowToBack` | 対象を末尾へ移動 |

変更後は `applyZOrderToWindows()` が呼ばれ、配列を逆順にイテレートし、最初のウィンドウ（最背面）は `orderFront(nil)` で表示し、以降のウィンドウは `order(.above, relativeTo:)` で前のウィンドウの上に配置することで、配列の順序が画面の重なり順に反映されます。

---

[← 目次](README.md)
