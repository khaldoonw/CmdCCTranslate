#!/bin/bash
# Builds CmdCCTranslate.app (menu bar app, no Dock icon) from the Swift package.
set -e
cd "$(dirname "$0")"

APP="CmdCCTranslate.app"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/CmdCCTranslate" "$APP/Contents/MacOS/CmdCCTranslate"

# App icon (best effort: the build continues without it if this step fails)
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
if swift tools/make-icon.swift "$ICONSET" && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
    echo "Icon created."
else
    echo "Icon step skipped."
fi

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>CmdCCTranslate</string>
    <key>CFBundleDisplayName</key><string>CmdCC Translate</string>
    <key>CFBundleIdentifier</key><string>com.local.cmdcctranslate</string>
    <key>CFBundleExecutable</key><string>CmdCCTranslate</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>CFBundleShortVersionString</key><string>2.1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
</dict>
</plist>
EOF

# Build number (the GitHub workflow passes its run number; it is used to detect newer releases)
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-1}" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 2.2" "$APP/Contents/Info.plist"

# Ad-hoc sign so macOS runs it
codesign --force --deep --sign - "$APP"

echo ""
echo "Done: $(pwd)/$APP"
