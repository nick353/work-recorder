# Work Recorder

[English](README.md) | 日本語

**画面の端のサイドノッチから、5MB以下の軽量画面録画と、会議・面接向けの音声録音（自分の声＋相手の声・10MB以下）をワンクリックで撮り、終わったら自動でクリップボードへコピーする macOS ツールです。**

<!-- demo -->
<p align="center"><img src="docs/screenshot.png" width="220" alt="画面の端から開く録画・録音ボタン"></p>

## できること

画面の端に黒い切り欠き（サイドノッチ）が貼りつき、マウスを寄せると **2つのボタン** がスッと出ます。録り終わると自動で軽量化され、**そのまま `Cmd+V` で ChatGPT・Claude・Slack・文字起こしツール等へ貼り付け**できます。

- **上：録画ボタン（画面録画・5MB以下）**
  - 画面を録り、自動で **5MB未満（既定4.5MB目安）の軽量 MP4** に変換してクリップボードへコピー。
  - 標準は無音。`option` キーを押しながらクリックするとマイク音声つきで録画できます。
  - ショートカット: `ctrl + option + cmd + R`
- **下：録音ボタン（会議・面接の音声録音・10MB以下・macOS 15 以降）**
  - **自分のマイクの声** と **Macから鳴る相手の声（Zoom / Meet / Teams 等）** を同時に別系統で録音し、音量を揃えて1本の音声にまとめます。
  - **80分まで標準の通話品質（16kbps MP3）で10MB未満（既定9.5MB目安）** に軽量化し、クリップボードへ自動コピー。
  - 80分を超える長時間の会議でも、音質を落とさず自動で10MB未満ごとに分割保存します。
  - 仮想オーディオドライバ（BlackHole 等）は不要です。
  - ショートカット: `ctrl + option + cmd + A`
- **共通の便利機能**
  - ノッチを長押し（またはドラッグ）で、上下や左右の反対側へ自由に移動できます（位置を記憶）。
  - `cmd` + クリックで保存先フォルダを Finder で開きます。
  - 録画・録音・軽量化は **すべて自分の Mac の中だけ** で完結。外へ通信しません。
  - 表示言語は Mac の設定に合わせて日本語・英語が自動で切り替わります。

## 必要なもの

- **macOS 12 以降**（画面録画）／ **macOS 15 以降**（自分の声＋相手の声の同時録音）
  - Apple シリコン・Intel どちらも対応
- [Homebrew](https://brew.sh)（Hammerspoon と ffmpeg の導入に使用）
- 録音ボタンを使う場合: Xcode Command Line Tools（`swiftc` が無い場合は `xcode-select --install`）

## 1行で入れる

```bash
git clone https://github.com/nick353/work-recorder.git ~/work-recorder && ~/work-recorder/install.sh
```

何度実行しても安全です（既存の `~/.hammerspoon/init.lua` は消さず、必要部分だけ追記します）。
オプション: `--no-open`（システム設定を自動で開かない）・`--with-skill`（AI スキルも入れる）・`--with-transcribe`（ローカル文字起こし用 Python 環境も入れる）。

AI にセットアップを任せる場合は、Claude Code や Codex でこのフォルダを開いて「このリポジトリをセットアップして」と頼むだけで進みます（[AGENTS.md](AGENTS.md)）。

### 権限の設定（初回のみ）

`システム設定 > プライバシーとセキュリティ` で **Hammerspoon** を入にしてください。
1. **画面収録（画面とシステムオーディオの録音）** … 画面録画と「相手の声」の録音に必須（入にしたら Hammerspoon を一度終了して開き直す）
2. **マイク** … 自分の声の録音に必須（初回録音時にも聞かれます）

設定後に `./doctor.sh` を実行すると、すべての状態を一括点検できます。

## 使い方

くわしくは [docs/USAGE.ja.md](docs/USAGE.ja.md) をご覧ください。

1. 画面の端にマウスを寄せる → **録画**（上）または **録音**（下）を押す。
2. もう一度押すと停止 → 裏で軽量化 → 緑のチェックマークと通知が出たらコピー完了。
3. 貼りたいアプリで **`Cmd + V`** を押すだけ。

### 会議・面接をきれいに録音するコツ
- **有線イヤホン**、または **「聞く＝イヤホン／喋る＝Mac本体のマイク」** の組み合わせが一番きれいに録れます。
- スピーカーで相手の声を出すと、マイクにも相手の声が拾われて二重に響きやすくなります。
- Bluetooth イヤホンのマイク兼用は通話モード（HFP）に落ちて音質が下がることがあります。

## 設定

`config.json`（`install.sh` が `config.example.json` から自動作成します。git には入りません）

```json
{
  "recordings_dir": "~/Movies/WorkRecorder",
  "max_size_mb": 4.5,
  "audio_max_size_mb": 9.5,
  "audio_bitrate_kbps": 16,
  "default_voice": false,
  "show_clicks": true,
  "ui_language": "auto"
}
```

| 項目 | 意味 |
|---|---|
| `recordings_dir` | 録画・録音の保存先フォルダ |
| `max_size_mb` | 画面録画の目標上限（MB）。既定 `4.5`（5MB未満に収める） |
| `audio_max_size_mb` | 音声録音の1ファイル上限（MB）。既定 `9.5`（超過時は自動分割） |
| `audio_bitrate_kbps` | 音声録音のビットレート（kbps）。既定 `16`（80分まで10MB未満） |
| `default_voice` | `true` にすると通常クリックで声あり録画、`option` で無音 |
| `show_clicks` | 録画中にクリック位置の丸表示を入れるか |
| `ui_language` | `ja`・`en`・`auto`（Mac の言語に合わせる） |

書き換えたら、メニューバーの Hammerspoon アイコン → **Reload Config** で反映されます。

## 外し方

```bash
./uninstall.sh
```

Hammerspoon の設定に足した数行だけを外します。**保存済みの録画・録音ファイルは消しません。**

## 仕組み

| 部品 | 役目 |
|---|---|
| `hammerspoon/recorder.lua` | 2ボタンのサイドノッチUI・ドラッグ移動・開始/停止・自動クリップボードコピー・通知 |
| `scripts/rec-run.sh` | macOS 標準の `screencapture -v` で画面録画を実行 |
| `scripts/ingest.sh` | 録画を自動で 5MB 未満の軽量 MP4 に圧縮 |
| `native/AudioCapture.swift` | macOS 15 `ScreenCaptureKit` でシステム音とマイク音を別トラック同期録音（逐次保存で全損防止） |
| `scripts/audio-run.sh` | `AudioCapture.swift` の自動ビルドと録音実行 |
| `scripts/ingest-audio.sh` | 自分・相手の音量を個別に正規化して合成し、16kbps MP3 へ軽量化・超過時は無劣化自動分割 |

## iPhone 版（`ios/`：ClipRec）について

同じ 5MB 未満の軽量録画コンセプトの iOS アプリ用 Xcode プロジェクトも `ios/` に同梱しています。
手元の iPhone へビルドする場合は、Xcode で `ios/ClipRec.xcodeproj` を開き、各ターゲットの **Signing & Capabilities** で自分の Apple 開発チーム（Team ID）・Bundle Identifier・App Group ID を設定してください（公開版では汎用 ID `com.example.cliprec` にしてあります）。

## プライバシー

- 録画・録音・圧縮はすべてこの Mac の中だけで動き、このツール自体は外部へ通信しません。
- クリップボードから外部のチャットや AI サービスへ貼り付けた場合は、そのサービスへファイルが送信されます。機密情報やパスワードの映り込みにご注意ください。

## 関連

- [AI Usage Notch](https://github.com/nick353/ai-usage-notch) — 同じ形のサイドノッチで、Claude・Codex・Gemini・OpenCode の利用枠残量を見られるツール。

## ライセンス

[MIT](LICENSE)
