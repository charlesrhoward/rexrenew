#!/bin/zsh
# Internal universal Mac disk image. Never publishes or submits the image.
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build
tmp=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -r "$tmp"' EXIT
setup="$tmp/disk/Rexrenew Setup.app"
payload="$setup/Contents/Resources/payload"
mkdir -p "$setup/Contents/MacOS" "$payload"/{app,bin,icons}
cp LICENSE install.sh "$payload/"
cp app/{build.sh,files.zsh} "$payload/app/"
cp bin/{rexrenew-run,rexrenew-uninstall,rexrenew.ts} "$payload/bin/"
cp icons/MenuBarIcon.png "$payload/icons/"
git rev-parse --short HEAD > "$payload/commit"
git log -1 --format=%cs > "$payload/date"
app/build.sh --stamp > "$payload/app/stamp"
node="${REXRENEW_NODE:-/usr/local/bin/node}"
version=$("$node" -v)
license="${REXRENEW_NODE_LICENSE:-$HOME/.nvm/versions/node/$version/LICENSE}"
[[ -s "$license" ]] || { echo "Set REXRENEW_NODE_LICENSE to the matching Node license." >&2; exit 1; }
lipo "$node" -verify_arch arm64 x86_64
codesign --verify --strict "$node"
cp "$node" "$payload/bin/rexrenew-node"
cp "$license" "$payload/NODE-LICENSE"
for arch in arm64 x86_64; do
  swiftc -parse-as-library -O -swift-version 5 -target "$arch-apple-macos14.0" app/Rexrenew.swift -o "$tmp/Rexrenew-$arch"
  swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" distribution/Installer.swift -o "$tmp/Setup-$arch"
  clang -arch "$arch" -mmacosx-version-min=14.0 -Wall -Wextra -O2 bin/rexrenew-argv.c -o "$tmp/rexrenew-argv-$arch"
done
for name in Rexrenew rexrenew-argv Setup; do
  out="$payload/app/$name"
  [[ "$name" == Setup ]] && out="$setup/Contents/MacOS/Setup"
  lipo -create "$tmp/$name-arm64" "$tmp/$name-x86_64" -output "$out"
  codesign --force -s - "$out"
done
mkdir "$tmp/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size icons/AppIcon.png --out "$tmp/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) icons/AppIcon.png --out "$tmp/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/AppIcon.iconset" -o "$payload/app/AppIcon.icns"
cp "$payload/app/AppIcon.icns" "$setup/Contents/Resources/"
cat > "$setup/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.charlesrhoward.rexrenew.setup</string>
<key>CFBundleName</key><string>Rexrenew Setup</string>
<key>CFBundleExecutable</key><string>Setup</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>5</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
(cd "$payload"; shasum -a 256 **/*(.) > manifest.sha256)
codesign --force -s - "$setup"
codesign --verify --deep --strict "$setup"
image="Rexrenew-$(<"$payload/commit").dmg"
hdiutil create -quiet -volname "Rexrenew" -format UDZO -srcfolder "$tmp/disk" "$tmp/$image"
hdiutil verify -quiet "$tmp/$image"
mv "$tmp/$image" "build/$image"
(cd build && shasum -a 256 "$image" > "$image.sha256")
echo "Built build/$image"
