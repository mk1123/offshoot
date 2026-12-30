#!/bin/bash
# Runs the interface checks as a real app, so that it gets keyboard focus and macOS draws the cursor. Do not type while it runs.
# Usage: scripts/check.sh [--notes <copy of a notes folder>]
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product OffshootCheck 2>&1 | grep -E "error|warning" || true
app=output/OffshootCheck.app
rm -rf "$app" && mkdir -p "$app/Contents/MacOS"
cp .build/debug/OffshootCheck "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.mkhattar.offshoot.check</string><key>CFBundleExecutable</key><string>OffshootCheck</string><key>CFBundlePackageType</key><string>APPL</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force --sign - "$app" 2>/dev/null
: > output/check.log
open -W -n --stdout "$PWD/output/check.log" --stderr "$PWD/output/check.err" "$app" --args --front "$@"
cat output/check.log
grep -q "all checks passed" output/check.log
