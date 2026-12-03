<div align="center">

# Work Recorder

**画面を1回録画するだけ。そのまま Claude Code / Cursor の再利用スキル（`SKILL.md`）へ。ゼロ依存・5MB以下 MP4・BlackHole不要の会議録音・自動 `Cmd+V`・MCP サーバー同梱。**

*画面の端の 6px ノッチからすぐ録れる macOS ツール。完全ローカル＆ゼロ依存。*

[![Website](https://img.shields.io/badge/Website-nick353.github.io-black?logo=githubpages)](https://nick353.github.io/work-recorder/)
[![CI](https://github.com/nick353/work-recorder/actions/workflows/ci.yml/badge.svg)](https://github.com/nick353/work-recorder/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/nick353/work-recorder?label=download&color=brightgreen)](https://github.com/nick353/work-recorder/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B%20%7C%20Audio%2015%2B-black?logo=apple)](https://github.com/nick353/work-recorder/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[公式サイト](https://nick353.github.io/work-recorder/) | [English](README.md) | [日本語](README.ja.md)

<br />

<img src="docs/demo.gif" width="780" alt="画面端から録音ボタンを1クリックし、完了後にそのまま Cmd+V で貼り付けるデモ" />

</div>

---

## 特徴

- **上ボタン：画面録画（5MB 以下の軽量 MP4 → 自動コピー）**
  - GitHub PR・Slack・ChatGPT・Claude にそのまま貼れる 5MB 未満へ自動圧縮し、終わると自動でクリップボードへコピー（`Option+クリック` でマイク音声あり/なし切替）。
- **下ボタン：会議・面接録音（自分＋相手の声、BlackHole 不要、10MB 以下 MP3 → 自動コピー、macOS 15+）**
  - macOS 標準 `ScreenCaptureKit` で自分のマイクと Zoom/Meet/Teams 等の相手音声を別トラックで同時録音。
  - 双方の音量を自動正規化（`loudnorm`）＋リミッターで聞きやすく合成し、**80 分まで 10MB 以下**に収めます（80 分超は無劣化で自動分割）。
  - 逐次 PCM 書き出しのため、長時間録音中に落ちても直前までの音声が消えません。
- **同梱 MCP サーバー（5 ツール・ゼロ依存）**：メニューの「MCP サーバー設定をコピー」を Claude Code / Cursor に貼るだけで、録画一覧・キーフレーム抽出・`SKILL.md` 生成・バグ報告 Markdown 生成を AI から直接実行可能。
- **完全ゼロ依存＆完全ローカル**：内蔵 `AVFoundation` 動画圧縮＋macOS 標準 `afconvert` 音声変換を同梱しているため、Homebrew や `ffmpeg` がない Mac でも単体で動作します（`ffmpeg` があれば自動で優先利用）。ログイン時自動起動・アップデート通知にも対応。

---

## インストール

### 方法 1：単体 Mac アプリ（おすすめ・ゼロ依存・Hammerspoon / Xcode 不要）

**Homebrew で導入：**

```bash
brew install --cask nick353/tap/work-recorder
```

**または `.dmg` をダウンロード：**
1. [GitHub Releases](https://github.com/nick353/work-recorder/releases/latest) から **`Work-Recorder-1.1.0-universal.dmg`** をダウンロード。
2. **Work Recorder.app** を **Applications** へドラッグして起動。
3. メニューの **権限と初期設定ガイド...** から「画面収録とシステムオーディオ録音」「マイク」を許可。

> 初回起動時に「開発元を確認できないため開けません」と出た場合は、`xattr -cr "/Applications/Work Recorder.app"` を 1 回実行（または右クリック→開く）してください。

### 方法 2：Hammerspoon スクリプト版

```bash
git clone https://github.com/nick353/work-recorder.git ~/work-recorder && ~/work-recorder/install.sh
```

詳しい使い方・設定は [docs/USAGE.ja.md](docs/USAGE.ja.md) を参照してください。

---

## 関連ツール

- **[AI Usage Notch](https://github.com/nick353/ai-usage-notch)** — 同じ画面端ノッチで Claude / Codex / Gemini / Cursor / Copilot / OpenCode の残り % を一目で確認。

## ライセンス

[MIT](LICENSE)
