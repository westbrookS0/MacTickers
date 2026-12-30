#!/bin/bash
# Local packaging only. No network upload, token, or administrator access.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d -t mactickers-release)"
trap 'rm -rf "$tmp"' EXIT
for tool in NetTicker SystemTicker; do
  ARCHS=universal "$root/$tool/build.sh" "$tmp/apps"
done
"$root/scripts/package.sh" "$tmp/apps" "${1:-$root/dist}"
