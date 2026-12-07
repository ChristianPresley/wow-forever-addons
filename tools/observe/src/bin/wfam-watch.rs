//! wfam-watch: tails the game's log files, spools every record to NDJSON and posts them to the collector.
//!
//!   wfam-watch            watch only (the collector must already run)
//!   wfam-watch up         build and start the collector container in WSL (Podman), then watch
//!   wfam-watch down       stop the collector container
//!
//! Options: --game <dir> (default D:\World of Warcraft\_forever_), --url <collector>,
//! --data <dir> (spool and checkpoint; default %LOCALAPPDATA%\wfam-observe), --distro <WSL distro>,
//! --once (read what is there, send it, exit).

use serde_json::Value;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};
use std::time::{Duration, Instant};
use wfam_observe::*;

const POLL: Duration = Duration::from_millis(200);
const MAX_PENDING: usize = 20_000;

struct Opts {
    game: PathBuf,
    url: String,
    data: PathBuf,
    distro: String,
    once: bool,
    cmd: Option<String>,
}

fn opts() -> Result<Opts, String> {
    let mut o = Opts {
        game: PathBuf::from(r"D:\World of Warcraft\_forever_"),
        url: "http://127.0.0.1:7777".into(),
        data: std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_else(std::env::temp_dir).join("wfam-observe"),
        distro: "Ubuntu-24.04".into(),
        once: false,
        cmd: None,
    };
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        let mut val = || args.next().ok_or(format!("{a} needs a value"));
        match a.as_str() {
            "--game" => o.game = val()?.into(),
            "--url" => o.url = val()?,
            "--data" => o.data = val()?.into(),
            "--distro" => o.distro = val()?,
            "--once" => o.once = true,
            "up" | "down" | "watch" => o.cmd = Some(a),
            _ => return Err(format!("unknown argument {a}")),
        }
    }
    Ok(o)
}

fn repo_root() -> PathBuf {
    // tools/observe -> repository root
    Path::new(env!("CARGO_MANIFEST_DIR")).ancestors().nth(2).unwrap().to_path_buf()
}

fn wsl(distro: &str, script: &str) -> Result<(), String> {
    let status = Command::new("wsl").args(["-d", distro, "--", "sh", "-c", script]).status().map_err(|e| e.to_string())?;
    if status.success() { Ok(()) } else { Err(format!("WSL command failed ({status}): {script}")) }
}

fn container_up(o: &Opts) -> Result<(), String> {
    let dir = repo_root().join("tools").join("observe").join("collector");
    let win = dir.to_string_lossy().replace('\\', "/");
    // C:/x -> /mnt/c/x, done here because `$(wslpath ...)` does not survive wsl.exe argument quoting.
    let mnt = match win.split_once(":/") {
        Some((drive, rest)) => format!("/mnt/{}/{rest}", drive.to_lowercase()),
        None => win.clone(),
    };
    let repo = repo_root().to_string_lossy().replace('\\', "/");
    // The addons of this repository: only their frames get links in the viewer.
    let addons: Vec<String> = fs::read_dir(repo_root().join("addons"))
        .map(|d| d.flatten().filter(|e| e.path().is_dir()).map(|e| e.file_name().to_string_lossy().into_owned()).collect())
        .unwrap_or_default();
    let addons = addons.join(",");
    eprintln!("wfam-watch: building and starting the collector container in WSL ({})", o.distro);
    wsl(
        &o.distro,
        &format!(
            "set -e; podman build -q -t wfam-observe '{mnt}' >/dev/null; \
             podman run -d --replace --name wfam-observe -p 127.0.0.1:7777:7777 \
             -v wfam-observe-data:/data -e REPO_ROOT='{repo}' -e REPO_ADDONS='{addons}' wfam-observe >/dev/null"
        ),
    )?;
    // Wait for the collector to answer.
    let deadline = Instant::now() + Duration::from_secs(30);
    while Instant::now() < deadline {
        if ureq::get(&format!("{}/health", o.url)).timeout(Duration::from_secs(1)).call().is_ok() {
            eprintln!("wfam-watch: collector is up, viewer at {}/", o.url);
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(300));
    }
    Err(format!("the collector did not answer at {} within 30 s", o.url))
}

fn find_trace_sv(game: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Ok(accounts) = fs::read_dir(game.join("WTF").join("Account")) {
        for a in accounts.flatten() {
            let p = a.path().join("SavedVariables").join("ForeverTrace.lua");
            if p.is_file() {
                out.push(p);
            }
        }
    }
    out
}

/// Runs `cargo dev observe-parse <file>` (Harness's ForeverTraceDB parser) and reads its NDJSON.
fn parse_trace_db(path: &Path) -> Vec<Record> {
    let out = Command::new("cargo")
        .args(["run", "--quiet", "-p", "wfam-dev", "--", "observe-parse"])
        .arg(path)
        .current_dir(repo_root())
        .output();
    match out {
        Ok(o) if o.status.success() => String::from_utf8_lossy(&o.stdout)
            .lines()
            .filter_map(|l| serde_json::from_str::<Record>(l).ok())
            .collect(),
        Ok(o) => {
            eprintln!("wfam-watch: observe-parse failed on {}: {}", path.display(), String::from_utf8_lossy(&o.stderr).trim());
            Vec::new()
        }
        Err(e) => {
            eprintln!("wfam-watch: could not run cargo for observe-parse: {e}");
            Vec::new()
        }
    }
}

fn run(o: Opts) -> Result<(), String> {
    match o.cmd.as_deref() {
        Some("down") => return wsl(&o.distro, "podman stop wfam-observe >/dev/null"),
        Some("up") => container_up(&o)?,
        _ => {}
    }
    fs::create_dir_all(o.data.join("spool")).map_err(|e| e.to_string())?;
    let cp_path = o.data.join("checkpoint.json");
    let mut cp = Checkpoint::load(&cp_path);
    let session = format!("{}", now_ms());
    let spool_path = o.data.join("spool").join(format!("session-{session}.ndjson"));
    let mut spool = OpenOptions::new().create(true).append(true).open(&spool_path).map_err(|e| e.to_string())?;
    eprintln!("wfam-watch: session {session}, spool {}", spool_path.display());

    let taint_path = o.game.join("Logs").join("taint.log");
    let mut taint = Tail::new(taint_path.clone(), TaintParser::new("Logs/taint.log", Some(repo_root())));
    let svs: Vec<(PathBuf, String, SavedVarsParser)> = find_trace_sv(&o.game)
        .into_iter()
        .map(|p| {
            let key = p.strip_prefix(&o.game).unwrap_or(&p).to_string_lossy().replace('\\', "/");
            let parser = SavedVarsParser::new(&key);
            (p, key, parser)
        })
        .collect();
    let mut svs = svs;

    let mut pending: Vec<String> = Vec::new();
    let mut backoff = Duration::ZERO;
    let mut next_send = Instant::now();
    let mut warned = false;
    loop {
        let mut recs = Vec::new();
        let key = "Logs/taint.log".to_string();
        let mut pos = cp.files.get(&key).cloned().unwrap_or_default();
        if let Err(e) = taint.poll(&mut pos, &mut recs, |p, id| p.set_id(id)) {
            eprintln!("wfam-watch: reading {}: {e}", taint_path.display());
        }
        cp.files.insert(key, pos);
        for (path, key, parser) in svs.iter_mut() {
            if let Ok(meta) = fs::metadata(&*path) {
                let mtime = meta.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis()).unwrap_or(0);
                let id = format!("{}:{}", mtime, meta.len());
                let old = cp.files.get(key.as_str()).map(|p| p.id.clone());
                if old.as_deref() != Some(id.as_str()) {
                    if old.is_some() {
                        recs.push(parser.written(&id, meta.len()));
                    }
                    // The whole database, through Harness's parser; the collector drops records it has (log.record.key).
                    recs.extend(parse_trace_db(path));
                    cp.files.insert(key.clone(), Position { id, offset: 0 });
                }
            }
        }
        if o.once {
            taint.parser.flush(&mut recs);
        }
        if !recs.is_empty() {
            let mut lines = String::new();
            for mut r in recs {
                r.attributes.insert("watch.session".into(), Value::String(session.clone()));
                let line = serde_json::to_string(&r).map_err(|e| e.to_string())?;
                lines.push_str(&line);
                lines.push('\n');
                pending.push(line);
            }
            spool.write_all(lines.as_bytes()).map_err(|e| e.to_string())?;
            spool.flush().ok();
            cp.save(&cp_path).map_err(|e| e.to_string())?;
            if pending.len() > MAX_PENDING {
                // The spool keeps everything; the collector can be refilled from it later.
                let drop = pending.len() - MAX_PENDING;
                pending.drain(..drop);
            }
        }
        if !pending.is_empty() && Instant::now() >= next_send {
            let n = pending.len().min(500);
            let body = pending[..n].join("\n");
            match ureq::post(&format!("{}/ingest", o.url))
                .set("Content-Type", "application/x-ndjson")
                .timeout(Duration::from_secs(3))
                .send_string(&body)
            {
                Ok(_) => {
                    pending.drain(..n);
                    backoff = Duration::ZERO;
                    if warned {
                        eprintln!("wfam-watch: collector reachable again");
                        warned = false;
                    }
                }
                Err(e) => {
                    backoff = (backoff * 2).clamp(Duration::from_millis(250), Duration::from_secs(10));
                    next_send = Instant::now() + backoff;
                    if !warned {
                        eprintln!("wfam-watch: collector unreachable ({e}); retrying, records are kept in the spool");
                        warned = true;
                    }
                }
            }
        }
        if o.once && pending.is_empty() {
            return Ok(());
        }
        if o.once && warned {
            return Err(format!("{} records not delivered", pending.len()));
        }
        std::thread::sleep(POLL);
    }
}

fn main() -> ExitCode {
    match opts().and_then(run) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("wfam-watch: {e}");
            ExitCode::FAILURE
        }
    }
}
