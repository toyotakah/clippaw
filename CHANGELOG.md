# Changelog

## 1.4.4 — 2026-12-28

- パネルを開く位置を選べるようにした（設定 › 表示と動作）。従来どおりの
  「マウスの位置」に加えて、マウスのある画面の中央にいつも同じ位置で
  開く「画面の中央」を追加
- 片手で選んでいる途中（⇧⌘ を押したまま V を押している間）に . を押すと、
  貼り付けずにパネルを閉じられるようにした
- 画像の文字読み取り（OCR）で、日本語・英語に加えて macOS の優先言語に
  応じて韓国語・中国語（簡体字／繁体字）・ドイツ語・フランス語も読み取る
- 画像エディタに「番号マーカー」ツールを追加。クリックした位置に
  丸数字を置き、番号は自動で 1 ずつ増える（開始番号・大きさを変更可）
- Finder フォルダの画像ファイルをプレビューでサムネイル表示し、幅と形式
  （PNG / JPEG / WebP）を指定して変換コピーできるようにした（元のファイル
  は変更しない）
- 「選択テキストを編集」で Finder の画像ファイルを選んでいた場合は、
  画像エディタで開くようにした
- パネルで項目を削除するキーを ⌘⌫ / ⌃⌫ / ⌥⌫ から選べるようにした
  （設定 › ショートカット、既定は従来どおり ⌘⌫）
- プレビューのテキスト上ではカーソルが I ビームになり、選択できることが
  分かりやすくなった

## 1.4.3 — 2026-12-27

- 全体監査で見つかった不具合をまとめて修正した
- キーチェーンの保存用キーを読めないとき、新しい鍵を作って既存データを
  上書きしないようにした（データは保持したまま警告を表示）
- スニペット同期の収束を改善（更新日時の小数秒保持、同点時の決定的な
  決着、順序だけの違いで書き戻さない）。画像が読めない端末が同期
  ファイルの画像を消してしまう問題も修正
- スニペット管理の未保存編集を選択切替・ウィンドウを閉じたときに
  自動保存。空テキスト等で保存できないときはエディタを閉じずに知らせる
- ピン留め・複数項目の削除と、保持期間変更で大量削除になる前に確認
- アップデートは SHA256SUMS.txt 必須にし、署名証明書が現在のアプリと
  一致しない場合は中止
- リンクのタイトル取得で、プライベート/ローカル宛とクエリ付きURLを
  取得しないようにした
- 複数ペースト・ドラッグ時に未入力の {{名前}} が空欄化せずそのまま残る
- フォルダ一覧・スニペット管理の並び替えも≡ドラッグに統一、フォルダ
  チップ右クリックの新規スニペットがそのフォルダに入る、一時停止中の
  スクショが再開後に履歴へ入らない、サンプルスニペットの端末間重複防止

## 1.4.2 — 2026-12-27

- 設定 ›「スニペットとフォルダ」でスニペットをドラッグしても並び替え
  できなかった問題を修正した。行左の≡ハンドルをドラッグして、移動先の
  行へドロップするとその位置へ移動する（右クリックの上下移動は従来どおり）

## 1.4.1 — 2026-12-25

- 配布版の署名方式を変更した。従来のアドホック署名では、アップデートのたびに
  macOS が別アプリとみなしてアクセシビリティ・画面収録の許可が外れていた。
  今後は開発者の Mac 上の同じ証明書で署名した版を配布するため、この版で
  一度許可し直せば、以降のアップデートでは許可が引き継がれる
  （初回インストール時の右クリック →「開く」は従来どおり必要）
- 権限の許可案内を改善した。「許可する」を押すとシステム設定の該当ページが
  開き、画面下部に ClipPaw のカードをドラッグできる案内パネルが出る。
  カードを設定のリストへドラッグ＆ドロップするだけで ClipPaw を追加でき、
  許可が付くとパネルが自動で閉じる

## 1.4.0 — 2026-12-24

- スニペット同期の同期先として、iCloud Drive 以外に任意のフォルダ
  （Google Drive / OneDrive / Dropbox などの同期フォルダ）を選べるようにした。
  設定 ›「スニペットとフォルダ」の「同期フォルダを選択…」で選ぶと、その
  フォルダ直下の `snippets.json` と双方向に同期する（フォルダの並び順も含む）。
  「iCloud に戻す」で従来の iCloud Drive 同期に戻れる。既存の同期オン／オフ
  設定はそのまま引き継がれる
- 管理対象 Apple Account では iCloud for Windows にサインインできず、Mac↔Windows
  同期に iCloud が使えないため、その場合は Mac で同期フォルダを選び、Windows 版の
  管理画面で同じ `snippets.json` を「ファイルを選択…」で指定する

## 1.3.0 — 2026-12-23

- スニペットのフォルダ自体の並び順も手動変更できるようにした。設定 ›
  「スニペットとフォルダ」のフォルダ一覧でドラッグまたは右クリック →
  「上へ移動／下へ移動」（「フォルダなし」も移動可能）。スニペット管理画面では
  グループ見出しの右クリックで上下移動できる。パネル（⇧⌘V）のチップ順にも
  反映され、iCloud 同期・JSON 書き出しでもフォルダの並び順が保たれる
- 並び替えるまでは従来どおり名前順（パネルでは「フォルダなし」が末尾）。
  新しく作ったフォルダは並び順の末尾に追加される。一度並び替えたフォルダは、
  空になっても一覧に残り、フォルダ削除で消える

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
