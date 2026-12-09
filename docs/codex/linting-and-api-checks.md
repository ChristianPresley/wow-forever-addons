# Linting and API checks

Sources checked: 2026-12-05

## How leading addons do it

- **luacheck with WoW globals.** BigWigs' Capping addon keeps a `.luacheckrc` listing WoW globals and its own globals (https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc) (unverified: search snippet only). The useful part for us is the warnings luacheck adds: unused locals, shadowing, accidental global writes.
- **Busted spec scoping.** luacheck can give busted globals only to spec files: `files["spec"] = { std = "+busted" }` (https://luacheck.readthedocs.io/en/stable/config.html) (unverified: search snippet only).
- **Editor annotations.** Ketho/vscode-wow-api (MIT, https://github.com/Ketho/vscode-wow-api) generates LuaLS annotations for editors (unverified: licence from a search snippet). Do not vendor the generated files; the enum data come from another repo whose licence was not checked.

## How this client restricts it

- The API surface is defined by Blizzard's published API documentation and UI source. Names the client does not have must be caught before the game sees them, and secret-value rules (see `testing-ci.md`) are not visible to a name check.

## What our addons do today

- **Lint**: `tools/src/lint.rs` checks TOC fields, file lists, `addon.json`, Lua 5.1 syntax (full_moon), and that each addon has an identical `SettingsKit.lua`.
- **Conformance**: `tools/src/conformance.rs` reports unknown global names and unknown C-namespace calls against the snapshot (`the global name X is not in the API of this client and the addon does not define it`, around lines 416–420). Names come from `tools/api/forever-api.json` and `tools/harness/names.lua`.
- **Snapshot**: `cargo dev api-snapshot` builds `tools/api/forever-api.json` from Blizzard's API docs; `cargo dev ui-names` builds `tools/api/forever-ui.json` from the UI source. Both run with `--check` in `.github/workflows/ci.yml`; the API snapshot check is the gate.
- **Daily drift**: `.github/workflows/api-drift.yml` runs both checks against the newest Blizzard source and fails on either step.

## Known defects

- The 2026-12-04 drift run failed on the UI-names step: `tools/api/forever-ui.json differs ... changed mixins.WorldMapMixin` (run 47355381800). The API snapshot step passed in that run.
- Lint does not catch unused locals, shadowing or accidental global writes. Conformance catches only names, not these.

## Agreed changes

| rank | owner | change |
|---|---|---|
| 1 | Manager | Make the UI-names step in `api-drift.yml` a warning plus a GitHub issue; keep the API snapshot check as the failing gate. |
| 2 | Harness | Add unused-local, shadowing and accidental-global-write warnings: either a `.luacheckrc` run in CI or a check in `lint.rs`. A `.luacheckrc` is the lower-effort route. |

## Sources

- Local: `tools/src/lint.rs`, `tools/src/conformance.rs`, `tools/api/forever-api.json`, `tools/api/forever-ui.json`, `.github/workflows/ci.yml`, `.github/workflows/api-drift.yml`
- Web: https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc · https://luacheck.readthedocs.io/en/stable/config.html · https://github.com/Ketho/vscode-wow-api
