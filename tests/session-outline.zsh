#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
swiftc -parse-as-library -enable-testing -emit-library -emit-module -module-name Rexurrect \
  -emit-module-path "$tmp/Rexurrect.swiftmodule" -o "$tmp/libRexurrect.dylib" app/Rexurrect.swift
swiftc -I "$tmp" -L "$tmp" -lRexurrect tests/session-outline.swift -o "$tmp/check"
"$tmp/check"
