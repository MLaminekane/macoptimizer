#!/bin/bash
# Builds MacOptimizer.app (release), signs it and installs it in /Applications.
#   ./build.sh            build + install
#   ./build.sh --no-install
set -euo pipefail
cd "$(dirname "$0")"

IDENTITY_NAME="MacOptimizer Local Signing"

swift build -c release
APP="build/MacOptimizer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MacOptimizer "$APP/Contents/MacOS/MacOptimizer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] || .build/release/MacOptimizer --icon Resources/AppIcon.icns >/dev/null 2>&1 || true
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A stable certificate keeps the same code identity across builds, so macOS
# privacy permissions (Full Disk Access, Automation) survive a rebuild.
IDENTITY=$(security find-identity 2>/dev/null | awk -v n="\"$IDENTITY_NAME\"" 'index($0, n) {print $2; exit}')
if [ -n "$IDENTITY" ]; then
    codesign --force --deep --sign "$IDENTITY" "$APP"
else
    echo "⚠️  Certificat « $IDENTITY_NAME » introuvable : signature ad hoc (les autorisations seront à redonner après chaque build)."
    codesign --force --deep --sign - "$APP"
fi

if [ "${1:-}" != "--no-install" ]; then
    pkill -x MacOptimizer 2>/dev/null || true
    rm -rf /Applications/MacOptimizer.app
    cp -R "$APP" /Applications/
    echo "✅ Installé dans /Applications/MacOptimizer.app"
else
    echo "✅ $APP prêt"
fi
