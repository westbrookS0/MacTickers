#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp="$(mktemp -d -t NetTickerTests)"
trap 'rm -rf "$temp"' EXIT
for name in CurlProbe CodexLookup Download Identity Traffic Network History Monitor; do
  case "$name" in
    CurlProbe) src=(Sources/CurlProbe.swift) ;;
    CodexLookup) src=(Sources/CodexLookup.swift) ;;
    Download) src=(Sources/{CurlProbe,CodexLookup,DownloadInspector}.swift) ;;
    Identity) src=(Sources/AppIdentity.swift) ;;
    Traffic) src=(Sources/{Network,AppIdentity,AppTraffic,CurlProbe}.swift) ;;
    *) src=(Sources/{Network,History,Monitor}.swift) ;;
  esac
  swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" -module-cache-path "$temp/modules" "${src[@]}" "Tests/Test$name.swift" -o "$temp/$name"
  "$temp/$name" "$@"
done
