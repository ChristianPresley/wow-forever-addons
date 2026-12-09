# Forever Observability: recommended design

Written 2026-12-05 by the Chief of Staff from the four reports in this folder: `capture.md` (Opus), `transport.md` (Sonnet), `viewer.md` (Sonnet) and `prior-art.md` (Haiku). Nothing here has been built or tested.

## Is it worth it

Yes, if the scope stays small. Addons can't send data out while the game runs. Only three sources reach disk:

| Source | When it reaches disk | Use |
|---|---|---|
| `Logs/taint.log` (`/console taintLog 1`) | Live, as far as is known. It is verified to exist on this client; whether it is written immediately is still open (probe P3). | Taint chains, with no addon code needed. This is the most valuable live source for our defects. |
| SavedVariables (`ForeverTraceDB`) | Only on `/reload`, logout or exit | Full errors with stacks and locals, session events, marks |
| `Logs/WoWChatLog.txt` | Live | Only if the chat-channel test below passes |

`WoWCombatLog.txt` holds only server combat events and addons can't write to it, so it is left out.

What you get: errors and taint grouped and linked to our source lines, a timeline per session and reload, and a live taint tail. What you don't get: a true live stream of everything addons do.

## Decisions, and where the reports disagreed

1. **The watcher runs on Windows, not in the container.** `capture.md` proposed tailing `/mnt/d` from WSL, but file-change events from Windows drives don't reach WSL, so polling across 9P is slow. `transport.md`'s Windows watcher wins. It is a Rust binary in `tools/` that polls every 100–250 ms and tracks file identity and offset, so it survives log rotation and truncation when the game restarts.
2. **Live addon lines through chat: test it before deciding.** `capture.md` suggests sending structured lines to a private chat channel, which the chat log records. `prior-art.md` advises against it: chat is restricted in instances, rate-limited and goes to the server. Decision: don't build on it. Harness adds probe P1 (does `WoWChatLog.txt` record a line sent to a private channel, and how fast). If it passes, we can add a small sampled stream of errors and state changes. If not, live data is taint.log only.
3. **No message broker at first.** The load is a few hundred events per second at most, from one user on one machine. Instead, the watcher appends to an NDJSON spool on Windows (the source for replay) and sends batches with HTTP POST to `127.0.0.1:7777`. NATS with JetStream comes later, only if a second consumer appears.
4. **Use OpenTelemetry's field names, not its stack.** Store one flat record type, following OpenTelemetry's log-record fields: time, severity, body, attributes. Use `game.session`, `game.reload`, `addon.name`, `code.filepath`/`code.lineno`, `error.kind` (error, warning, taint, blocked, forbidden), `taint.chain` and `secret.origin` (from Harness `0574533`). No OpenTelemetry collector, no Loki, no Grafana.
5. **Storage is SQLite (WAL mode)** on a container volume.
6. **The viewer is a small custom web page** served by the collector, with these views:
   - live tail (SSE);
   - errors grouped by stack;
   - taint chain reader;
   - timeline per reload;
   - filter by addon;
   - each `Interface/AddOns/<Addon>/<file>.lua:<line>` opens `addons/<Addon>/<file>.lua` at that line, in VS Code or on GitHub.
7. **The container uses WSL's default NAT networking**, with the port published on `127.0.0.1`. Switch to mirrored networking only if forwarding proves unreliable.
8. **No pixel or memory reading.** Both are fragile and their Terms of Service standing is unclear.
9. **Licences:** the combat-log parsers are AGPL or GPL, so we reuse their ideas only, never their code.

## Diagram

```
Windows                                         WSL container
WoW -> Logs/taint.log, (WoWChatLog.txt)
       WTF/.../SavedVariables/ForeverTrace.lua
            |
   wfam-watch.exe (Rust, tools/)
     poll 100-250 ms, offsets in checkpoint.json
     spool/session-<ts>.ndjson (replay source)
            |  HTTP POST /ingest, batched NDJSON, retry
            v  127.0.0.1:7777
                                                collector (Rust or Go, one process)
                                                  dedupe by (file, offset)
                                                  SQLite WAL on a volume
                                                  SSE /stream, GET /replay
                                                  web viewer
```

Startup: one command, for example `cargo dev observe`, starts the container and then the watcher. Expected cost while playing: under 1% CPU and under 100 MB of memory. This is an estimate; nothing has been measured.

## Build order (each step needs the user's go-ahead)

1. **Harness:** probe cases P1 (chat log records a line sent to a private channel), P3 (how fast `taint.log` is written) and how fast SavedVariables appear after `/reload`. This needs one session in the game.
2. **Harness:** a taint.log parser and a ForeverTraceDB parser into the shared record. The Manager's `wfam report` parser (`84beb50`) already reads ForeverTraceDB without running code, so reuse it.
3. **Harness or a new Observability owner:** `wfam-watch` (watcher plus spool), then the collector and viewer container.
4. **Forever Trace:** a sequence number and session id on every event, so the watcher can merge sources and spot gaps. Add the chat stream only if P1 passes.

## Open questions

- P1 and P3 above.
- `prior-art.md` claims that SavedVariables "are not reloaded at startup" on this client. That contradicts normal behaviour and needs checking.
- The WeakAuras Companion and WowUp SavedVariables mechanics and licences are unverified.
- What "WSLC" containers offer compared with Docker in WSL. `transport.md` checked only `wsl --version`; confirm on the real runtime before choosing.
