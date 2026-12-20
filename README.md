# CmdCCTranslate

Menu bar app for macOS. Select text, press **Cmd+C twice quickly**, and a popup with the translation appears next to your cursor.

## Run

1. Install Xcode command line tools: `xcode-select --install`
2. In this folder: `swift run -c release`
3. A 🌐 icon appears in the menu bar. Pick the target language there (default: Arabic).

## Build a standalone binary

`swift build -c release` then copy `.build/release/CmdCCTranslate` wherever you like.
To start at login: System Settings > General > Login Items > add the binary.

## Notes

- Double Cmd+C is detected by watching the clipboard, so no Accessibility permission is needed.
- Translation uses Google's free public endpoint (no API key). It is unofficial and may be rate-limited.
- Click anywhere or press Esc to dismiss the popup. Text is capped at 1500 characters.
