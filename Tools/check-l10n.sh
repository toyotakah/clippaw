#!/bin/bash
# Dev helper: reports L10n keys used in sources but missing from L10n.swift, and duplicate keys.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources/ClipPaw"
used=$(grep -ohE 'L10n\.(t|f)\("[^"]+"' "$SRC"/*.swift | grep -oE '"[^"]+"' | tr -d '"' | sort -u)
dynamic="filter.all filter.text filter.links filter.images filter.files filter.colors img.tool.pen img.tool.crop img.tool.highlight img.tool.pixelate img.tool.text tf.trim tf.removeLineBreaks tf.collapseSpaces tf.uppercase tf.lowercase tf.titleCase tf.sortLines tf.dedupeLines tf.jsonPretty tf.jsonMinify tf.urlEncode tf.urlDecode tf.base64Encode tf.base64Decode tf.markdownQuote tf.markdownList rule.record rule.never rule.evenIfConfidential appearance.system appearance.light appearance.dark fontSize.small fontSize.medium fontSize.large settings.page.settings settings.page.snippets settings.page.statistics settings.page.about stats.metric.open stats.metric.paste stats.topAppsOpen stats.topAppsPaste settings.autoPasteOnHelp settings.autoPasteOffHelp update.step.download update.step.verify update.step.extract update.step.install update.step.relaunch"
status=0
for k in $used $dynamic; do
  if ! grep -qF "\"$k\":" "$SRC/L10n.swift"; then echo "MISSING: $k"; status=1; fi
done
dups=$(grep -oE '^        "[^"]+":' "$SRC/L10n.swift" | sort | uniq -d)
if [ -n "$dups" ]; then echo "DUPLICATES: $dups"; status=1; fi
[ $status -eq 0 ] && echo "L10n OK"
exit $status
