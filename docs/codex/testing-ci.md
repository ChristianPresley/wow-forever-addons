# Testing, linting and CI

Sources checked: 2026-12-05

## How leading addons do it

- **Headless client stand-ins.** wowless (https://github.com/wowless/wowless) runs the real FrameXML and widget code headless for addon tests. Licence MIT, copyright Ferronn; vendored code keeps its own licence; project marked pre-alpha (confirmed: LICENSE and README read by one fetch, 2026-12-05). Technique: run the real UI code rather than hand-written stubs.
- **In-client unit tests.** wowUnit (https://github.com/met/wowUnit) and WoWUnit (https://github.com/Jaliborc/WoWUnit) run inside the game. They catch what only the real client shows, but someone must run them by hand, so they are not CI (unverified: search snippets only).
- **Stub sandboxes.** Mechanic (https://github.com/Falkicon/Mechanic) ships API stubs and mentions Busted (unverified: search snippet only).
- **Lint configs for WoW globals.** BigWigs' Capping addon lists WoW globals and its own in `.luacheckrc` (https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc) (unverified: search snippet only). luacheck can scope busted globals to spec files with `files["spec"] = { std = "+busted" }` (https://luacheck.readthedocs.io/en/stable/config.html) (unverified: search snippet only).
- **Editor annotations.** Ketho/vscode-wow-api (MIT, https://github.com/Ketho/vscode-wow-api) generates LuaLS annotations from Blizzard's docs (unverified: licence from a search snippet; the enum data come from another repo whose licence was not checked).
- **Packaging from tags.** BigWigs packager (https://github.com/BigWigsMods/packager), used in GitHub Actions with `fetch-depth: 0` and `BigWigsMods/packager@v2` (https://warcraft.wiki.gg/wiki/Using_the_BigWigs_Packager_with_GitHub_Actions) (unverified: search snippet only).

## How this client restricts it

- Secret values: health and power are secret out of a fight too, per the game's own answers (`tools/ingame-probe/answers.txt`, build 70959 section; committed up to build 71091). Comparing a secret with `==` and a truth test on a secret boolean raise errors in the game.
- The stand-in makes health and power secret only in a fight, so it is too lenient there. It makes NPC name, GUID and class secret in a fight, which the game does not; so it is stricter there.
- No combat log; taint on protected frames; addon code cannot call protected actions from timers (`ADDON_ACTION_BLOCKED` seen in the probe answers).

## What our addons do today

- **Lint**: `tools/src/lint.rs` checks TOC fields, file lists, `addon.json`, Lua 5.1 syntax (full_moon), and that each addon has an identical `SettingsKit.lua`.
- **Conformance**: `tools/src/conformance.rs` reports any name the addon uses that is not in the client's API, and any unknown global the addon does not define (`the global name X is not in the API of this client and the addon does not define it`, around lines 416–420). Names come from `tools/api/forever-api.json` and `tools/harness/names.lua`. So unknown-global checks already exist, from the API snapshot.
- **Harness**: `tools/harness` (`01-api.lua` to `04-world.lua`, `driver.lua`, `scenarios/`), run by `cargo dev test`. `tools/src/harness.rs` checks the stand-in against the probe answers (`the_stand_in_answers_the_probe_as_the_game_client_did`).
- **CI**: `.github/workflows/ci.yml` runs lint, conformance, tests, the marketplace check, a snapshot check against Blizzard's source at the pinned commit (`tools/api/source.txt`), and the Windows desktop build.
- **Daily drift**: `.github/workflows/api-drift.yml` runs at 06:00 UTC. It fails on either the API snapshot or the UI-names step.
- **Gaps**: no check for unused locals, shadowing or accidental global writes; the stand-in does not raise the game's errors for comparing or testing secret values. Linting detail is in `linting-and-api-checks.md`.

## Known defects

- Daily drift failing three days running (runs 46790176673, 47052465923, 47355381800). The 2026-12-04 log names the failing step: `tools/api/forever-ui.json differs ... changed mixins.WorldMapMixin`. The UI-names step, not the API snapshot, is the cause.
- Stand-in secret-value rules differ from the game (see "How this client restricts it").
- Unknown: the newest probe run (build 71091) answers are committed; the stand-in comparison is in `tools/src/harness.rs`, not re-run here.

## Agreed changes

| rank | owner | change |
|---|---|---|
| 1 | Manager | Make a UI-names change a warning plus a GitHub issue in `api-drift.yml`; keep the API snapshot check as the failing gate. |
| 2 | Harness | Make `==` and truth tests on a secret value raise errors in the stand-in, with one scenario per rule. |
| 3 | Harness | Align health and power secrecy out of a fight with `answers.txt`. |
| 4 | Harness | Add unused-local, shadowing and accidental-global-write warnings to lint: either a `.luacheckrc` run in CI or a check in `lint.rs`. A `.luacheckrc` is the lower-effort route. |
| 5 | Manager | Decide whether to add the player error export described in `crash-reports.md`. |

## Sources

- Local: `tools/src/lint.rs`, `tools/src/conformance.rs`, `tools/src/harness.rs`, `tools/ingame-probe/answers.txt`, `.github/workflows/ci.yml`, `.github/workflows/api-drift.yml`, `tools/api/source.txt`
- Web: https://github.com/wowless/wowless · https://github.com/met/wowUnit · https://github.com/Jaliborc/WoWUnit · https://github.com/Falkicon/Mechanic · https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc · https://luacheck.readthedocs.io/en/stable/config.html · https://github.com/Ketho/vscode-wow-api · https://github.com/BigWigsMods/packager
