# Testing and CI: how other addon projects catch defects, and how bug reports arrive

Research session, read-only. No tracked file was edited. Nothing was run from third-party code.

## 1. What our project already does

| Layer | Ours | Where |
|---|---|---|
| Manifest, file list, Lua 5.1 syntax, settings kit identity | `cargo dev lint` (full_moon parser) | `tools/src/lint.rs` |
| Every API name used by addons exists in the client | `cargo dev conformance` against snapshot | `tools/src/conformance.rs`, `tools/api/forever-api.json` |
| Addons run in a Lua stand-in of the client | `cargo dev test`, harness | `tools/harness/01-api.lua` to `04-world.lua`, `driver.lua`, `scenarios/` |
| Snapshot matches Blizzard's API docs | `api` job, `api-snapshot --check` | `.github/workflows/ci.yml` |
| Daily check of newest Blizzard docs | `API drift` job, cron 06:00 UTC | `.github/workflows/api-drift.yml` |
| In-game truth for secret-value rules | `tools/ingame-probe` | answers file `tools/ingame-probe/answers.txt` (build 70938) |

## 2. What the failed "API drift" job actually says

Three consecutive scheduled runs failed: 2026-12-02 (run 46790176673), 2026-12-03 (47052465923), 2026-12-04 (47355381800).

The log of the 12-04 run shows the failing step is the **UI names** check, not the API snapshot:

```
tools/api/forever-ui.json differs from the UI files in ui-source/Interface/AddOns:
  changed  mixins.WorldMapMixin
```

So Blizzard's UI source changed one mixin the addons depend on. The job's design (`continue-on-error` on both steps, then `exit 1` if either fails) turns a routine upstream change into a red build that nobody is paged for. The job is also pinned to `source.txt` (`https://github.com/Gethe/wow-ui-source`, commit `c01a87b5`), so the failure says "newest differs from pin", which is information, not a defect in our code.

Evidence: `gh run view 47355381800 --log`, `.github/workflows/api-drift.yml` (the final "Fail if the game changed" step).

## 3. Comparison with other addon projects

### Offline mocks and test frameworks

- **wowless** (`wowless/wowless`, GitHub). Described in search results as "a headless WoW client Lua and FrameXML interpreter, intended for addon testing." It runs the real FrameXML and widget code, which is closer to the game than a hand-written stub. **Licence not verified**: the snippet did not show it. Do not copy code or vendor it until `https://github.com/wowless/wowless` LICENSE is read. Source: https://github.com/wowless/wowless (found via search; the profile page https://www.github.com/ChrisKader pins it).
- **wowUnit** (`met/wowUnit`, forked from Mirroar/wowUnit): unit tests run *inside the game client*. Catches what only the real client shows, but needs the player to run it, so it is a player-side or manual check, not CI. https://github.com/met/wowUnit
- **Jaliborc/WoWUnit**: same in-game idea, loaded as an optional dependency in the .toc. https://github.com/Jaliborc/WoWUnit
- **Mechanic** (`Falkicon/Mechanic`): an offline sandbox with API stubs, mentions Busted. https://github.com/Falkicon/Mechanic
- Our harness is the same class as wowless (a stand-in), but it is hand-written. Its distinguishing feature is the secret-value rules.

### Static checks

- **luacheck with a WoW globals list.** BigWigs' Capping addon keeps a `.luacheckrc` listing WoW API functions, global tables and strings, and its own globals. https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc . luacheck also supports per-directory `std` for busted specs: `files["spec"] = { std = "+busted" }` (docs: https://luacheck.readthedocs.io/en/stable/config.html and https://luacheck.readthedocs.io/en/stable/cli.html). **We have no `.luacheckrc`.** Our `lint.rs` only proves the files parse. It does not catch an undefined global (a typo in a name the conformance check never sees, such as a local helper), unused variables, shadowed locals, or accidental global writes. This is the largest gap in static checking.
- **Ketho/vscode-wow-api** (MIT, per its README badge: https://github.com/Ketho/vscode-wow-api). It generates LuaLS annotations from Blizzard's API docs, the Warcraft Wiki and enum data. Editor-side. The annotations are not run in CI, but a lua-language-server check in CI (`lua-language-server --check`) could use them. Caution: the enum/GlobalStrings data come from another repo (Ketho's BlizzardInterfaceResources) whose licence was not checked; do not vendor the generated files into the repo.
- **Stanzilla/vscode-wow-api** is a fork of the same idea (https://github.com/Stanzilla/vscode-wow-api).

### CI for addons

- **BigWigs packager** (`BigWigsMods/packager`). Packages and uploads to CurseForge, WowInterface, Wago and GitHub Releases from a tag, driven by `.pkgmeta`. Its GitHub Actions usage: `actions/checkout` with `fetch-depth: 0`, then `BigWigsMods/packager@v2`. https://github.com/BigWigsMods/packager and https://warcraft.wiki.gg/wiki/Using_the_BigWigs_Packager_with_GitHub_Actions . Our `publish.yml` and `release.yml` do the same job by hand; compare before changing anything.
- Common pattern seen in real addons: luacheck action, then packager, in one workflow (`nebularg/actions-luacheck`). Source: the search result snippet describing a Kui/Stanzilla-style workflow (https://www.Github.com/Stanzilla/Kui_Stanzilla/actions/runs/4891564172/workflow).

### In-game crash capture and bug reports

- **BugGrabber / BugSack** (https://www.curseforge.com/wow/addons/bug-grabber , https://www.curseforge.com/wow/addons/bugsack). BugGrabber owns the game's Lua error handler and stores errors in `!BugGrabber.lua` under `WTF/Account/<ACCOUNT>/SavedVariables/`. BugSack is the viewer. A player can send that file back; no export button was found for BugSack itself.
- **RL BugFolder** (https://www.curseforge.com/wow/addons/rl-bugfolder) has an export viewer (`/rlbug export`).
- **ForeverBugs** (https://www.curseforge.com/wow/addons/foreverbugs) exports a selected error or the filtered list as Markdown (`/fbugs export`). It warns that only one addon can own the error handler, so the player must disable other collectors. That warning applies to us if we add a collector.
- **Zbugs Forever** and **Bugsy** are other collectors of the same kind (https://www.curseforge.com/wow/addons/zbugs , https://www.curseforge.com/wow/addons/bugsy).

## 4. Local evidence that matters for the harness

From `tools/ingame-probe`-style answers in the sibling notes (`harness-probe-answers.md`, read 2026-11-17 probe on build 70959):

- In-game, `UnitHealth` and `UnitPower('player')` are secret **out of a fight too**. The stand-in (`tools/harness/01-api.lua`) only makes them secret in a fight. The stand-in is therefore too lenient on health and power.
- `== 1` and `if` on a secret boolean raise errors in the game; the stand-in cannot raise them.
- The stand-in makes NPC name/GUID/class secret in a fight; the game left them plain. The stand-in is stricter there.
- The committed `answers.txt` is from build 70938 (2026-11-16), the newer probe is build 70959. Nothing from the newer run is in the repo.

None of these are caught by any current CI job, because the probe answers are not compared with the stand-in.

## 5. Ranked changes for the Harness and Manager owners

Ranked by defects they would catch before players do, weighed against cost.

1. **Stop the daily API drift job from failing the build on a UI-names change alone (Manager).** Three red runs in three days, the latest caused by `mixins.WorldMapMixin` changing upstream. Change the job to open one issue or write a step summary with the diff, and keep the red status for the snapshot check only. Evidence: run 47355381800 log; `.github/workflows/api-drift.yml` last step. Cost: small.

2. **Add a `.luacheckrc` at the repo root with the WoW globals (Manager, with Harness input on the globals list).** Catches undefined globals, accidental global writes, unused locals and shadowing across all nine addons; it is the single biggest gap in static checking. Start from the globals in `tools/api/forever-api.json`. Run it in `ci.yml` next to `cargo dev lint`. Evidence: https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc ; https://luacheck.readthedocs.io/en/stable/config.html . Cost: medium (warnings triage on first run).

3. **Compare the stand-in with the newest in-game probe answers in CI (Harness).** Add a check that runs every case in `tools/ingame-probe/answers.txt` against `tools/harness` and fails when the stand-in disagrees. First, commit the build 70959 answers (the sibling note has 62 + 28 cases). Also fix the known differences in section 4: health and power secret out of a fight; `==` and `if` on a secret value must error. Evidence: `harness-probe-answers.md` in the shared notes folder. Cost: medium.

4. **Make the secret-value rules errors in the stand-in, not silent passes (Harness).** The stand-in cannot raise the comparison and boolean-test errors the game raises, so a `== 1` on `UnitHealth` passes CI and crashes for players. Add the two errors to `01-api.lua` and a scenario per rule. Evidence: section 4 above. Cost: small–medium.

5. **Add an error-capture path for players, with a documented export (Manager).** We have no way for a player to send a Lua error back. Option: a small saved-variable ring buffer of the last 50 errors (via `seterrorhandler` chaining, not replacing) plus a `/fa bugs` command that prints a Markdown block to copy. The ForeverBugs warning applies: chain the existing handler and do not own it. Evidence: https://www.curseforge.com/wow/addons/foreverbugs ; https://www.curseforge.com/wow/addons/bug-grabber . Cost: medium. Needs a Manager decision on privacy (the buffer holds addon names and file paths).

6. **Add an editor-side annotation check using lua-language-server (Harness/Manager, optional).** Use Ketho's MIT annotations in the editor only (a `.luarc.json` pointing at a local copy the developer downloads, not vendored). Add a CI `lua-language-server --check` only after the licence of the generated enum data is read. Evidence: https://github.com/Ketho/vscode-wow-api (MIT badge). Cost: small for editor use, medium for CI.

7. **Evaluate wowless as a second opinion for the harness (Harness, research only).** It runs real FrameXML, which would catch a class of mock drift our hand-written stand-in cannot. **Do not adopt before its licence is read** at https://github.com/wowless/wowless and its maintenance status is checked. Evidence: search result for `wowless/wowless`. Cost: large.

8. **Consider the BigWigs packager for `publish.yml` (Manager, low priority).** It would replace hand-written packaging and add GitHub Releases, CurseForge and WowInterface uploads from one tag. Compare its `.pkgmeta` with our `addon.json` flow first. Evidence: https://github.com/BigWigsMods/packager . Cost: medium; only if upload to other sites is wanted.

## 6. Open items

- wowless licence and status: not read; see item 7.
- BugSack export: no built-in export found; SavedVariables path is the practical route.
- The `.luacheckrc` WoW globals template: only one real example (Capping) was read; not verified against a second repo.
- Nothing was run here. The API drift log reading is from `gh run view` output only.

## Sources

- Local: `.github/workflows/ci.yml`, `.github/workflows/api-drift.yml`, `tools/src/lint.rs`, `tools/api/source.txt`
- GitHub runs: 47355381800, 47052465923, 46790176673 (`gh run list --workflow api-drift.yml`)
- Shared notes: `harness-probe-answers.md`
- Web: https://github.com/met/wowUnit · https://github.com/Jaliborc/WoWUnit · https://github.com/Falkicon/Mechanic · https://github.com/wowless/wowless · https://github.com/Ketho/vscode-wow-api · https://github.com/BigWigsMods/packager · https://warcraft.wiki.gg/wiki/Using_the_BigWigs_Packager_with_GitHub_Actions · https://www.github.com/BigWigsMods/Capping/blob/master/.luacheckrc · https://luacheck.readthedocs.io/en/stable/config.html · https://www.curseforge.com/wow/addons/bug-grabber · https://www.curseforge.com/wow/addons/bugsack · https://www.curseforge.com/wow/addons/foreverbugs · https://www.curseforge.com/wow/addons/rl-bugfolder

🤖 Generated with [Claude Code](https://claude.com/claude-code)
