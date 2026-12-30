<p align="center">
  <img src="icons/AppIcon.png" width="160" alt="Rexrenew icon">
</p>

<h1 align="center">Rexrenew</h1>

<p align="center"><b>Reboot your Mac. Keep your agents.</b></p>

Rexrenew saves your [Rex](https://rex.superlogical.com) workspace on macOS. Find a project, inspect its tabs and resume the agent conversations you choose. After a restart, it can recover verified conversations at login.

![Rexrenew showing sessions, tabs and split panes with five panes selected](docs/rexrenew.png)

## Choose what comes back

1. Open **Rexrenew** from the Dock or menu bar. The window starts on **Latest**. Pick **Before reboot**, an older save or a named checkpoint to look further back.
2. Search by session, tab, agent or command. Check a whole session, a tab or one side of a split. Expand a row to review its command and why it will run or be skipped.
3. **Resume** runs only checked panes that match your search. Collapsing a session keeps its selections. The count on the button shows how many panes you chose. Rexrenew rechecks live destinations before sending anything.

Closed tabs and commands without a verified conversation start unchecked. Selecting a group can include both. The app asks for confirmation before running unverified commands. Busy panes, open conversations and bare shells are skipped.

Use the pin button to name a copy of the **entire** checkpoint, including panes outside the search results. Pins stay available until you unpin them. They never change automatic recovery.

## Before restarting

Open [Readiness](docs/Readiness.png) to compare the current Rex workspace against the latest checkpoint on this boot. The check reads live conversation selectors, saved settings, program availability and working directories. It lists blocked or unsaved conversations first. **Save and recheck** refreshes the checkpoint and repeats the scan. Resolve missing directories, ambiguous names or missing executables before rebooting. A ready result cannot guarantee that the agent will accept an expired login, that its stored conversation still exists or that a shell will start with the same environment.

[History](docs/History.png) searches across dated saves and named pins by session, title, program, folder, identifier or ISO date. Press Return to search. A preview initially selects only eligible matching panes. Expand a session to include more. Dates in the search index use UTC.

[Macs](docs/Macs.png) checks registered Rex hosts on demand. It lists the live session count, latest save, last check time, recognized IDs and items requiring review. Each save attempt maintains a small local `health.json` report with no conversation IDs or commands. An unchanged checkpoint can have a recent check time. Reports older than 35 minutes are marked stale. Missing reports, failed saves, holds and unreachable hosts are separate states. This read-only dashboard uses Rex host listings and file transfers. It never starts remote programs. Restore from the affected Mac.

## What it does

- **Saves every 15 minutes.** Unchanged workspaces keep their last timestamp. If Rex briefly loses track of an agent still running on its terminal, Rexrenew keeps its record. When a newly restarted Rex server shows most agents missing, a 20-minute hold protects the last good save. Use **Save Anyway** or `rexrenew save --force` to override the hold. Detection depends on Rex reporting the server start time.
- **Recovers after shutdown.** Login recovery and a CLI restore without a file prefer the last readable pre-boot save. If it contains only shells and was taken within two minutes of boot, Rexrenew checks the preceding save. Every resumable agent must have a recognized conversation ID and match the same session, tab, pane and directory. The preview explains this fallback and `rexrenew status` reports `shutdownFallback`. Quitting every agent just before restarting can look like a shutdown. Use manual recovery if that distinction matters.
- **Finds conversation IDs.**
  - Claude and Kimi: Rex's own resume record, minus the original prompt, so the agent isn't sent it twice. Kimi's session name (`session_…`) is its conversation ID.
    A Claude started before Rex's hook was installed has no record; its conversation ID comes from Claude's own session file if the process start time matches. Otherwise select the conversation manually. Rexrenew also skips older Claude relaunch commands that could repeat a prompt.
  - Codex uses the pane title and working directory to look up the current thread in `~/.codex/state_5.sqlite` (the blinking "Action Required" marker is ignored). If there is no unique match, choose the conversation manually. Rexrenew also skips guesses from older checkpoints. It keeps supported model, profile, sandbox and approval options and omits prompts, attachments, arbitrary config overrides and remote connection details.
  - Antigravity: the conversation each pane has open, read from the log that process writes (`--conversation <id>`), so several Antigravity panes each get their own conversation back. A pane whose log can't be read falls back to `--continue`.
  - OpenCode, Pi, Cursor Agent and Gemini CLI support explicit session IDs. Start or resume with `opencode --session ses_…`, `pi --session UUID`, `cursor-agent --resume UUID` or `gemini --resume UUID`. Rexrenew accepts an unambiguous selector from a chosen Rex record or exact launch arguments. Additional arguments, forks, partial IDs and recent-session shortcuts require manual review. Switching threads inside the agent may leave an old launch ID when Rex has no updated record.
  - Other programs may have a saved launch command. Review it before running. Automatic recovery skips these and any `--continue` fallback.
- **Checks for duplicates.** One restore runs at a time. A manual Resume counts as recovery for the current boot. Tabs closed since boot require explicit selection in the app or `--reopen-closed` on the CLI.
- **Rebuilds missing sessions and tabs.** Saved names, split positions and sizes are used where possible. Only restored panes participate in a recreated split.

## Install

### Internal Mac disk image

Open the disk image and launch **Rexrenew Setup**. Choose **Install or Update**. This per-user build includes the universal app, argument helper and Node runtime. It needs macOS 14+ and Rex. It preserves prior checkpoint data, exclusions and job preferences. If automatic saves are off, check System Settings → General → Login Items & Extensions. Use Setup again to update a disk-image installation.

Choose **Uninstall** in Setup or run `rexrenew uninstall --yes` to remove background registrations, app and installed CLI files. This keeps checkpoint history, pins, exclusions and user preferences. Existing Rex sessions stay open.

The internal image is ad hoc signed. It has no Apple notarization and is intended for trusted internal transfers. Only use images received through an approved channel and compare the supplied SHA-256 digest.

### From source

Requires macOS 14+, [Rex](https://rex.superlogical.com), Node 22.6+, and the Xcode Command Line Tools to build the app.

```sh
git clone https://github.com/charlesrhoward/rexrenew.git
cd rexrenew
./install.sh                  # Rexrenew.app + CLI (auto-save and Open at Login turn on)
./install.sh --auto-restore   # also resume the panes by itself at login after a reboot
./install.sh --cli            # CLI + auto-save, no app
```

The installer keeps the existing app or CLI mode. Use `--app` to switch a CLI installation to the native app, or `--rebuild` to force compilation. The app is built and signed locally.

### Upgrading from Rexurrect

Run `./install.sh` from this checkout. It recognizes the old project runner, copies readable checkpoints, exclusions and recovery records once, and leaves the original data in place. The app keeps its internal macOS identifier and job labels to preserve login preferences. On macOS 26 and later, upgrades also preserve the original registered bundle location. Open the Rexrenew.app link and keep its Rexurrect.app target in place. The installer retires the old command symlink only when it points to this project's runner. Update your own scripts to use `rexrenew`.

Confirm the expected checkpoint date and job settings with `rexrenew status` and the app menu. The old state directory is a separate backup and no longer follows the retention schedule.

### Updating

```sh
rexrenew update      # pull the latest into the checkout it was installed from, reinstall what changed
rexrenew version     # which commit is installed, app or CLI, and from where
```

`rexrenew update` fast-forwards the install checkout from its configured upstream. Git stops if the histories diverge or changes conflict. Restore at Login and the app-or-CLI choice carry over.

With the app, both schedules live inside Rexrenew.app, so System Settings → General → Login Items & Extensions shows one **Rexrenew** switch under Allow in Background. Turn auto-save and Restore at Login on or off from the app's menu. Opening the new app moves the loose `rexrenew-run` agents from an older install into it.

### A Mac nobody sits at

With `--auto-restore`, a LaunchAgent runs `rexrenew autorestore` at login. If the Mac booted within the last 30 minutes and there's a checkpoint from before the boot, it opens Rex, waits for its server and attempts verified conversations once. A user must log in for the job to run.

### Leaving panes alone

Agents that something else restarts (a supervisor, a respawn script) should not be resumed twice. List them in `~/.config/rexrenew/exclude`, one per line: a session label glob or the end of a block id.

```
# restarted fresh by our respawn script
rs-*
309977d5f370
```

Excluded panes are never saved and never typed into. Exclusions apply to the original pane and the current destination, including a replacement tab with the same name.

## Use

| | |
|---|---|
| `rexrenew check` | Compare live conversations with the last save and see recommended fixes |
| `rexrenew search QUERY` | Search across history and pins |
| `rexrenew hosts [--host=LABEL]` | Read health summaries. Repeat the host option to limit connections |
| `rexrenew save` | Record every pane now |
| `rexrenew save --force` | Record now even if most agent panes are gone |
| `rexrenew restore` | Dry run of the restore |
| `rexrenew restore FILE --block=ID` | Preview one pane. Repeat the flag to select more. Get IDs from `rexrenew restore FILE --json` |
| `rexrenew restore --apply` | Execute eligible commands, including unverified relaunches. Add the same file and selection flags used for preview |
| `rexrenew pin NAME [FILE]` | Keep a named copy of the specified save or the latest one |
| `rexrenew checkpoints --pinned` | List named checkpoints |
| `rexrenew restore --pin=NAME` | Preview a named checkpoint |
| `rexrenew unpin NAME` | Remove the named copy |
| `rexrenew show [FILE]` | Print a checkpoint |
| `rexrenew checkpoints` | List readable checkpoints newest first, with pane counts and dated paths |
| `rexrenew status` | Last save, boot time, and which checkpoint a restore would use |
| `rexrenew autorestore` | Right after a boot: open Rex, wait, restore once (used by `--auto-restore`) |
| `rexrenew update` | Pull the latest rexrenew and reinstall what changed |
| `rexrenew version` | Installed commit, app or CLI, and the checkout it came from |

A preview sends no commands. It records which conversations are open so Rexrenew can recognize later closures. Add `--saved-at=TIMESTAMP` from the JSON preview to reject a changed checkpoint at apply time. The app does this automatically. **Refresh** follows new saves on **Latest** and keeps a specific historical selection otherwise.

## Local data

Checkpoints in `~/.local/state/rexrenew/` expire after 14 days, except for the newest 50 and named pins. Treat these files as private. They contain plaintext paths, conversation identifiers and launch arguments that may include sensitive values. Only restore checkpoints you trust. Recovery depends on the agent's own conversation store remaining available.

## Recovery and retries

Restore skips shell scripts, shells reading line input and finished tabs. Before sending a command it checks the directory, shell invocation, terminal mode and current exclusions. After delivery it checks for a successful shell exit or a stable foreground process. An error reported by the shell within the first 30 seconds also makes an observed launch eligible for retry.

If delivery is uncertain, inspect the tab before retrying. Switching checkpoints does not release a pending command's reservation. If the program never started, close that tab and use **Refresh** and **Resume** in the app, or repeat the CLI command. Until then the tab stays reserved to prevent a duplicate. A failed launch with a confirmed error can be retried directly.

Automatic selection skips damaged snapshots and prefers the newest readable checkpoint from before boot. A good `latest.json` can repair its damaged dated copy. If a save was interrupted before updating `latest.json`, the next save checks the newest readable dated copy too. Each save replaces both files atomically, one file at a time. Naming a specific damaged file returns an error.

## Development

Run `node --test tests/*.test.mjs` with Node 22.18 or later. These tests use temporary home directories and a simulated Rex server. `tests/install.zsh` checks `install.sh` and `rexrenew update` in a throwaway home with launchd stubbed out.

On macOS, `tests/session-outline.zsh` checks grouping, search and selection against synthetic previews. `tests/upgrade.zsh` builds a real signed bundle in a temporary home and checks migration and login agent paths with launch services stubbed. These checks do not simulate macOS granting login permissions or a physical power cycle.

Run `tests/render.zsh` on a logged-in Mac to render all four SwiftUI sections using synthetic fixtures. Build an internal disk image with `distribution/build.zsh` on a Mac with a universal Node binary and matching license. Override the defaults with `REXRENEW_NODE` and `REXRENEW_NODE_LICENSE`. Run `tests/package.zsh` to mount the image and exercise offline install, conflict checks, rollback, uninstall and data preservation in a throwaway home. The package test stubs the OS login service and the final GUI launch.

Every pull request and every push to `main` runs these checks on GitHub's macOS runners (`.github/workflows/ci.yml`). `main` takes changes only through a pull request whose Node and installer checks pass; the rule is kept in `.github/rulesets/main.json`. After editing that file, apply it with `gh api -X PUT repos/charlesrhoward/rexrenew/rulesets/ID --input .github/rulesets/main.json` (`gh api repos/charlesrhoward/rexrenew/rulesets` lists the ID; use `-X POST` and no ID to create it).

The menu bar uses a 36 × 36 PNG to avoid macOS rendering errors with the SVG mask. After editing the SVG, regenerate the PNG with `rsvg-convert -w 36 -h 36 -o icons/MenuBarIcon.png icons/MenuBarIcon.svg`.

## How it works

Node runs the TypeScript CLI directly. The installer compiles a small macOS helper to preserve argument boundaries, including paths with spaces. A CLI-only installation without Command Line Tools omits Codex options and optional flags from Claude session-file recovery. The installer checks that the scheduled launcher can load the CLI with its own Node search path. The CLI asks Rex about each pane and always passes `--autostart=false`, so a scheduled save cannot start a Rex server on its own. Rexrenew.app is one SwiftUI file with a small build script.

Rexrenew is not affiliated with Rex or Superlogical.

## License

MIT
