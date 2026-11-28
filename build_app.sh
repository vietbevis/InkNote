#!/bin/bash
# Build InkNote.app (Release) bằng Swift Package Manager, không cần mở Xcode.
# Dùng: ./build_app.sh          → build/InkNote.app
#       ./build_app.sh install  → build rồi copy vào ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="InkNote"
APP="build/${APP_NAME}.app"

echo "▸ Đang build (release)…"
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

echo "▸ Đóng gói ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ký ad-hoc để macOS cho chạy trên máy này
codesign --force --deep --sign - "$APP" >/dev/null
echo "✓ Xong: $(pwd)/$APP"

if [[ "${1:-}" == "install" ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/${APP_NAME}.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "✓ Đã cài vào ~/Applications/${APP_NAME}.app"
fi
