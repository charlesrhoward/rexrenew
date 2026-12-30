# Shared by the source and disk image installers.
guard_install_paths() {
  local file
  for file in "$bin_dir"/rexrenew-{run,argv,node,uninstall} "$bin_dir/rexrenew.ts" "$state_dir/install.json" "$state_dir/legacy-location" "$state_dir/packaged" "$state_dir/source"; do
    if [[ -L "$file" || ( -e "$file" && ! -f "$file" ) ]]; then
      echo "Refusing to replace $file" >&2
      return 1
    fi
  done
  if [[ -e "$bin_dir/rexrenew" || -L "$bin_dir/rexrenew" ]]; then
    [[ -L "$bin_dir/rexrenew" && "$(readlink "$bin_dir/rexrenew")" == "$bin_dir/rexrenew-run" ]] ||
      { echo "Unrelated rexrenew command found. Installation stopped." >&2; return 1; }
  fi
  if [[ ! -f "$state_dir/install.json" && ! -L "$bin_dir/rexrenew" ]] &&
      [[ -f "$bin_dir/rexrenew-node" || -f "$bin_dir/rexrenew-run" || -f "$bin_dir/rexrenew-uninstall" || -f "$bin_dir/rexrenew.ts" ]]; then
    echo "Existing unmanaged CLI files. Installation stopped." >&2
    return 1
  fi
  if [[ -e "$state_dir/save.lock" || -e "$state_dir/restore.lock" ]]; then
    echo "A save or restore is locked. Retry after it finishes." >&2
    return 1
  fi
}

copy_commands() {
  local src=$1 stage=$2 command
  local -a cli_files=(rexrenew.ts rexrenew-run rexrenew-uninstall)
  [[ -x "$src/rexrenew-node" ]] && cli_files+=(rexrenew-node)
  for command in $cli_files; do
    cp "$src/$command" "$stage/$command"
  done
  for command in $cli_files; do
    mv -f "$stage/$command" "$bin_dir/$command"
  done
  if [[ ! -x "$src/rexrenew-node" && -f "$state_dir/packaged" && -f "$bin_dir/rexrenew-node" ]]; then
    unlink "$bin_dir/rexrenew-node"
  fi
  ln -sf "$bin_dir/rexrenew-run" "$bin_dir/rexrenew"
}
