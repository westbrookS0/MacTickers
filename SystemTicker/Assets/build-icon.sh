#!/bin/sh
set -eu
cd "$(dirname "$0")"
build_dir="$(mktemp -d "$PWD/.icon-XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT
/usr/bin/swiftc -swift-version 5 -module-cache-path "$build_dir/modules" Icon.swift -o "$build_dir/render"
"$build_dir/render"
