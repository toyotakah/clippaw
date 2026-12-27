#!/bin/bash
# ClipPaw リリース用ローカル署名スクリプト（ダブルクリックで実行）
#
# 目的: 毎回同じ自己署名証明書で署名することで、macOS の許可
# （アクセシビリティ・画面収録）がアップデート後も引き継がれるようにする。
#
# セキュリティ方針:
# - 秘密鍵はこの Mac のログインキーチェーンの中だけに置く。
#   GitHub Secrets やリポジトリには絶対に入れない。
# - 証明書がなければこの Mac 上で生成してキーチェーンへ取り込み、
#   一時ファイル（秘密鍵・p12）は取り込み後に削除する。
# - Apple 公証は受けていないため、初回インストール時の
#   右クリック →「開く」は引き続き必要。
#
# 使い方:
#   1. タグを push する（CI が下書きリリースを作る）
#   2. このスクリプトをダブルクリックする
#   3. 表示される gh コマンドで署名済みアセットを下書きへ上書きアップロード
#   4. GitHub 上で下書きを公開する
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
IDENTITY="ClipPaw Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

echo "==> 署名用証明書を確認: $IDENTITY"
if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"$IDENTITY\""; then
  echo "    既存の証明書を使います"
else
  echo "    証明書がありません。この Mac 上で自己署名証明書を生成します"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  # コード署名専用の自己署名証明書（有効期間10年）
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 \
    -subj "/CN=$IDENTITY" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" >/dev/null 2>&1
  # PEM のまま取り込む（パスワードなし p12 は macOS の security import が
  # MAC 検証で弾くため使わない）。秘密鍵ファイルは mktemp の 700
  # ディレクトリ内のみに存在し、取り込み後すぐ削除する。
  # -T で codesign を常時信頼させない: 署名のたびにキーチェーンの確認
  # ダイアログが出ることで、他のプロセスが勝手にこの鍵で署名できない。
  security import "$TMP/key.pem" -k "$KEYCHAIN"
  security import "$TMP/cert.pem" -k "$KEYCHAIN"
  rm -rf "$TMP"
  trap - EXIT
  echo "    生成してログインキーチェーンへ取り込みました"
  echo "    ※ この証明書を失うと、次回更新時に許可の付け直しが1回必要になります。"
  echo "      キーチェーンアクセスで「$IDENTITY」を .p12 書き出しして、"
  echo "      パスワード付きで安全な場所にバックアップしておくことを推奨します。"
fi

echo "==> 署名付きビルド"
CLIPPAW_SIGN_IDENTITY="$IDENTITY" bash build-app.sh

echo "==> 署名の識別子を確認（certificate leaf になっていれば許可が引き継がれます）"
DR="$(codesign -d -r- "$ROOT/ClipPaw.app" 2>&1)"
echo "    $DR"
case "$DR" in
  *"certificate leaf"*) echo "    OK: 証明書に紐づいた識別子です" ;;
  *) echo "    エラー: 識別子が証明書に紐づいていません（cdhash のまま）" >&2; exit 1 ;;
esac
codesign --verify --deep --strict "$ROOT/ClipPaw.app"
echo "    署名検証 OK"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/ClipPaw.app/Contents/Info.plist")"
echo "==> パッケージ作成 (v$VERSION)"
mkdir -p dist
ditto -c -k --keepParent ClipPaw.app "dist/ClipPaw-$VERSION-mac.zip"
STAGE="$(mktemp -d)/ClipPaw"
mkdir -p "$STAGE"
ditto ClipPaw.app "$STAGE/ClipPaw.app"
ln -s /Applications "$STAGE/Applications"
cp INSTALL.txt "$STAGE/INSTALL.txt"
hdiutil create -volname "ClipPaw $VERSION" -srcfolder "$STAGE" -ov -format UDZO \
  "dist/ClipPaw-$VERSION.dmg" >/dev/null
(cd dist && shasum -a 256 "ClipPaw-$VERSION.dmg" "ClipPaw-$VERSION-mac.zip" > SHA256SUMS.txt)
cat dist/SHA256SUMS.txt

echo ""
echo "==> 下書きリリースへ署名済みアセットをアップロード"
# 下書きは所有アカウントからしか見えないため、アップロード前に切り替える
# （仕事用アカウントがアクティブだと release not found になる）。
if command -v gh >/dev/null 2>&1 && gh auth switch --user toyotakah >/dev/null 2>&1; then
  if gh release upload "v$VERSION" \
      "dist/ClipPaw-$VERSION-mac.zip" \
      "dist/ClipPaw-$VERSION.dmg" \
      "dist/SHA256SUMS.txt" \
      --clobber --repo toyotakah/clippaw; then
    echo "    アップロード完了。あとは下書きを公開するだけです。"
    exit 0
  fi
  echo "    アップロードに失敗しました。下書きが作成済みか確認してください。" >&2
else
  echo "    gh が toyotakah で使えないため、手動でアップロードしてください:" >&2
fi
cat <<EOF

  gh auth switch --user toyotakah
  gh release upload v$VERSION \\
    dist/ClipPaw-$VERSION-mac.zip \\
    dist/ClipPaw-$VERSION.dmg \\
    dist/SHA256SUMS.txt \\
    --clobber --repo toyotakah/clippaw
EOF
exit 1
