#!/usr/bin/env bash
# Builds a universal (Apple silicon + Intel), ad-hoc signed "Rigol Viewer.app" plus a zip to share.
# Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Rigol Viewer"
EXECUTABLE="RigolViewer"
MIN_MACOS="13.0"
BUILD="build"
APP="$BUILD/$APP_NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  echo "Compiling $arch…"
  xcrun swiftc -O -parse-as-library -swift-version 6 \
    -sdk "$SDK" -target "$arch-apple-macos$MIN_MACOS" \
    Sources/*.swift -o "$BUILD/$EXECUTABLE-$arch"
done
lipo -create "$BUILD/$EXECUTABLE-arm64" "$BUILD/$EXECUTABLE-x86_64" \
  -output "$APP/Contents/MacOS/$EXECUTABLE"

cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "Rendering icon…"
xcrun swift tools/make_icon.swift "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" "$BUILD/RigolViewer.zip"
echo "Built $APP and $BUILD/RigolViewer.zip"
