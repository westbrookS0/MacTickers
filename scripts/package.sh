#!/bin/bash
# Create two standalone ZIPs and one drag-and-drop disk image from verified apps.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
apps="$(cd "${1:?pass the universal app directory}" && pwd)"
out="${2:-$root/dist}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
version="$(cat "$root/VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
tmp="$(mktemp -d -t mactickers-pack)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/image" "$tmp/files"
for tool in NetTicker SystemTicker; do
  plist="$root/$tool/Info.plist"
  name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$plist")"
  v="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
  app="$apps/$name.app"
  cmp "$plist" "$app/Contents/Info.plist"
  codesign --verify --strict --all-architectures "$app"
  xcrun lipo "$app/Contents/MacOS/$tool" -verify_arch arm64 x86_64
  ditto --norsrc --noextattr "$app" "$tmp/image/$name.app"
  file="$tmp/files/$tool-$v-universal.zip"
  ditto -c -k --norsrc --noextattr --keepParent "$app" "$file"
  ditto -x -k "$file" "$tmp/check"
  codesign --verify --strict --all-architectures "$tmp/check/$name.app"
  diff -r "$app" "$tmp/check/$name.app"
done
cp -X "$root/docs/安装与权限.txt" "$tmp/image/"
ln -s /Applications "$tmp/image/Applications"
dmg="MacTickers-$version-universal.dmg"
hdiutil create -volname MacTickers -fs HFS+ -format UDZO -srcfolder "$tmp/image" "$tmp/files/$dmg"
hdiutil verify "$tmp/files/$dmg"
cd "$tmp/files"
shasum -a 256 ./*.dmg ./*.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
cp -X ./*.dmg ./*.zip SHA256SUMS.txt "$out/"
printf 'Release files in %s\n' "$out"
