#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-test}
case "$mode" in test|run|check) ;; *) echo "Usage: bash dev.sh [test|run|check]"; exit 2;; esac
mkdir -p .build/cache
swiftc -target arm64-apple-macosx14.0 -module-cache-path .build/cache src/Metrics.swift src/Monitor.swift src/Machine.swift tests/main.swift -o .build/tests
.build/tests
d=$(mktemp -d /tmp/MacPulseDev.XXXXXXXX)
echo "Build directory $d"
mkdir "$d/src"
cp src/{Info.plist,Metrics.swift,Monitor.swift,Machine.swift,Panel.swift,main.swift,Pulse.icns,build.sh} "$d/src/"
export MODULE_CACHE="$PWD/.build/cache"
plutil -replace CFBundleIdentifier -string local.andiran.MacPulse.dev "$d/src/Info.plist"
plutil -replace CFBundleName -string "Mac 脈動 Dev" "$d/src/Info.plist"
sed -i '' 's/"CPU /"DEV CPU /g' "$d/src/main.swift"
app="$d/MacPulseDev.app"
bash "$d/src/build.sh" "$app"
plutil -lint "$app/Contents/Info.plist"
lipo -archs "$app/Contents/MacOS/MacPulse"
case "$mode" in
run) open "$app";;
check) "$app/Contents/MacOS/MacPulse" --check "$d/preview.png"; test -s "$d/preview.png";;
esac
