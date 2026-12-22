# Changelog

## 1.2.0 — 2026-12-22

- スニペットの並び順をフォルダ内で手動変更できるようにした。設定 ›
  「スニペットとフォルダ」とスニペット管理画面で、行のドラッグまたは
  右クリック →「上へ移動／下へ移動」。パネル（⇧⌘V）の表示順にも反映され、
  iCloud 同期・JSON 書き出しでも並び順が保たれる
- 既存のスニペットは、これまでの名前順のまま移行される。新規スニペットは
  フォルダの末尾に追加され、Clipy から移行したスニペットは Clipy での
  並び順のまま追加される

## 1.1.1 — 2026-12-19

- アプリアイコンが配布版に入っていなかった問題を修正（Finder / アプリケーション
  フォルダで汎用アイコンになっていた）。アイコンをリポジトリに同梱し、
  CIで生成に失敗した場合はリリースを止めるようにした

## 1.1.0 — 2026-12-18

- In-app updater: ClipPaw checks GitHub Releases on launch and once every
  24 hours (Settings → About → "自動でアップデートを確認", on by default)
- "アップデートを確認…" in the menu bar menu and in Settings → About
  (shows the current version and when it last checked)
- "今すぐ更新" downloads the new version, verifies its SHA-256 checksum,
  replaces the app in place and restarts it; if anything fails the current
  version is kept
- Releases are now built and published by GitHub Actions (ZIP + DMG +
  SHA256SUMS.txt)

## 1.0.0 — 2026-12-18

First release.

- Clipboard history (text / links / images / files / colors) with full-text
  search, including OCR text inside images
- Panel opens at the cursor; ⇧⌘V hold-and-tap one-handed pick & paste
- Multi-select paste (⇧↑↓), pinning (⌘P), preview panel
- Snippets with folders, placeholders, iCloud Drive sync, JSON import/export
- Edit before pasting: text transforms, image markup/crop/pixelate/resize/
  format conversion, color conversion (HEX/RGB/HSL/OKLCH)
- Screen text capture OCR (⌃⌘S), screen color picker (⌃⌘C),
  resume editing (⇧⌘E), edit selected text, ⌘C+C to edit
- Temporary history mode, per-app recording modes, encrypted local history
- Statistics (opens / pastes), appearance & font size settings
- One-click migration from Clipy (snippets + history)
