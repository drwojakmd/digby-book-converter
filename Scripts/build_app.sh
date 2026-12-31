#!/bin/bash
# Build "Digby Book Converter.app".
#
#   Scripts/build_app.sh          → build/Digby Book Converter.app
#   Scripts/build_app.sh --dmg    → also build/DigbyBookConverter-<version>.dmg
#
# Everything it uses is built into macOS, so nothing is downloaded or bundled.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
VERSION=$(cat VERSION)
BUILD="$ROOT/build"
NAME="Digby Book Converter"
APP="$BUILD/$NAME.app"
C="$APP/Contents"

# SwiftPM's build database misbehaves inside iCloud-synced folders (~/Documents).
SCRATCH="${DIGBY_SCRATCH:-${TMPDIR:-/tmp}/digby-book-build}"
echo "▸ Testing, and compiling (release, arm64) at the same time…"
LOG=$(mktemp -d)
DIGBY_BUILD="${DIGBY_BUILD:-$SCRATCH-tests}" bash Scripts/test.sh >"$LOG/tests" 2>&1 & TESTS=$!
for p in DigbyBookApp digby-book; do
  swift build -c release --arch arm64 --product "$p" --scratch-path "$SCRATCH" >"$LOG/$p" 2>&1 || { grep 'error:' "$LOG/$p" | sort -u | head -20; echo "$p didn't compile, so no app was built"; wait $TESTS || true; exit 1; }
done
wait $TESTS || true
RESULT=$(tail -1 "$LOG/tests")
echo "  $RESULT"
[[ "$RESULT" == ✓* ]] || { grep -E '^✗|error:' "$LOG/tests" | head -20; echo "tests failed, so no app was built"; exit 1; }
BINDIR=$(swift build -c release --arch arm64 --scratch-path "$SCRATCH" --show-bin-path)
[ -x "$BINDIR/DigbyBookApp" ] && [ -x "$BINDIR/digby-book" ] || { echo "build failed"; exit 1; }

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Helpers" "$C/Resources/Licenses"
cp "$BINDIR/DigbyBookApp" "$C/MacOS/$NAME"
cp "$BINDIR/digby-book" "$C/Helpers/digby-book"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$C/Resources/AppIcon.icns"
cp LICENSE "$C/Resources/Licenses/LICENSE.txt"

cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>app.digbybooks.converter</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Books and documents</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>org.idpf.epub-container</string><string>com.adobe.pdf</string><string>org.openxmlformats.wordprocessingml.document</string><string>com.microsoft.word.doc</string><string>org.oasis-open.opendocument.text</string><string>public.rtf</string><string>public.html</string><string>public.plain-text</string><string>net.daringfireball.markdown</string><string>app.digbybooks.kindle</string></array>
  </dict></array>
  <key>NSServices</key><array><dict>
    <key>NSMenuItem</key><dict><key>default</key><string>Convert with Digby</string></dict>
    <key>NSMessage</key><string>convertWithDigby</string>
    <key>NSPortName</key><string>$NAME</string>
    <key>NSRequiredContext</key><dict/>
    <key>NSSendFileTypes</key><array><string>public.item</string></array>
  </dict></array>
  <key>UTImportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>app.digbybooks.kindle</string>
    <key>UTTypeDescription</key><string>Kindle book</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>mobi</string><string>azw3</string><string>azw</string><string>prc</string></array></dict>
  </dict></array>
  <key>NSHumanReadableCopyright</key><string>© 2026 Digby</string>
</dict></plist>
PLIST

echo "▸ Signing (ad-hoc)…"
codesign --force --sign - --timestamp=none "$C/Helpers/digby-book" 2>/dev/null
codesign --force --sign - --timestamp=none "$APP" 2>/dev/null
codesign --verify --deep --strict "$APP"
du -sh "$APP" | awk '{print "  bundle size: "$1}'

if [[ "${1:-}" == "--dmg" ]]; then
  echo "▸ Creating disk image…"
  STAGE="$BUILD/dmg"; rm -rf "$STAGE"; mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
  DMG="$BUILD/DigbyBookConverter-$VERSION.dmg"; rm -f "$DMG"
  hdiutil create -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  echo "  $DMG"
fi
echo "✓ $APP"
