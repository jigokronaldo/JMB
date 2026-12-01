#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
sources=()
for file in Sources/*.swift; do
    [[ "${file##*/}" == main.swift ]] || sources+=("$file")
done
swiftc -swift-version 5 "${sources[@]}" Tests/macOS/main.swift -o "$stage/mac-privacy"
"$stage/mac-privacy"
sdk=$(xcrun --sdk macosx --show-sdk-path)
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-ios17.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/include" \
    Mobile/{Sidecars,MobileBrowser}.swift Sources/{CoastArtwork,SettingsCategory,AppearanceMode,BrowsingActivity,RelayClient,SearchEngine,WebPrivacy,ChatSidecar}.swift \
    Tests/mobile/SessionPrivacy.swift -o "$stage/mobile-privacy"
"$stage/mobile-privacy"
swiftc -parse-as-library Sources/RelayClient.swift Tests/RelayEndpoint.swift -o "$stage/relay-endpoint"
"$stage/relay-endpoint"
python3 -B Tests/test_relay.py
