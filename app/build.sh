#!/bin/zsh
# Builds Rexrenew.app into ~/Applications, ad-hoc signs it, and relaunches it.
#
# Optional icons, picked up from ../icons/ when present:
#   AppIcon.png              1024x1024 full-color app icon (Dock, Finder, Login Items)
#   MenuBarIcon.pdf|svg|png  black-on-transparent menu bar icon, 18x18 pt (PNG at 36x36 px)
#
#   build.sh --stamp   print a hash of everything the app is built from, and build nothing. install.sh compares it with
#                      RexrenewSource in the installed app to skip a rebuild that would change nothing.
set -euo pipefail
umask 077
source_dir=${0:A:h}
icons_dir="$source_dir/../icons"
source "$source_dir/files.zsh"
source_stamp() {
  if [[ -f "$source_dir/stamp" ]]; then cat "$source_dir/stamp"; return; fi
  cat "$source_dir/build.sh" "$source_dir/Rexrenew.swift" "$source_dir/../bin/rexrenew-argv.c" \
    "$icons_dir"/{AppIcon.png,MenuBarIcon.{pdf,svg,png}}(N) | shasum -a 256 | cut -c1-16
}
if [[ "${1:-}" == --stamp ]]; then source_stamp; exit 0; fi
target="$HOME/Applications/Rexrenew.app"
legacy="$HOME/Applications/Rexurrect.app"
bundle_id=io.github.charlesrhoward.rexurrect
mkdir -p "$HOME/Applications"
build_dir=$(mktemp -d "$HOME/Applications/.rexrenew.XXXXXXXX")
app="$build_dir/Rexrenew.app"
trap 'rm -rf "$build_dir"' EXIT

# The app runs the CLI in ~/.local/bin; install the one from this checkout so the two match.
bin_dir="$HOME/.local/bin"
state_dir="$HOME/.local/state/rexrenew"
mkdir -p "$bin_dir" "$state_dir"
guard_install_paths
if [[ -f "$source_dir/stamp" ]]; then
  cp "$source_dir"/{Rexrenew,rexrenew-argv,AppIcon.icns} "$build_dir/"
  icon_plist_entry='<key>CFBundleIconFile</key><string>AppIcon</string>'
else
  clang -Wall -Wextra -O2 "$source_dir/../bin/rexrenew-argv.c" -o "$build_dir/rexrenew-argv"

  arch=$(uname -m)
  swiftc -parse-as-library -O -swift-version 5 -target "${arch}-apple-macos14.0" \
    "$source_dir/Rexrenew.swift" -o "$build_dir/Rexrenew"

  icon_plist_entry=""
  if [[ -f "$icons_dir/AppIcon.png" ]]; then
    iconset="$build_dir/AppIcon.iconset"
    mkdir -p "$iconset"
    for size in 16 32 128 256 512; do
      sips -z $size $size "$icons_dir/AppIcon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
      sips -z $((size * 2)) $((size * 2)) "$icons_dir/AppIcon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$build_dir/AppIcon.icns"
    icon_plist_entry="<key>CFBundleIconFile</key><string>AppIcon</string>"
  fi
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$build_dir/Rexrenew" "$app/Contents/MacOS/Rexrenew"
[[ -f "$build_dir/AppIcon.icns" ]] && cp "$build_dir/AppIcon.icns" "$app/Contents/Resources/"
for menu_icon in "$icons_dir"/MenuBarIcon.{pdf,svg,png}(N); do
  cp "$menu_icon" "$app/Contents/Resources/"
done

# The app's LaunchAgents, registered by the app with SMAppService, so System Settings lists
# them under "Rexrenew" instead of as loose "rexrenew-run" items. They call the CLI in
# ~/.local/bin, so updating rexrenew.ts there needs no rebuild.
mkdir -p "$app/Contents/Library/LaunchAgents"
cat > "$app/Contents/Resources/rexrenew-agent" <<'AGENT'
#!/bin/zsh
exec "$HOME/.local/bin/rexrenew-run" "$@"
AGENT
chmod +x "$app/Contents/Resources/rexrenew-agent"
state_dir="$HOME/.local/state/rexrenew"
# Newer ServiceManagement versions expect a bundle-relative launcher.
# macOS 15 on our older Macs needs the absolute path instead.
major=$(sw_vers -productVersion | cut -d. -f1)
launcher="<key>Program</key><string>$target/Contents/Resources/rexrenew-agent</string>"
if (( major >= 26 )); then
  launcher="<key>BundleProgram</key><string>Contents/Resources/rexrenew-agent</string>"
fi
write_agent() {
  local name=$1 command=$2 schedule=$3
  cat > "$app/Contents/Library/LaunchAgents/$bundle_id.$name.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$bundle_id.$name</string>
  $launcher
  <key>ProgramArguments</key><array><string>rexrenew-agent</string><string>$command</string></array>
  <key>AssociatedBundleIdentifiers</key><array><string>$bundle_id</string></array>
  $schedule
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$state_dir/$name.log</string>
  <key>StandardErrorPath</key><string>$state_dir/$name.log</string>
</dict>
</plist>
PLIST
}
write_agent autosave save "<key>StartInterval</key><integer>900</integer><key>RunAtLoad</key><false/><key>LowPriorityIO</key><true/>"
write_agent autorestore autorestore "<key>RunAtLoad</key><true/>"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleName</key><string>Rexrenew</string>
  <key>CFBundleDisplayName</key><string>Rexrenew</string>
  <key>CFBundleExecutable</key><string>Rexrenew</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.1</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>RexrenewBuild</key><string>$(date -u +%Y%m%dT%H%M%SZ)</string>
  <key>RexrenewSource</key><string>$(source_stamp)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  $icon_plist_entry
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
plutil -lint "$app"/Contents/Library/LaunchAgents/*.plist >/dev/null
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$legacy/Contents/Info.plist" 2>/dev/null || true)" != "$bundle_id" ]]; then
  legacy=""
fi
if [[ -e "$target" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null || true)" != "$bundle_id" ]]; then
  echo "Refusing to replace an unrelated app at $target" >&2
  exit 1
fi
# Background Task Management on macOS 27 binds an existing local installation
# to its original bundle path across upgrades, even after unregistering it.
# Keep that location and expose the new name via a relative launch link.
launch_link=""
if (( major >= 26 )) && [[ -n "$legacy" || -f "$state_dir/legacy-location" ]]; then
  old_path="$HOME/Applications/Rexurrect.app"
  if [[ -L "$old_path" || ( -e "$old_path" && -z "$legacy" ) ]]; then
    echo "Unexpected bundle at $old_path" >&2
    exit 1
  fi
  if [[ ! -e "$target" || ( -L "$target" && "$(readlink "$target")" == Rexurrect.app ) ]]; then
    launch_link="$target"
    target="$old_path"
  fi
fi
if [[ -L "$target" || ( -n "$launch_link" && -L "$launch_link" && "$(readlink "$launch_link")" != Rexurrect.app ) ]]; then
  echo "Unexpected application symlink. Installation stopped." >&2
  exit 1
fi
# Finish the entire build before disturbing the previous installation.
running() { pgrep -x Rexrenew >/dev/null || { [[ -n "$legacy" ]] && pgrep -x Rexurrect >/dev/null; }; }
previous=""
if [[ -d "$target" ]]; then previous="$target"
elif [[ -n "$legacy" ]]; then previous="$legacy"
fi
backup="$build_dir/commands"
mkdir "$backup"
installed_files=(rexrenew-argv rexrenew.ts rexrenew-run rexrenew-uninstall rexrenew-node)
for name in $installed_files; do
  if [[ -f "$bin_dir/$name" ]]; then cp -p "$bin_dir/$name" "$backup/$name"; fi
done
was_link=0
[[ -L "$bin_dir/rexrenew" ]] && was_link=1
was_running=0
if running; then
  was_running=1
  osascript -e "tell application id \"$bundle_id\" to quit"
  for _ in {1..20}; do running || break; perl -e 'select(undef,undef,undef,0.25)'; done
  if running; then echo "The previous app is still running. Retry after it quits." >&2; exit 1; fi
fi

# Keep both halves of the previous install until the new app has opened.
activated=0
linked=0
finish_install() {
  trap - EXIT
  if (( ! activated )); then
    if (( linked )); then unlink "$launch_link"; fi
    if [[ ! -d "$app" && -d "$target" ]]; then mv "$target" "$build_dir/failed"; fi
    if [[ -d "$build_dir/previous" ]]; then mv "$build_dir/previous" "$previous"; fi
    for name in $installed_files; do
      if [[ -f "$backup/$name" ]]; then mv -f "$backup/$name" "$bin_dir/$name"
      elif [[ -f "$bin_dir/$name" ]]; then unlink "$bin_dir/$name"; fi
    done
    if (( ! was_link )) && [[ -L "$bin_dir/rexrenew" ]]; then unlink "$bin_dir/rexrenew"; fi
    if (( was_running )) && [[ -n "$previous" ]]; then open -g "$previous" || true; fi
  fi
  rm -rf "$build_dir"
}
trap finish_install EXIT
"$source_dir/../bin/rexrenew-run" --import-legacy
mv "$build_dir/rexrenew-argv" "$bin_dir/rexrenew-argv"
copy_commands "$source_dir/../bin" "$build_dir"
if [[ -n "$previous" ]]; then mv "$previous" "$build_dir/previous"; fi
mv "$app" "$target"
if [[ -n "$launch_link" ]]; then
  if [[ ! -L "$launch_link" ]]; then
    ln -s Rexurrect.app "$launch_link"
    linked=1
  fi
  touch "$state_dir/legacy-location"
fi
open -g "$target"
activated=1
echo "Built and launched $target"
