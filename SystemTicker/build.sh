#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
exec "$here/../scripts/build-app.sh" "SystemTicker" "${1:-$here/build}"
