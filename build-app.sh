#!/bin/bash
# Builds ClipPaw.app (release), ad-hoc signs it, and optionally installs it.
#   ./build-app.sh            → ./ClipPaw.app
#   ./build-app.sh --install  → also copies to /Applications/ClipPaw.app
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
APP_NAME="ClipPaw"
BUNDLE_ID="app.clippaw.mac"
VERSION="1.4.4"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
INSTALL=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    -h|--help) echo "usage: $0 [--install]"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

# CLIPPAW_UNIVERSAL=1 builds a universal (arm64 + x86_64) binary; CI sets
# this so the release can be built on an Intel runner while still running
# natively on Apple Silicon.
if [ "${CLIPPAW_UNIVERSAL:-0}" = "1" ]; then
  echo "==> swift build -c release (universal arm64+x86_64)"
  swift build -c release --arch arm64 --arch x86_64
  BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
  echo "==> swift build -c release"
  swift build -c release
  BIN_DIR="$(swift build -c release --show-bin-path)"
fi
BIN="$BIN_DIR/$APP_NAME"
[ -x "$BIN" ] || { echo "binary not found: $BIN" >&2; exit 1; }
echo "==> binary architectures: $(lipo -archs "$BIN" 2>/dev/null || echo unknown)"
if [ "${CLIPPAW_UNIVERSAL:-0}" = "1" ]; then
  ARCHS="$(lipo -archs "$BIN")"
  case "$ARCHS" in
    *arm64*x86_64*|*x86_64*arm64*) ;;
    *) echo "::error::universal build missing an architecture: $ARCHS" >&2; exit 1 ;;
  esac
fi

APP="$ROOT/$APP_NAME.app"
echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

# ---- Icon (never fails the build) ----
ICON_KEY=""
ICNS="$ROOT/Resources/AppIcon.icns"
mkdir -p "$ROOT/Resources"
if [ ! -f "$ICNS" ]; then
  echo "==> generating icon"
  TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
  if swift "$ROOT/Tools/make-icon.swift" "$TMP_ICONSET" >/dev/null 2>&1 \
     && iconutil -c icns "$TMP_ICONSET" -o "$ICNS" >/dev/null 2>&1; then
    echo "    icon generated: Resources/AppIcon.icns"
  else
    rm -f "$ICNS"
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
      echo "::error::icon generation failed — refusing to publish a release without an app icon" >&2
      exit 1
    fi
    echo "    (icon generation skipped — continuing without a custom icon)"
  fi
fi
if [ -f "$ICNS" ]; then
  cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

# ---- Info.plist ----
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleDevelopmentRegion</key><string>ja</string>
  <key>CFBundleLocalizations</key><array><string>ja</string><string>en</string></array>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  $ICON_KEY
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <key>NSScreenCaptureUsageDescription</key><string>ClipPaw は選択した画面範囲の文字を読み取る (OCR) ために画面収録を使用します。 / ClipPaw uses screen recording to read text (OCR) from the area you select.</string>
  <key>NSAppleEventsUsageDescription</key><string>ClipPaw は選択中のアプリへペーストするためにキー操作を送信します。 / ClipPaw sends keystrokes to paste into the app you are using.</string>
  <key>NSDesktopFolderUsageDescription</key><string>スクリーンショットの自動追加のためにデスクトップを監視します。 / ClipPaw watches the Desktop to add new screenshots.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>追加したフォルダの最近のファイルを表示します。 / ClipPaw lists recent files in folders you add.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>追加したフォルダの最近のファイルを表示します。 / ClipPaw lists recent files in folders you add.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

# ---- Code signing ----
# CLIPPAW_SIGN_IDENTITY が設定されていればその証明書で署名する。
# 同じ証明書で署名し続けることで、macOS の許可（アクセシビリティ等）が
# アップデート後も引き継がれる。未設定の場合はアドホック署名になり、
# 更新のたびに許可の付け直しが必要になる。
SIGN_IDENTITY="${CLIPPAW_SIGN_IDENTITY:-}"
if [ -n "$SIGN_IDENTITY" ]; then
  echo "==> codesign ($SIGN_IDENTITY)"
  codesign --force --deep --sign "$SIGN_IDENTITY" \
    --identifier "$BUNDLE_ID" --options runtime --timestamp "$APP"
else
  echo "==> codesign (ad-hoc)"
  echo "    注意: アドホック署名では更新後に許可が引き継がれません" >&2
  codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --verbose=1 "$APP" || true
echo "==> designated requirement:"
codesign -d -r- "$APP" 2>&1 | sed 's/^/    /' || true

if [ "$INSTALL" -eq 1 ]; then
  DEST="/Applications/$APP_NAME.app"
  echo "==> installing to $DEST"
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || pkill -x "$APP_NAME" || true
    sleep 1
  fi
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "    installed. Launch with: open \"$DEST\""
fi

echo "==> done: $APP"
