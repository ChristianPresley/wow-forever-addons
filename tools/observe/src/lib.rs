//! Shared pieces of the observability tool: the record, the source parsers and the file tailer.
//!
//! The record follows OpenTelemetry's log-record field names (see `research/observability/design.md`).
//! `Record` serializes to Harness's shared record format (`tools/src/observe.rs`, whose header
//! documents every field): {time, time_unix?, severity_number, severity_text, body, attributes}.
//! The watcher adds `log.file.id` (file identity, so a recreated file is not taken for a duplicate),
//! `log.observed_ms` and `watch.session`. Every parser sits behind `SourceParser`.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// One event in Harness's record format.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Record {
    /// Local time, "YYYY-MM-DDTHH:MM:SS[.mmm]", no zone.
    pub time: String,
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub time_unix: Option<i64>,
    pub severity_number: u8,
    pub severity_text: String,
    pub body: String,
    pub attributes: Map<String, Value>,
}

impl Record {
    pub fn attr_str(&self, key: &str) -> Option<&str> {
        self.attributes.get(key).and_then(|v| v.as_str())
    }
    pub fn offset(&self) -> Option<u64> {
        self.attributes.get("log.record.offset").and_then(|v| v.as_u64())
    }
}

/// OpenTelemetry's severity numbers, as Harness maps them.
pub fn severity(kind: &str) -> (u8, &'static str) {
    match kind {
        "error" | "blocked" | "forbidden" => (17, "ERROR"),
        "warning" | "taint" | "reported" => (13, "WARN"),
        _ => (9, "INFO"),
    }
}

/// The current year and month (UTC is close enough to place a taint.log stamp, which has no year).
pub fn year_month_now() -> (i32, u32) {
    let days = (now_ms() / 86_400_000) as i64;
    // Howard Hinnant's civil_from_days.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let y = (yoe + era * 400 + if m <= 2 { 1 } else { 0 }) as i32;
    (y, m)
}

/// "MM/DD HH:MM:SS.mmm" -> "YYYY-MM-DDTHH:MM:SS.mmm"; a month after the current one is last year's.
pub fn taint_time(stamp: &str) -> String {
    if stamp.len() < 18 {
        return stamp.to_string();
    }
    let (y, m) = year_month_now();
    let month: u32 = stamp[0..2].parse().unwrap_or(m);
    let year = if month > m { y - 1 } else { y };
    format!("{year}-{}-{}T{}", &stamp[0..2], &stamp[3..5], &stamp[6..18])
}

/// Turns complete lines of one source into records.
pub trait SourceParser {
    /// Feed one complete line (without its newline) that starts at `offset`.
    fn line(&mut self, offset: u64, line: &str, out: &mut Vec<Record>);
    /// Nothing new arrived for a while: emit whatever is buffered.
    fn flush(&mut self, out: &mut Vec<Record>);
    /// The file was replaced or truncated: forget the buffer.
    fn reset(&mut self);
}

pub fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

// ---------------------------------------------------------------- taint.log

/// Parses `Logs/taint.log`. A header line is `MM/DD HH:MM:SS.mmm  <message>`;
/// its stack frames follow as `MM/DD HH:MM:SS.mmm      <frame>`.
pub struct TaintParser {
    file: String,
    id: String,
    pending: Option<(u64, String, String, Vec<String>)>,
    /// Repository root, to add `code.repo_path` when a frame points at one of our addons.
    repo: Option<PathBuf>,
}

impl TaintParser {
    pub fn new(file: &str, repo: Option<PathBuf>) -> Self {
        TaintParser { file: file.to_string(), id: String::new(), pending: None, repo }
    }
    pub fn set_id(&mut self, id: &str) {
        self.id = id.to_string();
    }
}

fn split_stamp(line: &str) -> Option<(&str, &str)> {
    let b = line.as_bytes();
    if b.len() < 19 || b[2] != b'/' || b[5] != b' ' || b[8] != b':' || b[14] != b'.' {
        return None;
    }
    Some((&line[..18], &line[18..]))
}

impl SourceParser for TaintParser {
    fn line(&mut self, offset: u64, line: &str, out: &mut Vec<Record>) {
        let line = line.trim_end_matches('\r');
        match split_stamp(line) {
            Some((ts, rest)) if rest.starts_with("  ") && !rest[2..].starts_with(' ') => {
                self.flush(out);
                self.pending = Some((offset, ts.to_string(), rest[2..].to_string(), Vec::new()));
            }
            Some((_, rest)) => {
                if let Some(p) = self.pending.as_mut() {
                    p.3.push(rest.trim().to_string());
                }
            }
            None if line.trim().is_empty() => {}
            None => {
                // An unstamped line: keep it as a frame of the current record, or as a record of its own.
                match self.pending.as_mut() {
                    Some(p) => p.3.push(line.trim().to_string()),
                    None => self.pending = Some((offset, String::new(), line.to_string(), Vec::new())),
                }
            }
        }
    }

    fn flush(&mut self, out: &mut Vec<Record>) {
        if let Some((offset, ts, body, chain)) = self.pending.take() {
            out.push(taint_record(&self.file, &self.id, offset, ts, body, chain, self.repo.as_deref()));
        }
    }

    fn reset(&mut self) {
        self.pending = None;
    }
}

/// `Interface/AddOns/<Addon>/<path>:<line>` found anywhere in `s`.
pub fn addon_location(s: &str) -> Option<(String, String, u32)> {
    let start = s.find("Interface/AddOns/")?;
    let rest = &s[start + "Interface/AddOns/".len()..];
    let end = rest.find(|c: char| c == ' ' || c == ')' || c == ']').unwrap_or(rest.len());
    let loc = &rest[..end];
    let (path, line) = loc.rsplit_once(':')?;
    let line: u32 = line.parse().ok()?;
    let (addon, _) = path.split_once('/')?;
    Some((addon.to_string(), format!("Interface/AddOns/{path}"), line))
}

fn word_after<'a>(s: &'a str, key: &str) -> Option<&'a str> {
    let i = s.find(key)?;
    s[i + key.len()..].split(|c: char| c.is_whitespace() || c == ',').next().filter(|w| !w.is_empty())
}

fn taint_record(
    file: &str,
    id: &str,
    offset: u64,
    ts: String,
    body: String,
    chain: Vec<String>,
    repo: Option<&Path>,
) -> Record {
    let lower = body.to_lowercase();
    let kind = if lower.contains("forbidden") {
        "forbidden"
    } else if lower.contains("blocked") {
        "blocked"
    } else {
        "taint"
    };
    let mut a = Map::new();
    a.insert("log.source".into(), "taint.log".into());
    a.insert("log.file.path".into(), file.into());
    a.insert("log.file.id".into(), id.into());
    a.insert("log.record.offset".into(), offset.into());
    a.insert("log.observed_ms".into(), now_ms().into());
    a.insert("error.kind".into(), kind.into());
    let culprit = word_after(&body, "tainted by ").or_else(|| word_after(&body, "taint from "));
    if let Some(addon) = culprit {
        a.insert("addon.name".into(), addon.trim_end_matches('.').into());
    }
    // The code location: the first frame in a Forever addon (as Harness does), else the header's own location.
    let loc = chain
        .iter()
        .filter_map(|f| addon_location(f))
        .find(|(addon, _, _)| addon.starts_with("Forever"))
        .or_else(|| addon_location(&body));
    if let Some((addon, path, line)) = loc {
        a.insert("code.filepath".into(), path.clone().into());
        a.insert("code.lineno".into(), line.into());
        a.entry("addon.name").or_insert_with(|| addon.clone().into());
        if let Some(repo) = repo {
            let rel = format!("addons/{}", &path["Interface/AddOns/".len()..]);
            if repo.join(&rel).is_file() {
                a.insert("code.repo_path".into(), rel.into());
            }
        }
    }
    a.insert("taint.chain".into(), Value::Array(chain.into_iter().map(Value::String).collect()));
    if let Some(i) = body.find("(the secret value came from") {
        a.insert("secret.origin".into(), body[i..].split_inclusive(')').next().unwrap_or("").into());
    }
    let (n, text) = severity(kind);
    Record { time: taint_time(&ts), time_unix: None, severity_number: n, severity_text: text.into(), body, attributes: a }
}

// ---------------------------------------------------------------- SavedVariables

/// ForeverTrace's SavedVariables are rewritten whole on /reload, logout or exit.
/// Until Harness's ForeverTraceDB parser lands, each rewrite becomes one `reload` marker,
/// which is what the timeline per reload hangs on.
pub struct SavedVarsParser {
    file: String,
    id: String,
    reloads: u64,
}

impl SavedVarsParser {
    pub fn new(file: &str) -> Self {
        SavedVarsParser { file: file.into(), id: String::new(), reloads: 0 }
    }
    pub fn written(&mut self, id: &str, size: u64) -> Record {
        self.reloads += 1;
        self.id = id.into();
        let mut a = Map::new();
        a.insert("log.source".into(), "ForeverTraceDB".into());
        a.insert("log.file.path".into(), self.file.clone().into());
        a.insert("log.record.key".into(), format!("written:{}", self.id).into());
        a.insert("log.observed_ms".into(), now_ms().into());
        a.insert("event.name".into(), "savedvariables.written".into());
        a.insert("watch.write".into(), self.reloads.into());
        a.insert("addon.name".into(), "ForeverTrace".into());
        Record {
            time: String::new(),
            time_unix: Some((now_ms() / 1000) as i64),
            severity_number: 9,
            severity_text: "INFO".into(),
            body: format!("ForeverTrace SavedVariables written ({size} bytes): /reload, logout or exit"),
            attributes: a,
        }
    }
}

// ---------------------------------------------------------------- tailing

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Position {
    pub id: String,
    pub offset: u64,
}

/// Per-file positions, saved as `checkpoint.json`.
#[derive(Debug, Default, Serialize, Deserialize)]
pub struct Checkpoint {
    pub files: BTreeMap<String, Position>,
}

impl Checkpoint {
    pub fn load(path: &Path) -> Checkpoint {
        fs::read(path).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
    pub fn save(&self, path: &Path) -> std::io::Result<()> {
        let tmp = path.with_extension("json.tmp");
        fs::write(&tmp, serde_json::to_vec_pretty(self)?)?;
        fs::rename(tmp, path)
    }
}

/// File identity: creation time where the platform has it, else the empty string.
pub fn file_id(meta: &fs::Metadata) -> String {
    meta.created()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos().to_string())
        .unwrap_or_default()
}

/// Follows one text file from a saved position, surviving rotation and truncation.
pub struct Tail<P: SourceParser> {
    pub path: PathBuf,
    pub parser: P,
    carry: Vec<u8>,
    last_data: Instant,
    idle_flush: Duration,
}

impl<P: SourceParser> Tail<P> {
    pub fn new(path: PathBuf, parser: P) -> Self {
        Tail { path, parser, carry: Vec::new(), last_data: Instant::now(), idle_flush: Duration::from_millis(400) }
    }

    /// Read what is new since `pos`, update `pos`, and push complete records to `out`.
    /// `pos.offset` only ever covers complete lines; a partial last line is read again next time.
    pub fn poll(&mut self, pos: &mut Position, out: &mut Vec<Record>, set_id: impl FnOnce(&mut P, &str)) -> std::io::Result<()> {
        let meta = match fs::metadata(&self.path) {
            Ok(m) => m,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(e) => return Err(e),
        };
        let id = file_id(&meta);
        if id != pos.id || meta.len() < pos.offset {
            // A new file, or the same file cut short: start again from the top.
            self.parser.flush(out);
            self.parser.reset();
            self.carry.clear();
            *pos = Position { id: id.clone(), offset: 0 };
        }
        set_id(&mut self.parser, &id);
        if meta.len() > pos.offset {
            let mut f = File::open(&self.path)?;
            f.seek(SeekFrom::Start(pos.offset))?;
            let mut buf = Vec::new();
            f.take(8 << 20).read_to_end(&mut buf)?;
            let mut start = 0;
            while let Some(nl) = buf[start..].iter().position(|&b| b == b'\n') {
                let line = String::from_utf8_lossy(&buf[start..start + nl]);
                self.parser.line(pos.offset + start as u64, &line, out);
                start += nl + 1;
            }
            pos.offset += start as u64;
            self.carry = buf[start..].to_vec();
            if start > 0 {
                self.last_data = Instant::now();
            }
        }
        if self.last_data.elapsed() >= self.idle_flush {
            self.parser.flush(out);
        }
        Ok(())
    }
}
