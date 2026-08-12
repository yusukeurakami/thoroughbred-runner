<p align="right">
  <strong>日本語</strong> | <a href="./README.en.md">English</a>
</p>

<div align="center">

# Horse Runner for macOS

あなたの作業に合わせて、名馬たちがデスクトップを駆ける。

<img src="./docs/images/all-horses-running.gif" alt="5頭の馬が走るアニメーション" width="100%">

<sub>ドゥラメンテ · イクイノックス · ゴールドシップ · リバティーアイランド · オルフェーヴル</sub>

</div>

## Horse Runner とは

Horse Runner は、ピクセルアートの馬がデスクトップを走るネイティブ macOS メニューバーアプリです。キーボード入力、または CPU / GPU 使用率に合わせて走る速さが変わり、作業が落ち着くと休憩したり眠ったりします。

## 登場する馬たち

<table>
  <tr>
    <td align="center"><img src="./Assets/horses/duramente/frames/duramente_base.png" alt="ドゥラメンテ" width="145"><br><strong>ドゥラメンテ</strong></td>
    <td align="center"><img src="./Assets/horses/equinox/frames/equinox_base.png" alt="イクイノックス" width="145"><br><strong>イクイノックス</strong></td>
    <td align="center"><img src="./Assets/horses/goldship/frames/goldship_base.png" alt="ゴールドシップ" width="145"><br><strong>ゴールドシップ</strong></td>
    <td align="center"><img src="./Assets/horses/liberty-island/frames/liberty_base.png" alt="リバティーアイランド" width="145"><br><strong>リバティーアイランド</strong></td>
    <td align="center"><img src="./Assets/horses/orfevre/frames/orfevre_base.png" alt="オルフェーヴル" width="145"><br><strong>オルフェーヴル</strong></td>
  </tr>
</table>

起動するたびにランダムで1頭が選ばれます。メニューからいつでも好きな馬に切り替えられるほか、15分・60分・120分ごとの自動切り替えにも対応しています。

## 主な機能

- **作業に反応して走る** — キーボード入力の速さ、または CPU / GPU 使用率に応じて走行スピードが変化
- **5頭から選択** — 手動選択に加えて、一定時間ごとのランダムな自動切り替えに対応
- **豊かなアニメーション** — 走る、休む、眠る、撫でられる、食べる動きを左右それぞれに用意
- **デスクトップに自然に常駐** — サイズ、表示位置、最前面表示、アプリの背面表示をメニューバーから調整
- **入力内容を収集しない** — キーが押されたタイミングだけを利用し、押されたキーや入力内容の確認・保存は行いません

## 起動方法

### 必要環境

- macOS 13 以降
- Apple Command Line Tools

```bash
make run
```

ビルド後、次のアプリが自動的に開きます。

```text
build/Horse Runner.app
```

### 初回起動時の設定

macOS から確認が表示されたら、**入力監視（Input Monitoring）**を許可してください。これにより、Outlook など別のアプリを操作している間も馬が入力に反応できます。

Horse Runner がアクティブなときだけ馬が走る場合は、メニューバーの馬アイコンから **Input Monitoring: Open Settings…** を選び、**プライバシーとセキュリティ > 入力監視**で Horse Runner を有効にしてください。macOS から終了と再起動を求められた場合は、その案内に従ってください。

## 操作方法

| 操作 | 馬の動き・機能 |
| --- | --- |
| キーボード入力 | 走る。入力が速いほど移動も速くなる |
| 入力を止める | 待機し、30秒後に眠る |
| クリック | 撫でられるアニメーション |
| ダブルクリック | 食べるアニメーション |
| ドラッグ | 好きな位置や別のディスプレイへ移動 |
| 右クリック | Horse Runner メニューを開く |
| `Shift-Command-H` | どのアプリからでも馬の表示・非表示を切り替える |
| メニューバーの馬アイコン | 一時停止、設定、プレビュー、中央配置、ログイン時起動、終了 |

### メニューバーで変更できる設定

- **Run Based On** — `Typing` または `Computer Usage (CPU / GPU)` を選択
- **Usage Sensitivity** — CPU / GPU 使用率に対する反応の強さを調整
- **Horse** — 馬の手動選択と、15分・60分・120分ごとの自動切り替え
- **Stay Behind Other Apps** — 馬をほかのアプリのウィンドウより背面に表示
- **Size** — 25%〜125% の範囲でサイズを変更（初期値は40%）

## 新しい馬を追加する

`Assets/horses` の下に、小文字の安定した ID を名前にしたディレクトリを作成します。たとえば `contrail` を追加する場合は次の構成です。

```text
Assets/horses/contrail/
├── horse.json
└── frames/
    ├── idle/
    ├── idle_left/
    ├── run/
    ├── run_left/
    ├── pet/
    ├── pet_left/
    ├── eat/
    ├── eat_left/
    ├── sleep/
    └── sleep_left/
```

`horse.json` を追加します。

```json
{
  "schemaVersion": 1,
  "id": "contrail",
  "displayName": "コントレイル"
}
```

`id` はディレクトリ名と一致させ、小文字の英数字とハイフンだけを使用してください。`displayName` は Horse メニューに表示されます。互換性のため任意の `"isDefault": true` も利用できますが、起動時の馬はランダムに選ばれます。この指定を含められるのは最大1頭です。

各アニメーションディレクトリには、背景が透明な PNG を4フレーム以上配置します。アニメーションや馬ごとにフレーム数とキャンバス幅が異なっても構いません。ファイル名順に再生されるため、`run_00.png`、`run_01.png` のようにゼロ埋めしてください。サイズと位置合わせには、既存のアセットを参考にできます。

追加後は検証を実行してください。不足しているアニメーション、不正なマニフェストや ID、複数のデフォルト指定がある場合はエラーになります。

```bash
make check
```

## ビルドと検証

```bash
make build
make check
```

CPU 使用率モードを試すために、すべての CPU コアへ15秒間だけ負荷をかけることもできます。途中で停止する場合は `Control-C` を押してください。

```bash
make cpu-test
```

ビルドされるアプリは、Apple Silicon と Intel Mac の両方に対応したローカルのアドホック署名済み Universal アプリです。継続して使う場合は、`build/Horse Runner.app` を `/Applications` に移動してください。

## インストーラーディスクイメージを作成する

```bash
make dmg
```

`build/Horse Runner-1.1.0-universal.dmg` が作成されます。DMG を開き、Horse Runner を Applications ショートカットへドラッグしてください。

ローカルビルドはアドホック署名です。Gatekeeper の警告なしで配布するには、Apple Developer ID 証明書で署名し、Apple の公証を受ける必要があります。

## プロジェクト構成

- `Sources/HorseRunner/main.swift` — AppKit オーバーレイ、キーボードと CPU / GPU の監視、アニメーション、メニューバー操作
- `Assets/horses/<id>/horse.json` — 馬の識別情報とメニュー表示用メタデータ
- `Assets/horses/<id>/frames/` — 各馬の透過 PNG アニメーションフレーム
- `Resources/Info.plist` — macOS アプリ情報と入力監視のプライバシー説明
- `scripts/build.sh` — Universal アプリのコンパイルとパッケージング
- `scripts/check.sh` — リソース、plist、ビルド、署名の検証
- `scripts/dmg.sh` — 配布用ディスクイメージの作成
