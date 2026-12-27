#!/bin/bash
# Double-click in Finder: builds ClipPaw and creates distributable packages
# in ./dist (DMG + ZIP + SHA256SUMS). Output also goes to package.log.
cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"
VERSION="$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$ROOT/build-app.sh" | head -1)"
DIST="$ROOT/dist"
LOG="$ROOT/package.log"

run() {
  set -o pipefail
  {
    echo "==> building ClipPaw $VERSION"
    bash "$ROOT/build-app.sh" || return 1

    mkdir -p "$DIST"
    rm -f "$DIST/ClipPaw-$VERSION.dmg" "$DIST/ClipPaw-$VERSION-mac.zip" "$DIST/SHA256SUMS.txt"

    echo "==> creating ZIP"
    ditto -c -k --keepParent "$ROOT/ClipPaw.app" "$DIST/ClipPaw-$VERSION-mac.zip" || return 1

    echo "==> creating DMG"
    STAGE="$(mktemp -d)/ClipPaw"
    mkdir -p "$STAGE"
    cp -R "$ROOT/ClipPaw.app" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    cp "$ROOT/INSTALL.txt" "$STAGE/はじめにお読みください.txt" 2>/dev/null || true
    hdiutil create -volname "ClipPaw $VERSION" -srcfolder "$STAGE" -ov -format UDZO \
      "$DIST/ClipPaw-$VERSION.dmg" || return 1

    echo "==> checksums"
    (cd "$DIST" && shasum -a 256 "ClipPaw-$VERSION.dmg" "ClipPaw-$VERSION-mac.zip" > SHA256SUMS.txt)
    cat "$DIST/SHA256SUMS.txt"
    echo "==> done: $DIST"
    ls -lh "$DIST"
  } 2>&1 | tee "$LOG"
}

run
status=$?
echo
if [ $status -eq 0 ]; then
  echo "配布パッケージができました: dist フォルダを確認してください。"
  open "$DIST"
else
  echo "FAILED (exit $status). See $LOG"
fi
read -n 1 -s -r -p "Press any key to close… / 何かキーを押すと閉じます…"
echo
exit $status
