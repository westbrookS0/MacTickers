#!/bin/bash
# Build one app into a clean bundle. Never copy history, local config, or other apps.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
case "$1" in
  NetTicker|SystemTicker) tool="$1" ;;
  *) echo "Usage: $0 NetTicker|SystemTicker destination" >&2; exit 2 ;;
esac
mkdir -p "$2"
dest="$(cd "$2" && pwd)"
cd "$root/$tool"
plutil -lint Info.plist >/dev/null
name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' Info.plist)"
case "$name" in 网速行情|系统行情) ;; *) exit 2 ;; esac
tmp="$(mktemp -d -t mactickers-build)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/UI"
case "${ARCHS:-$(uname -m)}" in
  universal|"arm64 x86_64") archs=(arm64 x86_64) ;;
  arm64|x86_64) archs=("${ARCHS:-$(uname -m)}") ;;
  *) echo 'Set ARCHS to arm64, x86_64 or universal' >&2; exit 2 ;;
esac
parts=()
for arch in "${archs[@]}"; do
  bin="$tmp/$arch/$tool"
  mkdir -p "$tmp/$arch"
  xcrun --sdk macosx swiftc -O -whole-module-optimization -swift-version 5 \
    -target "$arch-apple-macos13.0" -module-cache-path "$tmp/modules-$arch" \
    -file-prefix-map "$root=." -module-name "$tool" Sources/*.swift -o "$bin"
  parts+=("$bin")
done
exe="$app/Contents/MacOS/$tool"
if [[ ${#parts[@]} -gt 1 ]]; then
  xcrun lipo -create "${parts[@]}" -output "$exe"
else
  cp "${parts[0]}" "$exe"
fi
xcrun lipo "$exe" -verify_arch "${archs[@]}"
cp -X Info.plist "$app/Contents/"
cp -X Assets/AppIcon.icns "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.txt" "$app/Contents/Resources/"
cp -X UI/*.css UI/*.js UI/index.html "$app/Contents/Resources/UI/"
identity="${SIGN_IDENTITY:--}"
options=(--options runtime --timestamp=none)
if [[ "$identity" != "-" ]]; then options=(--options runtime --timestamp); fi
codesign --force --sign "$identity" "${options[@]}" "$app"
codesign --verify --strict --all-architectures "$app"
# Replace only an earlier build of this same app in the chosen build directory.
target="$dest/$name.app"
if [[ -e "$target" || -L "$target" ]]; then
  [[ ! -L "$target" && -d "$target" && -f "$target/Contents/MacOS/$tool" ]] || {
    echo "Refusing to replace an unrelated item: $target" >&2; exit 1;
  }
  mv "$target" "$tmp/previous.app"
fi
if ! mv "$app" "$target"; then
  if [[ -d "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$target"; fi
  exit 1
fi
printf '%s\n' "$target"
