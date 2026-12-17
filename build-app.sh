#!/bin/bash
# Build Lumora as a native macOS .app bundle from the Swift Package.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Lumora"
BUNDLE_ID="com.lumora.app"
BUILD_CONFIG="release"

echo "==> Building ($BUILD_CONFIG)…"
swift build -c "$BUILD_CONFIG"

BIN_DIR="$(swift build -c "$BUILD_CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
APP_DIR="build/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "==> Assembling ${APP_DIR}…"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"

# SwiftPM resource bundles (logo etc.) — copy to BOTH Contents/Resources and
# Contents/MacOS so they are found no matter how the bundle was assembled.
for bundle in "$BIN_DIR"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$RES_DIR/" && cp -R "$bundle" "$MACOS_DIR/" || true
done

# App icon: build AppIcon.icns from the rounded-rect logo (matches Dock icon).
LOGO_SRC="Sources/LumoraUI/Resources/logo.jpeg"
ICON_SRC="Sources/LumoraUI/Resources/logo_rounded.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$LOGO_SRC"
ICON_NAME=""
if [ -f "$ICON_SRC" ]; then
    ICONSET="build/AppIcon.iconset"
    rm -rf "$ICONSET"; mkdir -p "$ICONSET"
    gen() { sips -s format png -z "$1" "$1" "$ICON_SRC" --out "$2" >/dev/null 2>&1 || true; }
    gen 16   "$ICONSET/icon_16x16.png"
    gen 32   "$ICONSET/icon_16x16@2x.png"
    gen 32   "$ICONSET/icon_32x32.png"
    gen 64   "$ICONSET/icon_32x32@2x.png"
    gen 128  "$ICONSET/icon_128x128.png"
    gen 256  "$ICONSET/icon_128x128@2x.png"
    gen 256  "$ICONSET/icon_256x256.png"
    gen 512  "$ICONSET/icon_256x256@2x.png"
    gen 512  "$ICONSET/icon_512x512.png"
    gen 1024 "$ICONSET/icon_512x512@2x.png"
    if iconutil -c icns "$ICONSET" -o "$RES_DIR/AppIcon.icns" 2>/dev/null; then
        ICON_NAME="AppIcon"
    fi
    cp "$LOGO_SRC" "$RES_DIR/logo.jpeg" 2>/dev/null || true
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>$ICON_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Lumora 需要使用麦克风，以便在 AI 问答中实时语音输入。</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Lumora 需要访问本地网络，以便与你的 iPad / iPhone 建立手稿实时同步连接。</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_lumora-ink-v1._tcp</string>
        <string>_lumora-ink-v1._udp</string>
    </array>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>Lumora 需要访问照片，以便把纸稿照片加进笔记图库。</string>
    <key>NSCameraUsageDescription</key>
    <string>Lumora 需要使用相机，以便通过 iPhone 或 iPad 的连续互通拍照 / 扫描文档。</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Lumora 需要使用语音识别，将你的语音实时转写为文字。</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>PDF Document</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSItemContentTypes</key>
            <array><string>com.adobe.pdf</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Ad-hoc code signing…"
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || echo "(codesign skipped)"

# Double-click launch from the Desktop (kept in sync on every build).
DESKTOP_APP="$HOME/Desktop/$APP_NAME.app"
if [ -d "$HOME/Desktop" ]; then
    echo "==> Installing Desktop launcher: $DESKTOP_APP"
    rm -rf "$DESKTOP_APP"
    cp -R "$APP_DIR" "$DESKTOP_APP"
fi

echo "==> Done: $APP_DIR"
echo "    Desktop launcher: $DESKTOP_APP"
echo "    Run with: open \"$APP_DIR\""
