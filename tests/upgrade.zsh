#!/bin/zsh
# Build and sign an upgrade in isolation. Stub all login integration and app launches.
cd "${0:A:h:h}"
set -eo pipefail
T=$(mktemp -d)
trap 'rm -r "$T"' EXIT
export HOME="$T/home"
mkdir -p "$HOME/Applications/Rexurrect.app/Contents" "$T/stub" "$HOME/.local/bin" "$HOME/.local/state/rexurrect" "$HOME/.config/rexurrect"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string io.github.charlesrhoward.rexurrect' "$HOME/Applications/Rexurrect.app/Contents/Info.plist" >/dev/null
ln -s "$(command -v node)" "$HOME/.local/bin/node"
print 'charlesrhoward/rexurrect' > "$HOME/.local/bin/rexurrect-run"
ln -s "$HOME/.local/bin/rexurrect-run" "$HOME/.local/bin/rexurrect"
print '*' > "$HOME/.config/rexurrect/exclude"
print '{"savedAt":"2026-10-10T12:00:00.000Z","panes":[{"sessionId":"session:a","blockId":"block:a","sessionLabel":"Demo","windowLabel":"Tab","cwd":"/tmp","source":"shell","resume":null,"program":"shell"}]}' > "$HOME/.local/state/rexurrect/latest.json"
for c in launchctl osascript open defaults; do printf '#!/bin/sh\necho "%s $*" >> "$HOME/calls.log"\n' "$c" > "$T/stub/$c"; done
printf '#!/bin/sh\nexit 1\n' > "$T/stub/pgrep"
chmod +x "$T"/stub/*
export PATH="$T/stub:$PATH"
./install.sh --app
app="$HOME/Applications/Rexrenew.app"
codesign --verify --strict "$app"
if (( $(sw_vers -productVersion | cut -d. -f1) >= 26 )); then
  [[ -L "$app" && "$(readlink "$app")" == Rexurrect.app ]]
else
  [[ ! -d "$HOME/Applications/Rexurrect.app" ]]
fi
[[ -f "$HOME/.local/state/rexrenew/latest.json" && ! -L "$HOME/.local/bin/rexurrect" ]]
for file in "$app"/Contents/Library/LaunchAgents/*.plist; do
 if (( $(sw_vers -productVersion | cut -d. -f1) >= 26 )); then
   program="$app/$(/usr/libexec/PlistBuddy -c 'Print :BundleProgram' "$file")"
 else
   program=$(/usr/libexec/PlistBuddy -c 'Print :Program' "$file")
 fi
 [[ -x "$program" && "$program" = "$app/Contents/Resources/rexrenew-agent" ]]
done
cmp "$HOME/.config/rexurrect/exclude" "$HOME/.config/rexrenew/exclude"
cmp "$HOME/.local/state/rexurrect/latest.json" "$HOME/.local/state/rexrenew/latest.json"
"$HOME/.local/bin/rexrenew" checkpoints --json | grep -q '2026-10-10T12:00:00.000Z'
"$HOME/.local/bin/rexrenew" version | grep -q '^rexrenew .*app + CLI'
grep -Eq '^open -g .*Rex(renew|urrect).app' "$HOME/calls.log"
echo 'PASS signed Mac upgrade, login agent paths, legacy data and CLI'
