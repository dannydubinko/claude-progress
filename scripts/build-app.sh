#!/bin/zsh
# Builds Progress.app and installs the `progress` command next to it (in ./dist).
set -eu
cd "$(dirname "$0")/.."
# Both kinds of Mac (Apple chip and Intel) needs full Xcode. Without it, build for this Mac only.
arch=()
if xcodebuild -version >/dev/null 2>&1; then arch=(--arch arm64 --arch x86_64); fi
swift build -c release $arch
bin=$(swift build -c release $arch --show-bin-path)
rm -rf dist; mkdir -p dist/Progress.app/Contents/MacOS
cp "$bin/ProgressApp" dist/Progress.app/Contents/MacOS/ProgressApp
cp "$bin/progress" dist/progress
cp "$bin/progress" dist/Progress.app/Contents/MacOS/progress   # the Connect button installs this one
mkdir -p dist/Progress.app/Contents/Resources
cp Resources/AppIcon.icns dist/Progress.app/Contents/Resources/
cat > dist/Progress.app/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Progress</string>
<key>CFBundleIdentifier</key><string>app.progress.menubar</string>
<key>CFBundleExecutable</key><string>ProgressApp</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
codesign --force --sign - dist/Progress.app/Contents/MacOS/progress
codesign --force --sign - dist/Progress.app
echo "built dist/Progress.app and dist/progress"
