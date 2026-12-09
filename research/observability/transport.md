# Transport: Windows watcher to a bus in WSL containers

Status: research, 2026-12-05. Only the links below were checked. Figures marked (est.) come from general knowledge and were not measured here.

## Recommendation

Use the smallest stack that survives game restarts and WSL restarts:

1. A Rust watcher on Windows tails the log files with a polling loop. The loop tracks file identity and offset. `notify` is optional and only wakes the loop earlier.
2. The watcher writes every event first to a local append-only NDJSON spool on Windows. A checkpoint file stores offsets, and the spool is the replay source of truth.
3. The watcher then ships batches over HTTP (POST, or one WebSocket) to `127.0.0.1:<port>`. If the container is down, it keeps spooling and retries.
4. One container runs the collector. It persists to SQLite (WAL) or NDJSON, and fans out to the UI over SSE.
5. If a real bus is wanted (several consumers, later cross-tool traces), put NATS with JetStream in the collector container, one stream per session. Add it as a second step, not the first.

The bus is the weakest part of this design: single user, a few hundred events per second at peak, and one machine. A broker adds a process and a failure mode without adding capability. The one thing a broker does give is durable replay with consumer offsets, and the Windows spool plus SQLite already covers that.

## Diagram

```
 Windows host                                  WSL container(s)
 ------------                                  ----------------
 WoW writes Logs/*.txt  ----+
 SavedVariables (on reload) |
                            v
 [watcher.exe (Rust)]
   poll 100-250 ms, tail -F semantics
   spool\session-<ts>.ndjson  (append-only, fsync per batch)
   checkpoint.json (file id, offset)
        |
        |  HTTP POST /ingest (batched NDJSON)   127.0.0.1:7777
        |  (retry with backoff; resume from checkpoint)
        v
 ---------------------- localhost forwarding / mirrored ----------------------
                                                [collector]
                                                  - dedupe by (file, offset)
                                                  - SQLite WAL or NDJSON on a volume
                                                  - SSE /stream  -> viewer UI
                                                  - GET /replay?session=...
                                                (optional later: NATS JetStream
                                                 stream per session between
                                                 collector and consumers)
```

## Bus comparison (single user, low volume, low latency)

| Option | Fit | Notes |
|---|---|---|
| Plain HTTP POST plus SSE | Best first choice | No broker. A Windows `reqwest` client is enough. SSE gives the browser UI live data with auto-reconnect and `Last-Event-ID` for resume. Replay is whatever the collector stores. |
| Unix socket / named pipe | Poor here | Windows cannot reach a socket inside a WSL container. Only helps if the collector also runs on Windows, which loses the container goal. |
| NATS with JetStream | Best if a bus is required | One static binary, small image, simple config. JetStream gives durable streams, replay by sequence or time, and retention limits (age, bytes). Windows client talks plain TCP 4222. Rust client: `async-nats`. |
| Redis Streams | Acceptable | Replay via `XRANGE`, retention via `MAXLEN`. Requires AOF for durability. Heavier than NATS for this job. Licensing changed over time, so check the distribution before using. |
| Redpanda / Kafka | Overkill | Strong replay and retention, but a heavy JVM or large C++ runtime, and needs more memory (est. hundreds of MB to GB). Not justified for hundreds of events per second. |
| MQTT (Mosquitto) | Poor for replay | Light and easy, but retained messages keep only the last value per topic. No log replay without an extra store. |

## Tailing on Windows

Files: `Logs/taint.log`, `Logs/WoWChatLog.txt`, `Logs/WoWCombatLog.txt`. SavedVariables change only on reload or logout.

- Use polling every 100 to 250 ms for the three log files. Stat the file, compare, read the new bytes. At this volume the cost is negligible (est.) and it avoids the failure modes below.
- `notify` on Windows uses `ReadDirectoryChangesW`; it also has a `PollWatcher` backend. The docs state that network-mounted filesystems may not emit events, and polling is the workaround. Windows local drives (`D:`) do get events, but the event only says "something changed". You still need your own offset logic, so the crate does not remove the hard part. Use it at most as a wake-up hint on top of the poll.
- Partial lines: keep the offset at the last newline only. Buffer the trailing fragment and do not emit it until a `\n` arrives. The game may flush mid-line.
- Truncation or restart: the game may reopen a log with truncation or write a new file. Treat these as a new generation. Track file identity (volume serial and file index from `GetFileInformationByHandle`, or the file creation time) and the size. If the size is less than the stored offset, or the identity changed, start a new segment from offset 0 and record a `generation` counter in each event. Event key: `(source, generation, offset)`. This makes retries idempotent.
- Open files with `FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE` so the game is never blocked and a rename or delete by the game still works.
- Encoding: read bytes, split on `\n`, decode as UTF-8 lossily per line. Strip a trailing `\r`.
- Session boundary: start a new session id on game launch (detect process start, or a changed identity of the combat log). Store the session id in each event.
- Watch for log rotation by the game itself: WoW writes `Logs/` files per launch in some modes and appends in others. This was not verified here; the generation logic covers both.
- Checkpoint: write `checkpoint.json` atomically (write temp file, then rename) after the batch is acknowledged by the collector or fsynced to the spool.

## Networking from Windows to WSL containers

Installed here: WSL 3.0.5.0, WSLg 1.0.79, kernel 6.18.58.1, Windows 11 build 10.0.26300. Distros listed: Ubuntu-24.04, hd2-re, gh-runner (all stopped).

- NAT mode (default): Windows reaches a WSL service on `localhost` through localhost forwarding. This works for TCP listeners bound inside WSL, and normally survives restarts. The WSL VM IP changes on each boot, so use `localhost`, not the IP.
- Mirrored mode: `networkingMode=mirrored` in `%UserProfile%\.wslconfig` under `[wsl2]`, then `wsl --shutdown`. Windows and WSL share localhost both ways. Microsoft documents it for Windows 11 22H2 and later, and it supports IPv6 and VPN compatibility, though `::1` is not supported. Known issues are reported in the WSL GitHub tracker, including a Docker published port that the Windows host cannot reach in mirrored mode. Use `127.0.0.1`, not `localhost`, if `::1` causes trouble.
- Recommendation: keep NAT (default) with a published port on `127.0.0.1`. Only move to mirrored if forwarding proves flaky. Test once with the real runtime.
- WSL containers (`wslc.exe`): Microsoft's built-in Linux container runtime, installed with `wsl --update`. It runs OCI containers in a dedicated lightweight Hyper-V VM, separate from ordinary WSL 2 distros, with a Docker-compatible CLI. Networking uses a new component named Consomme, which relays Linux traffic through the Windows network stack and supports port mapping and host loopback. Docker Desktop, Podman and Rancher Desktop remain available, and they build on WSL. Whether Compose files work with `wslc` was not confirmed in the sources, so plan on plain `wslc run` commands or a small PowerShell script.
- Because the runtime choice is unsettled, write the collector as one image with one published port and one volume. That runs the same under `wslc`, Docker Desktop or Podman.
- `/mnt/d` caveat from the brief: file events do not cross into WSL. This design avoids it because only Windows reads the game files. Do not bind-mount the game folder into the container.

## Replay and retention

- Windows spool: append-only NDJSON, one file per session, `spool\<session>.ndjson`. Plain files, easy to inspect and `grep`. Keep the last N sessions or last N GB. Compress old ones with zstd.
- Collector: store events in SQLite (WAL) on a named volume, indexed by session and time. Replay is `GET /replay?session=...&from=...`, or the UI re-streams over SSE.
- If the collector volume is lost, rebuild from the Windows spool: re-POST it and the dedupe key makes it idempotent.
- With NATS JetStream later: one stream per session or one stream with subject `wow.<session>.<source>`, `limits` retention (`max_age`, `max_bytes`), file storage, and a consumer with `DeliverAll` for replay. A single node with `R1` is enough.

## Startup with one command

A PowerShell script `tools/obs/up.ps1` (a suggestion, not created) would:
1. Start the collector container (`wslc run -d -p 127.0.0.1:7777:7777 -v obs-data:/data <image>`; `docker run` has the same shape).
2. Start `watcher.exe` with the game folder path, `D:\World of Warcraft\_forever_`.
3. Print the UI URL.

Make the watcher tolerate the container being absent, so the order does not matter. Optionally register a logon task for the watcher.

## Resource use while the game runs

All numbers are estimates (est.), not measurements, and should be measured once built:
- Watcher: three `stat` and read loops at 4 to 10 Hz. Negligible CPU, a few MB of RAM. Combat logs can reach several hundred lines per second in raids. Batching every 100 to 250 ms keeps the request rate low.
- Collector: a small Rust or Go service, tens of MB of RAM.
- NATS server if added: a small static binary, tens of MB of RAM at this load.
- The container VM reserves memory according to `.wslconfig` limits. Set a `memory=` cap so the game keeps its RAM.
- Kafka or Redpanda would be the only option here that competes with the game for memory.

## Trade-offs and risks

- HTTP first means no pub/sub fan-out beyond SSE. That is fine for one UI and a few consumers, and it can move to NATS later without changing the watcher, since the watcher only needs an `ingest` endpoint.
- Polling adds up to one poll interval of latency (100 to 250 ms). That is well below what a human sees in a dev tool.
- Spool on Windows doubles the storage, but it is the cheap way to make the pipeline restart-safe.
- Unverified: exact WoW log rotation and truncation behavior on this client, `wslc` localhost forwarding behavior on this machine, and Compose support in `wslc`.

## Evidence links

- WSL containers (Microsoft Learn): https://learn.microsoft.com/windows/wsl/wsl-container
- WSL container public preview (Windows command-line blog): https://devblogs.microsoft.com/commandline/wsl-container-is-now-available-for-public-preview
- WSLC architecture deep dive: https://devblogs.microsoft.com/commandline/wslc-architecture-deep-dive/
- WSL containers general availability (It's FOSS): https://itsfoss.com/news/wslc-general-availability/
- Docker Desktop versus WSL containers (VirtualizationHowTo): https://www.virtualizationhowto.com/2026/10/microsoft-just-gave-wsl-its-own-container-engine-do-you-still-need-docker-desktop/
- wslc overview: https://boxofcables.dev/wslc-a-native-linux-container-runtime-for-windows
- WSL networking (Microsoft Learn): https://learn.microsoft.com/windows/wsl/networking
- WSL September 2023 update (mirrored mode): https://devblogs.microsoft.com/commandline/windows-subsystem-for-linux-september-2023-update/
- Mirrored mode issue example: https://github.com/microsoft/WSL/issues/10683
- Moby workaround for mirrored mode ports: https://redirect.github.com/moby/moby/issues/48514
- notify crate (backends, PollWatcher): https://docs.rs/crate/notify/^5.0 and https://github.com/notify-rs/notify
- notify Windows backend source: https://docs.rs/crate/notify/9.0.0-rc.4/source/src/windows.rs
