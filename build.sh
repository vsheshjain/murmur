#!/bin/bash
# Builds dist/Murmur.app. Needs Xcode and Rust.
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
(cd vendor/tinyasr && cargo build --release --quiet --features c-api)
APP=dist/Murmur.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 \
  -import-objc-header Sources/Bridge.h -I vendor/tinyasr/include \
  Sources/*.swift vendor/tinyasr/target/release/libtinyasr.a -o "$APP/Contents/MacOS/Murmur"
cp Info.plist "$APP/Contents/"
cp setup-claude.command "$APP/Contents/Resources/"
cp -R models "$APP/Contents/Resources/"
cp vendor/tinyasr/LICENSE "$APP/Contents/Resources/TinyASR-LICENSE.txt"
# Signed without a developer key by default, so nothing asks for your keychain. macOS then forgets the microphone
# and Accessibility permissions after each rebuild. To keep them: SIGN_ID="Apple Development" ./build.sh
codesign --force --sign "${SIGN_ID:--}" "$APP"
echo "Built $APP"
