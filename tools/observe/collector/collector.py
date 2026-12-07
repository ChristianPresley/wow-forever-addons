"""wfam-observe collector: takes NDJSON records from wfam-watch, stores them in SQLite (WAL) and serves the viewer.

POST /ingest           NDJSON body; duplicates by (file, id, offset) are ignored
GET  /stream           Server-Sent Events: every new record, live
GET  /replay           ?after=<rowid>&limit=&addon=&kind=&session=  records in order
GET  /groups           errors grouped by stack
GET  /reloads          sessions and reloads, for the timeline
GET  /health           ok
GET  /                 the viewer
Standard library only, so the image needs nothing but Python.
"""

import hashlib
import json
import os
import queue
import re
import sqlite3
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

DB_PATH = os.environ.get("DB_PATH", "/data/observe.db")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.environ.get("REPO_ROOT", "")
REPO_ADDONS = [a for a in os.environ.get("REPO_ADDONS", "").split(",") if a]
REPO_URL = os.environ.get("REPO_URL", "https://github.com/ChristianPresley/wow-forever-addons/blob/main")

SCHEMA = """
CREATE TABLE IF NOT EXISTS records (
  id INTEGER PRIMARY KEY,
  file TEXT NOT NULL, file_id TEXT NOT NULL, rkey TEXT NOT NULL,
  ts TEXT, observed_ms INTEGER, severity TEXT, body TEXT,
  kind TEXT, addon TEXT, session TEXT, reload INTEGER, stack_hash TEXT,
  attributes TEXT,
  UNIQUE(file, file_id, rkey)
);
CREATE INDEX IF NOT EXISTS records_stack ON records(stack_hash);
CREATE INDEX IF NOT EXISTS records_addon ON records(addon);
"""

_lock = threading.Lock()
_subscribers = set()


def connect():
    db = sqlite3.connect(DB_PATH, check_same_thread=False)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=NORMAL")
    db.row_factory = sqlite3.Row
    return db


os.makedirs(os.path.dirname(DB_PATH) or ".", exist_ok=True)
DB = connect()
# The table from before Harness's record format keyed on offset; it is rebuilt from the logs, so drop it.
if DB.execute("SELECT 1 FROM pragma_table_info('records') WHERE name = 'offset'").fetchone():
    DB.execute("DROP TABLE records")
DB.executescript(SCHEMA)

_ADDR = re.compile(r"0x[0-9a-fA-F]+|[0-9a-fA-F]{12,}")


def stack_hash(body, chain):
    """Same error, same stack: ignore table addresses so repeats group together."""
    text = _ADDR.sub("#", body or "") + "\n" + "\n".join(chain or [])
    return hashlib.sha1(text.encode()).hexdigest()[:12]


def row_to_json(row):
    out = dict(row)
    out["attributes"] = json.loads(out["attributes"] or "{}")
    return out


def ingest(lines):
    added = []
    with _lock:
        for line in lines:
            line = line.strip()
            if not line:
                continue
            try:
                r = json.loads(line)
            except ValueError:
                continue
            a = r.get("attributes") or {}
            # Harness's record: dedupe on (path, offset) for taint.log, on log.record.key for ForeverTraceDB.
            off = a.get("log.record.offset")
            rkey = str(off) if off is not None else a.get("log.record.key") or hashlib.sha1(line.encode()).hexdigest()
            file_id = a.get("log.file.id", "") if off is not None else ""
            observed = a.get("log.observed_ms") or (r.get("time_unix") or 0) * 1000 or int(time.time() * 1000)
            chain = a.get("taint.chain") or (a.get("exception.stacktrace") or "").splitlines()
            kind = a.get("error.kind")
            cur = DB.execute(
                "INSERT OR IGNORE INTO records(file,file_id,rkey,ts,observed_ms,severity,body,kind,addon,"
                "session,reload,stack_hash,attributes) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (
                    a.get("log.file.path", ""), file_id, rkey,
                    r.get("time"), observed, r.get("severity_text"), r.get("body"),
                    kind or a.get("event.name"), a.get("addon.forever") or a.get("addon.name"),
                    a.get("watch.session"), a.get("game.session"),
                    stack_hash(r.get("body"), chain) if kind else None,
                    json.dumps(a),
                ),
            )
            if cur.rowcount:
                added.append(cur.lastrowid)
        DB.commit()
        rows = [row_to_json(x) for x in DB.execute(
            f"SELECT * FROM records WHERE id IN ({','.join('?' * len(added))})", added)] if added else []
    for q in list(_subscribers):
        for row in rows:
            try:
                q.put_nowait(row)
            except queue.Full:
                pass
    return len(added)


def replay(qs):
    where, args = ["id > ?"], [int(qs.get("after", ["0"])[0])]
    for key, col in (("addon", "addon"), ("kind", "kind"), ("session", "session"), ("stack", "stack_hash")):
        if qs.get(key):
            where.append(f"{col} = ?")
            args.append(qs[key][0])
    limit = min(int(qs.get("limit", ["1000"])[0]), 10000)
    order = "DESC" if qs.get("tail") else "ASC"
    with _lock:
        rows = [row_to_json(r) for r in DB.execute(
            f"SELECT * FROM records WHERE {' AND '.join(where)} ORDER BY id {order} LIMIT ?", args + [limit])]
    return rows[::-1] if order == "DESC" else rows


def groups(qs):
    args, extra = [], ""
    if qs.get("addon"):
        extra, args = " AND addon = ?", [qs["addon"][0]]
    with _lock:
        rows = DB.execute(
            "SELECT stack_hash, COUNT(*) n, MIN(id) first_id, MAX(id) last_id, kind, addon, "
            "MAX(ts) last_ts FROM records WHERE stack_hash IS NOT NULL" + extra +
            " GROUP BY stack_hash ORDER BY n DESC LIMIT 500", args).fetchall()
        out = []
        for g in rows:
            sample = DB.execute("SELECT * FROM records WHERE id = ?", (g["last_id"],)).fetchone()
            d = dict(g)
            d["sample"] = row_to_json(sample)
            out.append(d)
    return out


def reloads(_qs):
    with _lock:
        sessions = [dict(r) for r in DB.execute(
            "SELECT session, MIN(observed_ms) start_ms, MAX(observed_ms) end_ms, COUNT(*) n FROM records "
            "WHERE session IS NOT NULL GROUP BY session ORDER BY start_ms")]
        marks = [row_to_json(r) for r in DB.execute(
            "SELECT * FROM records WHERE kind = 'savedvariables.written' ORDER BY id")]
        addons = [r[0] for r in DB.execute("SELECT DISTINCT addon FROM records WHERE addon IS NOT NULL ORDER BY 1")]
    return {"sessions": sessions, "reloads": marks, "addons": addons}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if urlparse(self.path).path != "/ingest":
            return self.send_json({"error": "not found"}, 404)
        n = int(self.headers.get("Content-Length", 0))
        added = ingest(self.rfile.read(n).decode("utf-8", "replace").splitlines())
        self.send_json({"added": added})

    def do_GET(self):
        u = urlparse(self.path)
        qs = parse_qs(u.query)
        if u.path == "/health":
            return self.send_json({"ok": True})
        if u.path == "/replay":
            return self.send_json(replay(qs))
        if u.path == "/groups":
            return self.send_json(groups(qs))
        if u.path == "/reloads":
            return self.send_json(reloads(qs))
        if u.path == "/config":
            return self.send_json({"repo_root": REPO_ROOT, "repo_url": REPO_URL, "repo_addons": REPO_ADDONS})
        if u.path == "/stream":
            return self.stream()
        if u.path in ("/", "/index.html"):
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                body = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            return self.wfile.write(body)
        self.send_json({"error": "not found"}, 404)

    def stream(self):
        q = queue.Queue(maxsize=5000)
        _subscribers.add(q)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        try:
            self.wfile.write(b": connected\n\n")
            self.wfile.flush()
            while True:
                try:
                    row = q.get(timeout=15)
                    self.wfile.write(f"id: {row['id']}\ndata: {json.dumps(row)}\n\n".encode())
                except queue.Empty:
                    self.wfile.write(b": ping\n\n")
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            _subscribers.discard(q)


def main():
    port = int(os.environ.get("PORT", "7777"))
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    server.daemon_threads = True
    print(f"wfam-observe collector on :{port}, db {DB_PATH}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
