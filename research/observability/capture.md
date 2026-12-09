# Capture: what data can leave the game, how fast, how reliably

Client: WoW: Forever, interface 16001, build 70959. Game folder `D:\World of Warcraft\_forever_`. Checked 2026-12-05 by reading files as text; the game was not started.

## Recommendation

1. **Primary live channel: `Logs/WoWChatLog.txt`, fed by real chat lines our addons send to a private custom chat channel** (for example `/join fvtrace<random>`), one structured line per event, throttled in Lua. Only text that passes through the chat system as a received message is logged; `ChatFrame:AddMessage` from an addon is almost certainly not (open question P1). This costs server traffic and is rate limited, so it carries a *sampled, compact* stream: errors, state changes, counters, not per-frame data.
2. **Bulk channel: SavedVariables**, written on `/reload`, logout and exit. Forever Trace already keeps a ring buffer; extend it with the same line format so the watcher can merge both sources and fill gaps by sequence number.
3. **Free side channel: `Logs/taint.log`** with `/console taintLog 1` (2 for verbose). It exists on this client and is written live enough to tail. It tells us about taint from our addons with no code from us.
4. **Not useful: `WoWCombatLog.txt`.** It holds server combat events only; an addon cannot add lines to it.

The watcher (WSL container) tails the three files from `/mnt/d/...` by offset, reopens on truncation or rename, and parses SavedVariables after each mtime change.

## Evidence

| Claim | Evidence | Status |
|---|---|---|
| `taintLog` exists on this client | `Logs/taint.log`, 83 KB, entries dated 11/24 03:13:58 to 03:24:15, format `MM/DD HH:MM:SS.mmm  Execution tainted by Questie while reading ... - file:line` followed by an indented stack | Verified |
| taint.log flush timing | Last entry 03:24:15.962, file mtime 03:24:17, game exit 03:24:18 (`AccountData.log.old`). Consistent with either live flushing or flush on exit; the file alone cannot tell | Open (P3) |
| taintLog is not in `Config.wtf` now | No `taintLog` line in `WTF/Config.wtf`; the CVar is session-only or was set by `/console` | Verified |
| No chat log or combat log written yet | Neither `WoWChatLog.txt` nor `WoWCombatLog.txt` is in `Logs/` | Verified; all chat-log claims below come from community knowledge |
| SavedVariables are written on reload/exit only | Folder mtime 11/26 06:52:19 equals `Client.log`/`AccountData.log` mtime at session end; probe file `ForeverProbe.lua` written at the probe run (sibling note `harness-probe-answers.md`) | Verified for exit; delay after `/reload` open (P4) |
| Addons cannot write files or sockets | Long-standing API surface; nothing in 16001 adds it | Accepted |
| Combat log events are closed to addons under Midnight rules | Project background | Accepted; the file is still written by the client |
| Chat log records received chat (say, party, channel, whisper, system) and flushes in buffered blocks | Community knowledge (retail behaviour: buffered, often flushed every few KB or on `/chatlog` toggle and logout) | Unverified here (P1, P2) |
| `SendChatMessage` to a custom channel is throttled server-side and by the client (`ChatThrottleLib` keeps around 800 B/s with bursts) | Common addon practice | Unverified for this realm (P5) |
| `C_ChatInfo.SendAddonMessage` is not written to the chat log | Addon messages are not chat lines | Believed; P6 |

## Terms of Service

Reading files the client writes itself and reading SavedVariables from outside the game is how many accepted tools work (combat log uploaders, auction data uploaders). Nothing here automates play, reads memory or injects input. Posting to a custom channel is ordinary chat; keep the volume low and the channel private (password with `/password`) so it is not spam. Pixel reading and memory reading are out of scope. Re-check the current Blizzard EULA wording before publishing the tool.

## Trace line format

One line, ASCII, under 230 bytes so it fits one chat message (limit 255) after the channel prefix:

```
FT1|<sid>|<seq>|<t>|<addon>|<lvl>|<kind>|<k=v;k=v>
```

- `FT1`: magic and version, so the parser can find our lines among real chat.
- `sid`: session id, 6 base36 chars, made at `PLAYER_LOGIN` from `time()` and `GetServerTime()` and a `math.random` draw; a new one after every `/reload` (SavedVariables carry the previous `sid` so the watcher links them).
- `seq`: per-session counter in base36, increasing by one per line created, including lines dropped by the throttle. A gap means a drop; the SavedVariables buffer fills it later.
- `t`: `GetTimePreciseSec()` delta from session start, milliseconds in base36.
- `addon`: short code (`FT`, `FB`, `FG`...). `lvl`: `E W I D`. `kind`: `err`, `evt`, `state`, `metric`, `hb`.
- payload: escaped `k=v` pairs; `|` written as `\p` (also avoids the chat `||` escape problem), no newlines. Never put a secret value in a payload: test with `issecretvalue` first and write `?`.
- A heartbeat line (`hb`) every 30 s gives the watcher liveness and the last `seq`.

The same lines go into `ForeverTraceDB.lines` (ring buffer, say 5000), so the SavedVariables path and the chat path share a parser.

Throttle in Lua: token bucket of 1 line/s with a burst of 5 for chat; everything else goes only to the buffer. Errors jump the queue.

## Probe cases for Harness (`tools/ingame-probe`)

- **P1** Does `DEFAULT_CHAT_FRAME:AddMessage("FT1|probe")` appear in `WoWChatLog.txt`? Compare with `print()` and with a line sent to a private channel.
- **P2** Chat log flush: send 1, 10, 100 lines with timestamps; record when each appears in the file (watch mtime and size from outside). Also after `/chatlog` off/on.
- **P3** taint.log flush: cause a known taint at a recorded time and watch the file size from outside.
- **P4** SavedVariables after `/reload`: write `GetServerTime()` before reload; measure file mtime and time to `PLAYER_LOGIN` of the new session.
- **P5** Channel throttle: send bursts of 5, 20, 50 lines to a private channel; count lines in the log and any "throttled" or disconnect message.
- **P6** Do `SendAddonMessage` and `C_ChatInfo` logged variants (`SendAddonMessageLogged`) leave anything in `WoWChatLog.txt`?
- **P7** Does `WoWCombatLog.txt` contain anything an addon causes (none expected), and does advanced logging change its format on this client?
- **P8** Can `SendChatMessage` run from a secure-restricted context or in a fight without taint errors (log to taint.log)?
- **P9** Is `/chatlog` state kept across sessions (CVar `chatLogging`?) so the user does not need to retype it.

## Open questions

- Whether chat-line volume to a private channel is acceptable on the Forever realms (rate limits, silences).
- Whether the chat log line timestamp has milliseconds (affects ordering; `seq` covers it).
- File locking: does the client hold the logs with share-read so a WSL tail through `/mnt/d` sees updates promptly (9P caching may delay)? Polling from a Windows-side shipper may be needed.
