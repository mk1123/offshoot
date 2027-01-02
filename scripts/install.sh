#!/bin/bash
# Builds Offshoot and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Offshoot
app=build/Offshoot.app
rm -rf build && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/Offshoot.iconset
cp "$(swift build -c release --show-bin-path)/Offshoot" "$app/Contents/MacOS/"
cp -R Resources/Fonts "$app/Contents/Resources/Fonts"
cp Resources/Offshoot.sdef "$app/Contents/Resources/"
swift scripts/icon.swift build/Offshoot.iconset
iconutil -c icns build/Offshoot.iconset -o "$app/Contents/Resources/Offshoot.icns"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.mkhattar.offshoot</string>
<key>CFBundleName</key><string>Offshoot</string>
<key>CFBundleExecutable</key><string>Offshoot</string>
<key>CFBundleIconFile</key><string>Offshoot</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.9.61</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleScriptEnabled</key><true/>
<key>OSAScriptingDefinition</key><string>Offshoot.sdef</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>com.mkhattar.offshoot</string><key>CFBundleURLSchemes</key><array><string>offshoot</string></array></dict></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict></plist>
P
# A stable identity lets macOS remember the permission to read the Dropbox folder after a rebuild.
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${identity:--}" "$app"
osascript -e 'if application id "com.mkhattar.offshoot" is running then tell application id "com.mkhattar.offshoot" to quit' 2>/dev/null || true
rm -rf /Applications/Offshoot.app && cp -R "$app" /Applications/
echo "Installed /Applications/Offshoot.app"
