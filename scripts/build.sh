#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Vendor dist
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl --fail --location --retry 2 'https://github.com/ggml-org/llama.cpp/releases/download/b5046/llama-b5046-xcframework.zip' -o "$tmp/llama.zip"
echo "c19be78b5f00d8d29a25da41042cb7afa094cbf6280a225abe614b03b20029ab  $tmp/llama.zip" | shasum -a 256 -c -
unzip -q "$tmp/llama.zip" -d "$tmp"
framework="$(find "$tmp" -type d -name llama.xcframework -print -quit)"
test -n "$framework"
rm -rf Vendor/llama.xcframework
cp -R "$framework" Vendor/
xcodegen generate
xcodebuild -project WorkspaceMovil.xcodeproj -scheme WorkspaceMovil -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$tmp/build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app="$tmp/build/Build/Products/Release-iphoneos/WorkspaceMovil.app"
test -f "$app/WorkspaceMovil"
mkdir -p "$tmp/Payload"
cp -R "$app" "$tmp/Payload/"
out="$PWD/dist/WorkspaceMovil.ipa"
rm -f "$out"
(cd "$tmp" && zip -qry "$out" Payload)
unzip -t dist/WorkspaceMovil.ipa
