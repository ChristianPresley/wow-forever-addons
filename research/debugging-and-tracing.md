# Debugging and tracing WoW addons — what this project should adopt

Research session, 2026-12-04. Read-only; no tracked file changed. Sources are linked; claims marked
**(unverified on 16001)** have not been checked against this client and should become probe cases.

## What the project already has

| Piece | Where | Covers |
|---|---|---|
| Lua stand-in | `tools/harness` (`01-api.lua` RULES / UNKNOWN, `driver.lua`, scenarios) | secret-value rules from `SecretPredicatesDocumentation.lua`, replaced-global taint, runaway loops, unsaveable SavedVariables, `--caught` pcall report |
| In-game probe | `tools/ingame-probe/ForeverProbe` | which results are secret in/out of a fight; `==`, table key, `tostring` on secrets |
| Forever Trace | `addons/ForeverTrace` | error record (`errors`, `events`, `marks`, `sessions`), kinds `error/blocked/forbidden/taint/warning/reported`, screenshot per error, `/ftrace test` |
| Docs | `docs/addon-development.md` §§ "What makes an error show", debugging lines 286-304 | `scriptErrors`, `/fstack`, `/etrace`, `/dump` |

Gaps: stand-in admits it cannot model taint other than replaced globals (doc line 274) or `==` on a
secret (line 280); nothing reads `Logs/taint.log`; no profiling helper; no taint-path assertion.

## Techniques

### 1. Taint and "action blocked"
- **How it arises.** Every value and function written by addon code carries taint (the addon's name).
  When secure Blizzard code reads a tainted value (a global, a frame field, a table entry) its execution
  becomes tainted; a protected call (`CastSpellByName`, `Frame:Show` on a protected frame in combat,
  `UseAction`…) from tainted execution fires `ADDON_ACTION_BLOCKED` / `ADDON_ACTION_FORBIDDEN` and the
  "Interface action failed because of an AddOn" popup. The blamed addon is the *last* one to taint the
  path, which is often innocent. Classic culprits: assigning a Blizzard global, writing a field on a
  Blizzard frame (`frame.someKey = x`), `UIDropDownMenu` / `UIPanelWindows` edits, `SetAttribute` on
  secure frames, opening Blizzard panels from addon code in combat.
  Sources: [Warcraft Wiki – Secure Execution and Tainting](https://warcraft.wiki.gg/wiki/Secure_Execution_and_Tainting),
  [Warcraft Wiki – ADDON_ACTION_BLOCKED](https://warcraft.wiki.gg/wiki/ADDON_ACTION_BLOCKED).
- **Finding the source: `taintLog`.** `/console taintLog 1` (blocked actions plus the taint that caused
  them), `2` (every global write by addon code — large), `11` (Dragonflight+: adds more detail/stack).
  CVar persists in `Config.wtf`. Output goes to `World of Warcraft/_classic_era_/Logs/taint.log`, flushed
  on `/reload` or logout. Format, one record per event:
  `HH:MM:SS An action was blocked because of taint from <Addon> - <Func>()` followed by
  `Global variable <name> tainted by <Addon> - Interface/AddOns/<Addon>/<file>.lua:<line> <func>()`
  and an `Execution tainted by <Addon> while reading <name> - <file>:<line>` chain, then the Blizzard
  stack. Read it bottom-up: the first "tainted by" line naming a Forever file is the source.
  Source: [Warcraft Wiki – CVar taintLog](https://warcraft.wiki.gg/wiki/CVar_taintLog).
  **Works on this client:** yes, the CVar exists in all current branches; note the doc claim "the game
  writes no Lua error to the disk" is true for Lua errors but *not* for taint — `taint.log` is on disk.
- **API helpers:** `issecurevariable([t,] "name")` returns `isSecure, taintedBy`; `issecure()`;
  `securecall`; `hooksecurefunc` (the safe alternative). Usable from addon code — an in-game self-check
  can ask "is `ToggleAllBags` still secure after our load?" without a log.

### 2. Error capture: BugGrabber / BugSack
- BugGrabber (Public Domain per its repository) calls `seterrorhandler(handler)` as early as possible
  (it ships as a separate, `## LoadOnDemand: 0` library loaded first alphabetically/by `OptionalDeps`),
  keeps the previous handler, de-duplicates by message+stack with a counter, captures `debugstack(3)`
  and `debuglocals(3)`, and listens to `ADDON_ACTION_BLOCKED`, `ADDON_ACTION_FORBIDDEN`,
  `MACRO_ACTION_BLOCKED`, `LUA_WARNING`. It throttles (stops after ~N errors/second to avoid loops).
  BugSack is only the UI (minimap button, sound, chat link). Since 8.x Blizzard's own
  `Blizzard_ScriptErrorsFrame` also uses `seterrorhandler`, and another addon resetting the handler
  silently disables capture — which is why a "handler still ours?" check matters.
  Sources: [BugGrabber repo](https://github.com/funkydude/BugGrabber), [BugSack repo](https://github.com/funkydude/BugSack),
  [Warcraft Wiki – seterrorhandler](https://warcraft.wiki.gg/wiki/API_seterrorhandler).
- **This project:** Forever Trace already does all of this (doc lines 291-304, including `hook` and
  `/ftrace test` per session). Nothing to copy; licence irrelevant. Remaining gap: it records whether
  the hook *was* in place at load, not whether a later addon replaced it.

### 3. Inspection tools
| Tool | What | On 16001 |
|---|---|---|
| `/fstack` (`Blizzard_DebugTools`) | frame stack under cursor; Alt cycles, Ctrl opens `/tinspect` | yes |
| `/etrace` (Event Trace) | live event list with arguments, filterable; can be logged via `EventTrace:LogEvent` | yes — secret arguments print as secret |
| `/dump expr` (`DevTools_Dump`) | pretty-prints a value; recursion depth via `DEVTOOLS_MAX_ENTRY_CUTOFF` etc. | yes; `/dump` of a secret shows `<secret>` **(unverified)** |
| `/tinspect expr` (Table Attribute Display) | browsable table/frame inspector | yes |
| DevTool (successor of ViragDevTool, MIT) | tree browser of tables, function call logging, event monitor | works out of combat; walking a table holding secrets in combat risks errors in DevTool itself |
| `/api` (Blizzard_APIDocumentation) | in-game API docs with secret flags | yes — same source as `tools/api/forever-api.json` |
Sources: [Warcraft Wiki – Blizzard_DebugTools / /fstack, /etrace](https://warcraft.wiki.gg/wiki/MACRO_fstack),
[DevTool](https://github.com/brittyazel/DevTool), [ViragDevTool](https://github.com/varren/ViragDevTool).
Recommendation: document them; do not depend on DevTool (third-party UI, untested against secrets).

### 4. Profiling
- `debugprofilestop()` — ms since `debugprofilestart()`, high resolution, always allowed; the standard
  for micro-timing a handler. `GetTimePreciseSec()` likewise.
- `GetFunctionCPUUsage`, `GetAddOnCPUUsage`, `UpdateAddOnCPUUsage`, `GetFrameCPUUsage` require CVar
  `scriptProfile 1` (+ reload, ~cost to all addons). In 11.x retail Blizzard replaced them with
  `C_AddOnProfiler` (`GetAddOnMetric`, `Enum.AddOnProfilerMetric.RecentAverageTime`, …) always on.
  **On 16001:** check `tools/api/forever-api.json` for `C_AddOnProfiler`; if present use it, the old
  calls may be stubs returning 0 **(unverified)**.
  Sources: [Warcraft Wiki – debugprofilestop](https://warcraft.wiki.gg/wiki/API_debugprofilestop),
  [C_AddOnProfiler](https://warcraft.wiki.gg/wiki/API_C_AddOnProfiler.GetAddOnMetric).

### 5. Secret values as errors (Midnight rules)
From the probe (doc lines 258-264) and Blizzard's `SecretPredicatesDocumentation.lua`:
arithmetic/order comparison → "attempt to perform arithmetic on a secret value"-type error; `==`,
`if secretBool`, secret as table key → error; passing a secret to a function not marked as accepting
it → error; `type()` lies (real type), `tostring`/`format`/`..` produce secret strings that then fail
later — so the stack often points one or more frames *after* the real source. A secret in
SavedVariables fails at logout. Error texts appear in the normal error handler, so Forever Trace sees
them; Forever Trace already writes secrets as the text `secret`.
Diagnosis tip: the useful frame is where the value was *obtained*, not where it failed → tag secrets at
source in the stand-in (see #2 below).

## Ranked list of things to add

1. **Taint-log reader (tooling, `cargo dev` or script).** Parse `Logs/taint.log` into
   `{time, blocked action, addon, file:line, chain}` and filter for `Interface/AddOns/Forever*`;
   report in the same shape as Forever Trace `errors`. Fills the doc's stated blind spot (line 274)
   with on-disk evidence the player already produces once `taintLog 1` is set. Evidence: CVar taintLog page above.
2. **Stand-in: secret-origin tracking.** When `01-api.lua` makes a value secret, record
   `debug.traceback` of the producing call; when an operation fails on it, print "secret from
   UnitHealth at Foo.lua:12". Turns the later-frame failures (§5) into a one-line diagnosis. Pure
   harness change; Lua 5.1 metatables on boxed secrets already give the hook point.
3. **Stand-in: field-taint on Blizzard frames and globals.** Extend the replaced-function check to
   (a) writes of new keys on stand-in Blizzard frames, (b) writes to any Blizzard global listed in the
   API snapshot, (c) `SetAttribute`/`Show` on protected frames while `T.world.secret` (in combat).
   Report as `taint` with the file:line. Evidence: Secure Execution and Tainting page, "common causes".
4. **Forever Trace: `issecurevariable` self-check + handler watchdog.** On login and after each fight,
   check `issecurevariable` for every Blizzard global a Forever addon hooks/reads, and whether
   `geterrorhandler()` is still Trace's; log `kind="taint"`/`"hook-lost"`. Cheap, in-game, no CVar.
5. **Probe: cases for debug-tool behaviour on secrets and profiler presence.** Add: `/dump`-equivalent
   (`DevTools_Dump`) on a secret, `issecurevariable` results, presence/values of `C_AddOnProfiler`,
   `GetFunctionCPUUsage` with `scriptProfile` 0, whether `taintLog` CVar exists (`GetCVar`). Settles the
   **(unverified)** marks above.
6. **Shared `ForeverTrace.Time(label, fn)` helper** around `debugprofilestop`, storing rolling max/avg
   per label in the trace record (and `C_AddOnProfiler` addon totals when present). Gives performance
   regressions (map redraws, bag scans) the same after-the-fact record errors have.
7. **Docs: a "diagnosing a blocked action" recipe** in `docs/addon-development.md`: set
   `/console taintLog 1`, reproduce, `/reload`, run reader (#1), read chain bottom-up; plus `/tinspect`
   and `/api`, and a correction to "the game writes no Lua error to the disk" (taint.log exists).

Not recommended: bundling BugGrabber/BugSack or DevTool (Forever Trace covers capture; DevTool is
untested against secrets), and `scriptProfile 1` for players (global cost).
