#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source env.sh
bundle="$PWD/.build/MemoryGuard.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" .build/Guard.iconset
cp Info.plist.in "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
swiftc -target arm64-apple-macos14.0 -O Sources/*.swift -o "$bundle/Contents/MacOS/MemoryGuard"
swiftc Icon.swift -o .build/MakeIcon
.build/MakeIcon
iconutil -c icns .build/Guard.iconset -o "$bundle/Contents/Resources/Guard.icns"
codesign --force --sign - --identifier local.memoryguard.monitor "$bundle"
codesign --verify --strict --verbose "$bundle"
