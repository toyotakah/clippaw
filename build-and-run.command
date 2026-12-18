#!/bin/bash
# Double-click in Finder: builds ClipPaw, installs it to /Applications and launches it.
# Full output is written to build.log next to this file.
cd "$(dirname "$0")" || exit 1
HERE="$(pwd)"
LOG="$HERE/build.log"
APP="/Applications/ClipPaw.app"

echo "ClipPaw: building… (log: $LOG)"
echo

set -o pipefail
if bash "$HERE/build-app.sh" --install 2>&1 | tee "$LOG"; then
  echo "==> launching $APP" | tee -a "$LOG"
  open "$APP"
  status=0
else
  status=$?
  echo | tee -a "$LOG"
  echo "BUILD FAILED (exit $status). See $LOG" | tee -a "$LOG"
fi

echo
read -n 1 -s -r -p "Press any key to close this window… / 何かキーを押すと閉じます…"
echo
exit $status
