#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/../dist"
mkdir -p "$out" ../.agent/work/mac
work=$(mktemp -d "$PWD/../.agent/work/mac/build.XXXXXX")
app="$work/QuotaFloat.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/QuotaFloat.iconset"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
xcrun swift Icon.swift "$work/QuotaFloat.iconset"
iconutil -c icns -o "$app/Contents/Resources/QuotaFloat.icns" "$work/QuotaFloat.iconset"

for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -parse-as-library -O -target "$arch-apple-macosx13.0" \
    Quota.swift Clients.swift KimiQuota.swift Cursor.swift Panel.swift App.swift -o "$work/$arch"
done
binary="$app/Contents/MacOS/QuotaFloat"
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$binary"
xcrun lipo "$binary" -verify_arch arm64 x86_64
file "$binary"

if [[ ${1:-} == --test ]]; then
  xcrun swiftc -swift-version 5 -parse-as-library Quota.swift Clients.swift KimiQuota.swift Test.swift -o "$work/test"
  "$work/test"
  mkdir -p "$out/preview"
  (cd "$out/preview" && "$binary" --preview)
fi

cd "$out"
archive=QuotaFloat-macOS-universal.zip
ditto -c -k --keepParent --norsrc "$app" "$archive"
shasum -a 256 "$archive" > "$archive.sha256"
ditto -x -k "$archive" "$work/verify"
test -x "$work/verify/QuotaFloat.app/Contents/MacOS/QuotaFloat"
cmp "$binary" "$work/verify/QuotaFloat.app/Contents/MacOS/QuotaFloat"
if [[ ${1:-} == --test ]]; then
  "$work/verify/QuotaFloat.app/Contents/MacOS/QuotaFloat" --smoke
fi
cat "$archive.sha256"
