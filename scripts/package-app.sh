#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export COPYFILE_DISABLE=1
python3 -I scripts/release-audit.py check
swift build -c release --product KnulliConnector
BIN="$(swift build -c release --show-bin-path)/KnulliConnector"
mkdir -p "$ROOT/dist"
# Fresh directory for every build. Keep previous bundles and personal test artifacts intact.
OUT="$(mktemp -d "$ROOT/dist/qa.XXXXXXXX")"
APP="$OUT/Unofficial Knulli Connector.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"
mkdir -p "$MACOS" "$RES"
# SwiftPM's link map in the Mach-O symbol table includes absolute build paths.
# Strip only the new copy, then sign the resulting bundle.
/usr/bin/strip -S -x -o "$MACOS/KnulliConnector" "$BIN"
cp -X packaging/Info.plist "$APP/Contents/Info.plist"
cp -X LICENSE "$RES/LICENSE.txt"
cp -X packaging/AppIcon.icns packaging/MenuBarIcon.png "$RES/"
printf 'APPLKNL1' > "$APP/Contents/PkgInfo"

plutil -lint "$APP/Contents/Info.plist"
cmp LICENSE "$RES/LICENSE.txt"
codesign --force --sign - --generate-entitlement-der "$APP"
codesign --verify --strict --verbose=2 "$APP"
python3 -I scripts/release-audit.py app "$APP"
echo "Ad-hoc QA build for $(uname -m), not notarized"
echo "$APP"
