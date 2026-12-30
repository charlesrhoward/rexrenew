# Agent instructions

- `bin/rexrenew.ts` is the CLI; it runs directly on Node 22.18+ (type stripping, `node:sqlite`). No build step, no dependencies.
- `app/Rexrenew.swift` is the whole macOS app; `app/build.sh` compiles, signs ad hoc, installs to `~/Applications` and relaunches it.
- The CLI always calls `rex --autostart=false`: a scheduled save must never start a Rex server.
- Restore never types into a pane that is already running a program.
- Check a change with `node bin/rexrenew.ts restore` (a dry run) before `--apply`. A dry run types nothing but writes state (`open-since-boot.json`), so test against a throwaway `HOME`; never run `--apply` with a copy of a real checkpoint against a real Rex (it reopens tabs the user closed).
- Excluded panes (`~/.config/rexrenew/exclude`) are never saved or typed into; test exclude and `autorestore` with a throwaway `HOME` and an exclude of `*`.
- CI is `.github/workflows/ci.yml` (macOS runners). Its job names are the required checks in `.github/rulesets/main.json`: rename both together, and apply a changed ruleset with `gh api` (see README, Development). `main` takes pull requests only, squash merged.
