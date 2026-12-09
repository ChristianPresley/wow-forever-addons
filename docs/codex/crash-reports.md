# Crash reports from players

Sources checked: 2026-12-05

## How leading addons do it

- **Error grabbers.** BugGrabber (https://www.curseforge.com/wow/addons/bug-grabber) owns the game's Lua error handler and writes captured errors to its SavedVariables file, `!BugGrabber.lua`, under `WTF/Account/<ACCOUNT>/SavedVariables/` (unverified: search snippet only). BugSack (https://www.curseforge.com/wow/addons/bugsack) is the viewer. No export button was found for BugSack itself (unverified); the file is the route.
- **Export viewers.** RL BugFolder (https://www.curseforge.com/wow/addons/rl-bugfolder) has an export viewer (`/rlbug export`) (unverified). ForeverBugs (https://www.curseforge.com/wow/addons/foreverbugs) exports the selected or filtered errors as Markdown (`/fbugs export`) and warns that only one addon can own the error handler (unverified: search snippets only).
- **Other collectors.** Zbugs Forever (https://www.curseforge.com/wow/addons/zbugs) and Bugsy (https://www.curseforge.com/wow/addons/bugsy) (unverified: search snippets only).

## How this client restricts it

- Addons cannot read the combat log, and secret values (health, power, auras, casts) cannot be inspected in addon code, so an error report should carry the addon name, file, line and message, not game values.
- Only one addon can own the Lua error handler; a collector must chain the existing one rather than replace it.

## What our addons do today

- No addon has an in-game error capture. The addons under `addons/<Addon>/` define no error handler and save no error history; a player who hits a Lua error sees only the game's default display.

## Known defects

- None recorded: there is no reproduced player report in the repository. Whether players currently send BugSack files is unknown (unverified).

## Agreed changes

| rank | owner | change |
|---|---|---|
| 1 | Manager | Decide whether to add a small error ring buffer (about 50 errors: addon, file, line, message; no player data) in SavedVariables, chaining `seterrorhandler`, plus a `/fa bugs` command that prints a Markdown block to copy. Decide privacy first. |

## Sources

- https://www.curseforge.com/wow/addons/bug-grabber · https://www.curseforge.com/wow/addons/bugsack · https://www.curseforge.com/wow/addons/rl-bugfolder · https://www.curseforge.com/wow/addons/foreverbugs · https://www.curseforge.com/wow/addons/zbugs · https://www.curseforge.com/wow/addons/bugsy
