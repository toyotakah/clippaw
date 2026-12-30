#!/bin/bash
# 一度だけ実行: ローカルの署名証明書を GitHub Actions Secrets へ登録し、
# 以後のリリース署名・公開を完全自動化する。
#
# 注意: 秘密鍵のコピーが GitHub の暗号化Secretsに入ります。
# リポジトリの管理者（あなた）とCI実行時だけが使えます。
set -euo pipefail
cd "$(dirname "$0")"
IDENTITY="ClipPaw Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
REPO="toyotakah/clippaw"

if ! security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"$IDENTITY\""; then
  echo "証明書 $IDENTITY が見つかりません。先に sign-release.command を一度実行してください。"
  read -n 1 -s -r -p "Press any key to close…"; echo; exit 1
fi

echo "==> gh アカウントを toyotakah に切り替え"
gh auth switch --user toyotakah >/dev/null 2>&1 || true

read -r -s -p "書き出し用パスワードを設定してください（CI登録用・覚える必要なし）: " PASS; echo
read -r -s -p "もう一度: " PASS2; echo
[ "$PASS" = "$PASS2" ] || { echo "パスワードが一致しません"; exit 1; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
echo "==> 証明書を書き出し（キーチェーンの許可ダイアログが出たら「許可」）"
security export -k "$KEYCHAIN" -t identities -f pkcs12 -P "$PASS" -o "$TMP/signing.p12"

echo "==> GitHub Secrets へ登録"
base64 -i "$TMP/signing.p12" | gh secret set CLIPPAW_SIGNING_P12 --repo "$REPO"
printf '%s' "$PASS" | gh secret set CLIPPAW_SIGNING_PASSWORD --repo "$REPO"
rm -rf "$TMP"; trap - EXIT

echo "完了。以後のリリースはタグpushだけで署名・公開まで自動化されます。"
read -n 1 -s -r -p "Press any key to close…"; echo
