# Observability: data model, storage and viewer

Scope: schema, storage, views, source linking. Capture and transport are in the sibling notes.
Claims about the stores come from my knowledge of the products, not fresh web checks; versions and
limits should be confirmed before building.

## What we already have (evidence)

- `addons/ForeverTrace/Core.lua:1-45` documents `ForeverTraceDB`: `sessions` (login/reload, build,
  character, addon versions), `errors` (one per distinct error: `kind` = error|warning|taint|blocked|
  forbidden|reported, `message`, `stack`, `locals`, `addon`, `forever`, `count`, `first`/`last`
  stamps, `shot`), `events` ring (login, reload, world, zone, fight, log, mark, error), `marks`.
- Every stamp is `{t, at, session, map, zone, fight}`; hidden values are stored as the text "secret"
  (`ns.Plain`, Core.lua ~line 50). Errors are deduplicated in-game by `keyOf` = kind+message+stack
  (Core.lua ~line 180), so the file holds counts, not occurrences.
- Source file is derivable: `ns.OwnerOf` extracts `AddOns/<Addon>/` from message/stack.
- `research/debugging-and-tracing.md:35-41`: `Logs/taint.log` is on disk, format
  `HH:MM:SS An action was blocked because of taint from <Addon> - <Func>()` plus
  `Global variable X tainted by <Addon> - Interface/AddOns/<Addon>/<file>.lua:<line>` and
  `Execution tainted by ... while reading ...` lines. Nothing reads it yet.
- Hard limit: SavedVariables are written only at /reload and logout. Anything "live" must come from
  another channel (taint.log tail, chat/screenshot-free file writes, combat log), see capture note.

## Decision 1: OpenTelemetry as the event model?

Recommendation: borrow the OTel *log record data model and attribute naming*, do not run the OTel
stack. Reasons:
- Our events are logs with attributes plus one natural trace: the game session. OTel Logs map well
  (timestamp, severity, body, attributes, resource). Spans fit poorly: the game gives no span
  start/end except fights and zone loads, and the client cannot export OTLP (no sockets in Lua).
- A collector (OTel Collector, Alloy) adds a container and config for no gain at about 10-1000
  events per session. Our own small ingester translates file/stream lines into records.
- Keeping OTel names (`resource.*`, `attributes.*`, `severity_number`, `trace_id`/`span_id`) keeps the
  door open: if we later want Grafana/OpenObserve/SigNoz, an OTLP/JSON exporter is about 50 lines.
- Use spans only for derivable intervals: session (login to logout/reload), fight, loading screen.
  Make them ordinary records with `duration_ms` rather than real spans.

## Decision 2: our schema (one flat record type, JSON lines)

```
ts            int ms epoch (from stamp.t; sub-second only for live sources)
seq           per-source monotonic int (dedupe on re-read of SavedVariables)
source        sv | taintlog | trace | combat           // where it was read from
kind          error|warning|blocked|forbidden|taint|secret|event|mark|session|fight|zone
severity      debug|info|warn|error                     // OTel severity_number mapped
session_id    "<account>-<char>-<n>"                    // game session, ForeverTraceDB.session
reload_idx    int within login                          // sessions[].how = reload
build, char, realm, interface(16001)
addon         owning addon (OwnerOf), forever = first Forever addon in stack
addon_version from sessions[].versions
body          message text
count, first_ts, last_ts                                // dedupe aggregates from SV errors
fingerprint   sha1(kind + normalised message + top 3 stack frames)   // see grouping
stack[]       [{file, line, func, addon, repo_path?}]   // parsed from the text
locals        text or parsed map; "secret" kept literally
frame / event  event name or frame name when known (blocked-action events carry the func)
taint_chain[] [{kind: global|execution|blocked, name, addon, file, line, func}]
secret        {origin_fn, origin_file, origin_line, op}  // for "attempt to ... a secret value" errors
map, zone, in_fight, shot (screenshot filename)
raw           original line/text, always kept
```
Notes: `fingerprint` is ours, because the game's error key includes volatile text (addresses, counts).
Normalise: strip `0x...`, numbers in message, and drop the lines inside Blizzard files below the
first addon frame. Secret-value origin is parsed from the Midnight message text; if the message
lacks a source, leave `secret` null and group on frame. Keep `raw` so parsers can be re-run.

## Storage comparison (single player, up to ~1M records/year, one machine)

| Option | Fit | Cost next to the game |
|---|---|---|
| **SQLite (WAL) + FTS5** | Best. One file, SQL for grouping, JSON1 for attributes, FTS for text. Python/Node/Go ingest trivial. | ~10-30 MB RAM, near-zero CPU |
| DuckDB | Great analytics, poor for many small live inserts and single-writer file locking | modest |
| Loki | Cheap logs, but label-oriented; error grouping/timelines awkward; needs Grafana | ~200-400 MB (+Grafana ~150 MB) |
| ClickHouse | Overkill; strong at billions of rows | 1+ GB idle |
| OpenObserve | Single binary, OTLP, SQL, UI included; decent if we want zero UI code | ~100-300 MB |
| Grafana + Loki + Tempo | Full stack, three containers, Tempo useless without spans | 600 MB+ |
| Jaeger | Traces only; we have almost none | small, wrong fit |
| SigNoz | ClickHouse-based; heavy (several containers, GBs) | too heavy beside a game |

Recommendation: **SQLite**, tables `events` (the record above, attributes as JSON columns),
`groups` (fingerprint, first/last seen, count, status), `sources` (file offsets for tail/dedupe).
Runs in the WSL container or even native Windows; no extra services.

## Viewer

Recommendation: a **small custom web view** served by the same ingester (one process: ingest +
HTTP + Server-Sent Events). Why not Grafana: our best views (taint chain reader, error grouping with
source links, per-reload timeline) are domain-specific and awkward as dashboards. Fallback if we
want zero UI code: OpenObserve, accepting weaker taint and source-link views.

Views, in build order:
1. **Live tail**: SSE stream, filters by addon, kind, severity, session; pause; "mark" events
   highlighted (the player's `/ftrace mark` becomes a bookmark to search around).
2. **Error groups**: by `fingerprint`; count, first/last seen, addon, versions affected,
   sparkline per session; expand shows latest occurrence with stack and locals. Status
   (new/known/fixed-in-commit) stored in `groups`.
3. **Taint chain reader**: renders `taint_chain[]` bottom-up as the doc advises ("first tainted by
   line naming a Forever file is the source"), highlighting that line and linking it to source.
4. **Timeline per reload**: swimlane per session/reload: login, zone, fight bars, errors as ticks;
   click to zoom the event list. Fed by `events` kinds zone/fight/reload.
5. **Addon filter**: facet on `addon`/`forever`, with version, plus "only ours".

## Linking an error to the repository

Stack frames look like `Interface/AddOns/ForeverBags/Bags.lua:123`. Map to `addons/<Addon>/<file>`
under the repo root (configurable path, `C:\repos\wow-forever-addons`), since the repo layout is
`addons/<Name>/*.lua`. Link formats: `vscode://file/<abs path>:<line>` (works from the browser on
the Windows host; WSL path via `\\wsl$\` if the repo is in WSL) and a source excerpt (+-5 lines)
rendered in the page. Check the git blob: record `git rev-parse HEAD` at ingest and show a
warning when the file changed since the addon version (use `addon_version` vs the repo's
`addon.json`). Blizzard frames link to nothing (or to the Blizzard UI source mirror if available).

## Runs next to the game

SQLite + a single ingester (~30-60 MB, idle) is comfortable. Avoid ClickHouse/SigNoz/Loki+Grafana+
Tempo: 1-3 GB resident would compete with the game for RAM and disk. A WSL container with a bind
mount of `Logs/` and `WTF/.../SavedVariables/` (via `/mnt/c`; inotify does not fire on 9p, so poll
every 1-2 s by mtime/size) is enough.

## Trade-offs / risks

- Custom UI costs build time vs OpenObserve; mitigated by starting with live tail + groups only.
- SV data is delayed to /reload; deduped counts mean per-occurrence timestamps are lost, only
  `first`/`last` and ring events remain. Real per-occurrence data needs the trace channel.
- Fingerprint tuning will take iterations: keep `raw` and re-run grouping.
- Secret-value origin depends on Midnight message text; unverified, needs real samples.

## Next steps
1. Capture 3-5 real `taint.log` and SV samples to fixtures; write parsers + fingerprint tests.
2. SQLite schema + ingester; 3. live tail + groups view; 4. taint reader; 5. timeline; 6. OTLP export if wanted.
