# Debugging, taint and secret values

Sources checked: 2026-12-05

This file covers taint and blocked actions, error capture, inspection tools, profiling, and errors
from secret values. It describes techniques only; no third-party code or data is copied.

Each claim is marked as follows:
- (confirmed) confirmed on a page fetched on the date above.
- (confirmed by probe) answered by our probe on client 16001, build 70959 (2026-11-17).
- **(unverified)** from memory, or the page we fetched did not say.

## How leading addons do it

- **Error capture: BugGrabber and BugSack** (unverified). Its repository page
  (github.com/funkydude/BugGrabber) returned 404. From memory, BugGrabber:
  - replaces the game's handler early with `seterrorhandler`;
  - records each distinct error once with a count, together with `debugstack` and `debuglocals`;
  - listens to `ADDON_ACTION_BLOCKED`, `ADDON_ACTION_FORBIDDEN` and `LUA_WARNING`;
  - stops recording when errors come too fast.

  BugSack is the window that shows the list. The weak point of this design is that any later addon
  can call `seterrorhandler` and take capture away. `seterrorhandler(errFunc)` passes one argument,
  the message (confirmed).
- **Inspection: DevTool** (confirmed), MIT-licensed, "a continuation of the amazing ViragDevTool addon".
  It is a tree browser for tables and has History, Events and function call log tabs. Its
  repository was **archived on 2026-08-22**. Browsing a table that holds secret values in a fight
  probably raises errors inside it (unverified).
- **Blizzard_DebugTools**, in the game since 3.2 (confirmed):

  | Command | What it does |
  |---|---|
  | `/fstack` (`/framestack`) | shows the frames under the mouse cursor |
  | `/etrace` (`/eventtrace`) | opens or closes the event trace window; the wiki page is marked out of date |
  | `/dump expr` | prints the value in chat, up to 30 entries of a table; it has no alias |
  | `/tinspect` (`/tableinspect`) | opens the table inspector |

  What `/dump` shows for a secret value is unverified.
- **Taint hunting.** Developers set `/console taintLog 1`, reproduce the problem, then read
  `Logs\taint.log`. The log is "written periodically and once at logout" (confirmed).
  - The record format is unverified: blocks that start with "An action was blocked because of taint
    from…", followed by "Global variable … tainted by <Addon> - <file>:<line>". The usual advice is
    to read a block from the bottom up.
  - `issecurevariable([t,] name)` returns `isSecure, taintedBy` (unverified; no fetched page documents it).
  - `hooksecurefunc` is the standard hook that does not spread taint (confirmed).
- **Profiling.**
  - `debugprofilestop()` returns the milliseconds since `debugprofilestart()` and does not stop the
    timer (confirmed).
  - Newer addons read `C_AddOnProfiler.GetAddOnMetric(name, metric)`, which needs no `scriptProfile`
    (confirmed). Its metrics are `SessionAverageTime`, `RecentAverageTime`, `EncounterAverageTime`,
    `LastTime`, `PeakTime` and `CountTimeOver1Ms` up to `…1000Ms`.
  - The older `GetFunctionCPUUsage` and `GetAddOnCPUUsage` need `scriptProfile 1` and a reload
    (unverified); whether they still return data is unverified.

## How this client restricts it

- **Taint.** "Any new data written by already-tainted execution becomes also tainted" (confirmed).
  - A protected call from tainted code is refused, and the error handler reports it (confirmed).
  - The game names the last addon that touched the path, which is often not the culprit (unverified).
- **`taintLog` levels** (confirmed):

  | Level | What it logs |
  |---|---|
  | 0 | nothing (the default) |
  | 1 | blocked actions and the taint that led to them |
  | 2 | reads and writes of global variables |
  | 3 | upvalues (added in 12.0.0) |
  | 4 | table fields (added in 12.0.0) |
  | 5 | writes of secret values (added in 12.0.1) |
  | 11 | no difference |

  Whether 16001 accepts level 5 is unverified. The file is `Logs\taint.log`; on this install it is
  probably `_forever_\Logs\taint.log` (unverified).
- **Secret values: the wiki rules** (confirmed). "The result will be an immediate Lua error" for tainted
  code that does any of these with a secret value:
  - arithmetic;
  - comparison;
  - a test of a secret boolean;
  - `#`;
  - use as a table key;
  - indexing;
  - a call.

  These are allowed:
  - storing it;
  - passing it to a function;
  - concatenation;
  - `string.format`, `string.concat` and `string.join`.

  The test functions are `issecretvalue(v)` and `canaccessvalue(v)`.
- **Secret values: the probe on 16001** (confirmed by probe):
  - `== 1` fails with "attempt to compare".
  - `~= nil` gives a plain result.
  - A table key is an error.
  - `if` on a secret boolean fails with "attempt to perform boolean test".
  - `type` gives `"number"`.
  - `tostring`, `format` and `..` give a secret string.
  - In a fight, `C_UnitAuras.GetAuraDataByIndex` fails with "Auras cannot be accessed when secret
    while tainted".
  - `UnitHealth`, `UnitPower('player')` and `UnitInRange` are secret out of a fight too.
- **Where the failure shows.** It is often one or more calls after the line that got the value,
  because a secret string or number travels on before it is used. So diagnose where the value
  came from.
- **Profiling.** `C_AddOnProfiler`, `GetFunctionCPUUsage`, `GetAddOnCPUUsage` and
  `debugprofilestop` are all in `tools/api/forever-api.json`. `issecurevariable` is not, because it
  is a plain Lua global.

## What our addons do today

- **Forever Trace** (`addons/ForeverTrace/Capture.lua`) does **not** use `seterrorhandler`.
  - It hooks `ScriptErrorsFrame:DisplayMessageInternal` with `hooksecurefunc`
    (`Capture.lua` lines 3-13). The game's handler stays in place and no game code runs as addon
    code. Another addon's call to `seterrorhandler` would still bypass this hook.
  - Blocked actions and warnings come from `ADDON_ACTION_BLOCKED`, `ADDON_ACTION_FORBIDDEN` and
    `LUA_WARNING` (`Capture.lua` lines 410-429).
  - It reads the stack with `debugstack` (line 176) and tests with `issecretvalue` before it uses
    each value.
  - It removes duplicates, counts them and takes a screenshot of each error. Each session records
    `hook` (the hook was in place) and `test` (`/ftrace test` was seen), as described in
    `docs/addon-development.md` lines 291-304.
  - A secret value is stored as the text `secret` (`Core.lua` line 52).
- **The stand-in** (`tools/harness/01-api.lua`, `RULES` and `UNKNOWN`):
  - It makes values secret in a fight, following `SecretPredicatesDocumentation.lua`.
  - It reports a replaced Blizzard global as taint, a loop without an end, and a value that cannot
    be saved.
  - `--caught` lists the errors that a `pcall` caught.
  - Lua 5.1 cannot raise an error on `==` or `if` with a secret value without rewriting the
    addon's source. `__eq` runs only for two tables or two userdata, and a truth test has no
    metamethod.
- **The probe** (`tools/ingame-probe/ForeverProbe/Core.lua`) answers which values are secret in a
  fight and out of one, and how the game treats `==`, table keys and `tostring` on a secret value.

## Known defects

1. The stand-in cannot raise the errors for `==` or `if` on a secret value
   (`docs/addon-development.md` line 280).
2. The stand-in makes values secret only in a fight. The game makes health, power and range secret
   out of a fight too, and leaves an NPC's name, GUID and class plain, where the stand-in makes them
   secret (probe run of 2026-11-17).
3. The stand-in models only one kind of taint, a replaced global (`docs/addon-development.md` line 274).
4. Nothing reads `taint.log`. The doc line "The game writes no Lua error to the disk" does not
   mention that taint is written to disk.
5. Forever Trace cannot tell when another addon has taken over errors with `seterrorhandler`.
   Today only `/ftrace test` proves that capture works.
6. There is no timing record, so a slow handler leaves no trace.
7. The answers from the probe run of 2026-11-17 are not yet in `tools/ingame-probe/answers.txt`.
8. These are unverified: BugGrabber's design and licence (its page returned 404), the format of a
   `taint.log` record, the text of the error for a secret value, and the return values of
   `issecurevariable`.

## Agreed changes

These are proposals until each owner confirms them with the Chief of Staff.

| Rank | Owner | Change |
|---|---|---|
| 1 | Harness | Record where each secret value was made (the call and its stack), and report that location when a secret fails or reaches SavedVariables. A source rewrite to catch `==` and `if` comes later. |
| 2 | Harness | Make health, power and range secret out of a fight; leave an NPC's name, GUID and class plain in a fight (probe (confirmed by probe)). |
| 3 | Probe | New cases: `taintLog` accepts 5; `DevTools_Dump` of a secret value; `issecurevariable` exists and what it returns; the `C_AddOnProfiler` metrics; `GetFunctionCPUUsage` with `scriptProfile 0`. Copy the 2026-11-17 answers into `answers.txt`. |
| 4 | Trace | At login and after each fight, test that capture still works (raise a known error inside `pcall`, or compare `geterrorhandler()` with the one seen at load), and record `hook-lost` if it does not. |
| 5 | Harness | Report as `taint`: new keys written on Blizzard frames, writes to Blizzard globals, and protected `Show`, `Hide` or `SetAttribute` in a fight. |
| 6 | Trace | Add `ForeverTrace.Time(label, fn)` built on `debugprofilestop`, keeping the maximum and average per label. Add `C_AddOnProfiler` `RecentAverageTime` and `PeakTime` per Forever addon to `sessions`. |
| 7 | Docs | Add a recipe for a blocked action: `taintLog 1`, or 5 for secret values; reproduce; `/reload`; read the log from the bottom up. Correct the line about "no Lua error to the disk". |
| 8 | Tools | Write a `taint.log` reader that keeps the records naming `AddOns/Forever*`, but only after a real log has confirmed the record format. |

## Sources

- https://warcraft.wiki.gg/wiki/Secure_Execution_and_Tainting
- https://warcraft.wiki.gg/wiki/CVar_taintLog
- https://warcraft.wiki.gg/wiki/CVar_scriptProfile
- https://warcraft.wiki.gg/wiki/Secret_Values
- https://warcraft.wiki.gg/wiki/API_seterrorhandler
- https://warcraft.wiki.gg/wiki/API_debugprofilestop
- https://warcraft.wiki.gg/wiki/API_C_AddOnProfiler.GetAddOnMetric
- https://warcraft.wiki.gg/wiki/Blizzard_DebugTools, with the MACRO_framestack, MACRO_eventtrace,
  MACRO_tableinspect and MACRO_dump pages
- https://github.com/brittyazel/DevTool (MIT, archived)
- Not reachable: https://github.com/funkydude/BugGrabber (404).
- Read only in part: https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes
