#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
swiftc -parse-as-library -enable-testing -emit-library -emit-module -module-name Rexrenew \
  -emit-module-path "$tmp/Rexrenew.swiftmodule" -o "$tmp/libRexrenew.dylib" app/Rexrenew.swift
swiftc -I "$tmp" -L "$tmp" -lRexrenew tests/session-outline.swift -o "$tmp/check"
"$tmp/check"
