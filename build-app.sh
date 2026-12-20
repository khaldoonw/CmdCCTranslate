#!/bin/bash
# Builds CmdCCTranslate.app (menu bar app, no Dock icon) from the Swift package.
set -e
cd "$(dirname "$0")"

APP="CmdCCTranslate.app"
swift build -c release --arch arm64 --arch x86_64

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/apple/Products/Release/CmdCCTranslate "$APP/Contents/MacOS/CmdCCTranslate"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>CmdCCTranslate</string>
    <key>CFBundleDisplayName</key><string>CmdCC Translate</string>
    <key>CFBundleIdentifier</key><string>com.local.cmdcctranslate</string>
    <key>CFBundleExecutable</key><string>CmdCCTranslate</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# Ad-hoc sign so macOS runs it without complaints
codesign --force --deep --sign - "$APP"

echo ""
echo "Done: $(pwd)/$APP"
echo "Drag it into /Applications, then double-click to start."
