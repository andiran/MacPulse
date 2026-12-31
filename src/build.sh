#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-$PWD/Mac 脈動.app}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
if test -f Pulse.icns; then cp Pulse.icns "$app/Contents/Resources/"; fi
swiftc -target arm64-apple-macosx14.0 -module-cache-path "${MODULE_CACHE:-../cache}" -O -whole-module-optimization Metrics.swift Monitor.swift Machine.swift Panel.swift main.swift -o "$app/Contents/MacOS/MacPulse"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
