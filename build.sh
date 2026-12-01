#!/bin/bash
set -eu
cd "$(dirname "$0")"
destination="${1:-$PWD/build/JMB.app}"
mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
swiftc -swift-version 5 -Osize -target "$(uname -m)-apple-macos13.0" -module-name JMB Sources/*.swift -o "$destination/Contents/MacOS/JMB"
strip -x "$destination/Contents/MacOS/JMB"
cp Resources/Info.plist "$destination/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.jmb.browser "$destination/Contents/Info.plist"
cp Resources/Assistant.txt Resources/FootballScores.html Resources/JMB.icns "$destination/Contents/Resources/"
xattr -d com.apple.FinderInfo "$destination" 2>/dev/null || true
codesign --force --sign - --identifier local.jmb.browser "$destination"
