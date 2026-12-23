#!/bin/zsh
# Test the exact image without registering any real user services.
set -euo pipefail
cd "${0:A:h:h}"
image=${1:-build/Rexrenew-$(git rev-parse --short HEAD).dmg}
tmp=$(mktemp -d)
mounted=0
cleanup() {
  if (( mounted )); then hdiutil detach -quiet "$tmp/volume" || return 1; fi
  rm -r "$tmp"
}
trap cleanup EXIT
hdiutil verify -quiet "$image"
hdiutil attach -readonly -nobrowse -quiet -mountpoint "$tmp/volume" "$image"
mounted=1
setup="$tmp/volume/Rexrenew Setup.app"
codesign --verify --deep --strict "$setup"
src="$setup/Contents/Resources/payload"
export HOME="$tmp/Example User"
state="$HOME/.local/state/rexrenew"
bin="$HOME/.local/bin"
app="$HOME/Applications/Rexrenew.app"
mkdir -p "$tmp/stubs" "$bin" "$HOME/.config/rexrenew"
print '*' > "$HOME/.config/rexrenew/exclude"
for name in open defaults osascript launchctl; do print '#!/bin/sh\nexit 0' > "$tmp/stubs/$name"; done
for name in pgrep node swiftc clang xcrun iconutil git; do print '#!/bin/sh\nexit 1' > "$tmp/stubs/$name"; done
print '#!/bin/sh\necho 27.3' > "$tmp/stubs/sw_vers"
chmod +x "$tmp"/stubs/*
export PATH="$tmp/stubs:/usr/bin:/bin:/usr/sbin:/sbin"
legacy="$HOME/Applications/Rexurrect.app"
mkdir -p "$legacy/Contents"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string io.github.charlesrhoward.rexurrect' "$legacy/Contents/Info.plist" >/dev/null
print "foreign" > "$bin/rexrenew"
if "$src/install.sh" --app >/dev/null 2>&1; then exit 1; fi
[[ $(<"$bin/rexrenew") == foreign ]]
unlink "$bin/rexrenew"
print '#!/bin/sh\nexit 1' > "$tmp/stubs/open"
if "$src/install.sh" --app >/dev/null 2>&1; then exit 1; fi
[[ ! -d "$app" && ! -L "$bin/rexrenew" && ! -e "$bin/rexrenew-node" ]]
print '#!/bin/sh\nexit 0' > "$tmp/stubs/open"
"$src/install.sh" --app
[[ -L "$app" && "$(readlink "$app")" == Rexurrect.app ]]
codesign --verify --strict "$legacy"
for job in "$app/Contents/Library/LaunchAgents/"*.plist; do
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :BundleProgram' "$job")" == Contents/Resources/rexrenew-agent ]]
done
for binary in "$bin"/rexrenew-{node,argv} "$app/Contents/MacOS/Rexrenew"; do
  /usr/bin/lipo "$binary" -verify_arch arm64 x86_64
done
"$bin/rexrenew" version | grep -q "internal disk image"
"$bin/rexrenew" --check-runtime
"$src/install.sh" --app
[[ -f "$state/packaged" ]]
print '{"savedAt":"2026-10-10T12:00:00.000Z","panes":[{"sessionId":"demo","blockId":"test","sessionLabel":"Demo","windowLabel":"Tab","cwd":"/tmp","source":"shell","resume":null,"program":"shell"}]}' > "$state/latest.json"
"$bin/rexrenew" pin "Keep me"
if "$bin/rexrenew" uninstall; then exit 1; fi
[[ -d "$app" ]]
touch "$state/save.lock"
if "$bin/rexrenew" uninstall --yes; then exit 1; fi
unlink "$state/save.lock"
# Stand in for the one operation which would affect the real GUI account.
print '#!/bin/sh\n[ "$1" = "--unregister" ]' > "$app/Contents/MacOS/Rexrenew"
chmod +x "$app/Contents/MacOS/Rexrenew"
"$bin/rexrenew" uninstall --yes
[[ ! -e "$app" && ! -L "$app" && ! -e "$legacy" && ! -e "$bin/rexrenew" && ! -L "$bin/rexrenew" && ! -e "$bin/rexrenew-node" && ! -e "$state/install.json" ]]
[[ -f "$state/pins/Keep me.json" && -f "$state/latest.json" && -f "$HOME/.config/rexrenew/exclude" ]]
"$src/bin/rexrenew-uninstall" --yes
"$src/install.sh" --app
[[ -L "$app" && -d "$legacy" ]]
"$bin/rexrenew" checkpoints --pinned | grep -q 'Keep me'
echo "PASS mounted package, offline install, collision, busy guard, uninstall, preserve data and reinstall"
