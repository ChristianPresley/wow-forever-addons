# Damage meter

Sources checked: 2026-12-05. Techniques only; no third-party code is copied here.

## How leading addons do it

Read: wiki [GetCombatSessionFromType](https://warcraft.wiki.gg/wiki/API:C_DamageMeter.GetCombatSessionFromType), [Secret Values](https://warcraft.wiki.gg/wiki/Secret_Values), [Patch 12.0.0 API changes](https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes) (in part); the [Details! issue list](https://github.com/Tercioo/Details-Damage-Meter/issues) (titles only); the [Details! CurseForge page](https://www.curseforge.com/wow/addons/details).

- Licence (confirmed, CurseForge): Details! is All Rights Reserved. Ideas only.
- Version seen (confirmed): Details.20261124.15450.172 (2026-11-24). Its page says it "implements new data not available on Blizzard Damage Meter".
- Open issues (confirmed titles only, bodies unread): secret-value errors in class guessing, inspect and the Midnight breakdown module; "secret number value taint part 2"; a stale combat flag blocking the player breakdown. Lesson: code that compares or indexes a possibly secret field fails on some client sooner or later.
- (unverified) Details! polls after a fight until values stop being secret; another addon's changelog (seen only in a search snippet) says `amountPerSecond` can be nil, zero or secret while `totalAmount` is set.

## How this client restricts it

- API: `GetAvailableCombatSessions`, `GetCombatSessionFromID/FromType`, `GetCombatSessionSourceFromID/FromType`, `IsDamageMeterAvailable`, `ResetAllCombatSessions`; events `DAMAGE_METER_COMBAT_SESSION_UPDATED`, `DAMAGE_METER_CURRENT_SESSION_UPDATED`, `DAMAGE_METER_RESET`; CVar `damageMeterEnabled` (default 0). Session types Overall 0, Current 1, Expired 2; meter types 0-8, Deaths 9 and EnemyDamageTaken 10 from 12.0.1.
- Per field: `sourceGUID` and `name` can be secret; `classFilename`, `specIconID`, `isLocalPlayer` never. The session return is tagged secret in combat.
- Tainted code may store, pass, concatenate and `string.format` a secret value; arithmetic, comparison, length, table keys and a boolean test on a boolean are errors. `StatusBar:SetValue` takes a secret. Combat log events cannot be registered.
- Our probe (`tools/ingame-probe/answers.txt`): `AbbreviateNumbers` takes a secret and returns a secret; with `breakpointData` (a breakpoint of 0 is allowed) it gives two-decimal text; `CreateAbbreviateConfig` with 0 errors.

## What our addons do today

- `addons/ForeverMeter/Data.lua`: every call in `pcall`; `ns.Usable` before any comparison; number text through `AbbreviateNumbers` with own breakpoints, tried once on plain samples, falling back to the game's rules, then to plain two-decimal text.
- `addons/ForeverMeter/Window.lua`: bars with `SetMinMaxValues` / `SetValue` of secret amounts; the spell breakdown is refused for a secret source in a fight, then the player is found again by class. On `PLAYER_REGEN_ENABLED` one `C_Timer.After(2, ...)` runs `ns.SaveFight` (line ~480); `DAMAGE_METER_RESET` resets the view offset.
- `addons/ForeverMeter/Details.lua`: the spell window for one player.

## Known defects

- Secret-value errors in class and spec guessing, inspect and breakdown windows (Details! issue titles, read).
- (unverified) Values staying secret or nil for a while after a fight; session ID lifetime after a reset (no page describes it).

## Agreed changes

| Rank | Owner | Change |
|---|---|---|
| 1 | Meter | Replace the one-shot save 2 s after a fight with a short repeat (for example every 0.5 s for up to 5-10 s) that saves once the values are plain, and mark the entry incomplete if they never are. |
| 2 | Meter | Fall back to `totalAmount / durationSeconds` for a missing `amountPerSecond` when both are plain; test with a stand-in where the value stays secret. |
| 3 | Harness | Make the stand-in raise errors for `==`, `<` and a boolean test on a secret value, as the probe shows the game does. |
| 4 | Meter | Add Deaths and EnemyDamageTaken modes only after an in-game probe (`modeID` already looks them up by name). |

## Sources

- warcraft.wiki.gg pages linked above (CC BY-SA 4.0); Details! issue list and CurseForge page.
- Not readable: Details! README, releases and changelog; session ID lifetime is described on no page found.
- Our probe: `tools/ingame-probe/answers.txt`. Our code: `addons/ForeverMeter/Data.lua`, `Window.lua`, `Details.lua`.
