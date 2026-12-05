//! Reads the two files that the game writes about what went wrong, `Logs/taint.log` and
//! Forever Trace's saved variables (`WTF/Account/<account>/SavedVariables/ForeverTrace.lua`),
//! into one flat record for the observability collector. It runs no code of the files.
//!
//! The record follows the field names of an OpenTelemetry log record: `time`, `severity_number`,
//! `severity_text`, `body` and `attributes`. One record is one JSON line (NDJSON).
//!
//! `time` is the local time of the computer that ran the game, "YYYY-MM-DDTHH:MM:SS[.mmm]",
//! without a zone: both files give local times. `time_unix` is set where the file has it
//! (Forever Trace's `t`, whole seconds).
//!
//! Attributes (a key is left out when the file has no value for it):
//!   log.source         "taint.log" or "ForeverTraceDB"
//!   log.file.path      the file that was read
//!   log.record.offset  taint.log: the byte offset of the record's first line (with the path, the
//!                      key for removing a record that was read twice)
//!   log.record.key     ForeverTraceDB: "error:<id>", "event:<session>:<index>", "session:<n>",
//!                      "mark:<session>:<index>"; the same on each read of the file
//!   event.name         "error", "session", "mark", or the kind of a Forever Trace event
//!                      ("login", "reload", "zone", "fight", "log", ...)
//!   event.sequence     the event's sequence number, when Forever Trace writes `seq`
//!   error.kind         error, warning, taint, blocked, forbidden, reported
//!   addon.name         the addon that the line names (the tainting addon for taint.log)
//!   addon.forever      the first Forever addon in an error, and addon.version its version
//!   code.filepath      "Interface/AddOns/<Addon>/<file>.lua" as the game writes it
//!   code.lineno        the line in that file
//!   exception.stacktrace  the stack of an error
//!   error.locals       the local values that Forever Trace stored with an error
//!   error.count, error.id, error.first_time
//!   taint.chain        taint.log: the lines of the stack under the record, in order
//!   secret.origin      "(the secret value came from <call> at <place>)" when a message has it
//!   game.session       Forever Trace's session number (each login and /reload is one)
//!   game.reload        true for a session that a /reload started
//!   game.map, game.zone, game.fight, game.build, game.character, game.versions
//!   event.count        how many times the event came in a row (Forever Trace's `n`)

use serde::Serialize;
use serde_json::{json, Map, Value as Json};
use std::path::Path;
use wfam_core::savedvars::{self, Key, Table, Value};

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Record {
    pub time: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub time_unix: Option<i64>,
    pub severity_number: u8,
    pub severity_text: &'static str,
    pub body: String,
    pub attributes: Map<String, Json>,
}

/// OpenTelemetry's severity numbers: INFO 9, WARN 13, ERROR 17.
fn severity(kind: &str) -> (u8, &'static str) {
    match kind {
        "error" | "blocked" | "forbidden" => (17, "ERROR"),
        "warning" | "taint" | "reported" => (13, "WARN"),
        _ => (9, "INFO"),
    }
}

/// "Interface/AddOns/X/file.lua:221" anywhere in a text: the path and the line.
fn code_place(text: &str) -> Option<(String, u64)> {
    let start = text.find("Interface")?;
    let rest = &text[start..];
    let lua = rest.find(".lua:")?;
    let path = rest[..lua + 4].replace('\\', "/");
    let digits: String = rest[lua + 5..].chars().take_while(char::is_ascii_digit).collect();
    let line = digits.parse().ok()?;
    Some((path, line))
}

/// The Forever addon's own place first: the first Interface/AddOns/Forever... line of a text.
fn forever_place(text: &str) -> Option<(String, u64)> {
    text.lines().filter(|line| line.contains("AddOns/Forever") || line.contains("AddOns\\Forever")).find_map(code_place)
}

fn secret_origin(text: &str) -> Option<String> {
    // The call's own "()" is inside: the text ends at the last ")" of its line.
    let start = text.find("(the secret value came from ")?;
    let line = text[start..].lines().next()?;
    let end = line.rfind(')')?;
    Some(line[..end + 1].to_string())
}

fn put(attributes: &mut Map<String, Json>, key: &str, value: Json) {
    if !value.is_null() && value != json!("") {
        attributes.insert(key.to_string(), value);
    }
}

// ------------------------------------------------------------------------------------------------
// taint.log

/// "11/24 03:13:58.778  text" (a record) or "11/24 03:13:58.778      text" (a line of its
/// stack): the time, the indent and the text.
fn split_line(line: &str) -> Option<(&str, &str, usize)> {
    let date_end = line.find(' ')?;
    let date = &line[..date_end];
    if date.len() != 5 || date.as_bytes()[2] != b'/' {
        return None;
    }
    let after = &line[date_end + 1..];
    let time_end = after.find(' ')?;
    let stamp = &line[..date_end + 1 + time_end];
    let rest = &after[time_end..];
    let text = rest.trim_start_matches(' ');
    Some((stamp, text, rest.len() - text.len()))
}

/// "MM/DD hh:mm:ss.mmm" with a year: "YYYY-MM-DDThh:mm:ss.mmm".
fn taint_time(stamp: &str, year: i32) -> String {
    let (date, time) = stamp.split_once(' ').unwrap_or((stamp, ""));
    let (month, day) = date.split_once('/').unwrap_or(("01", "01"));
    format!("{year:04}-{month}-{day}T{time}")
}

/// The addon that a record of taint.log names, and its kind.
fn taint_head(text: &str) -> (Option<String>, &'static str) {
    let lower = text.to_ascii_lowercase();
    let kind = if lower.contains("forbidden") || lower.contains("protected function") {
        "forbidden"
    } else if lower.contains("blocked") {
        "blocked"
    } else {
        "taint"
    };
    let word_after = |marker: &str| {
        text.find(marker).map(|at| text[at + marker.len()..].split(|c: char| c.is_whitespace() || c == '\'' || c == ',').next().unwrap_or("").to_string())
    };
    let addon = word_after("tainted by ").or_else(|| word_after("taint from ")).or_else(|| word_after("AddOn '")).filter(|name| !name.is_empty());
    (addon, kind)
}

/// Reads taint.log. `year`: the file gives month and day only. `from`: a byte offset to start
/// at (the watcher's last offset); a record that starts before it is skipped.
pub fn parse_taint_log(text: &str, path: &str, year: i32, from: usize) -> Vec<Record> {
    let mut records: Vec<Record> = Vec::new();
    let mut offset = 0usize;
    let mut current: Option<(Record, Vec<String>)> = None;
    let finish = |current: Option<(Record, Vec<String>)>, records: &mut Vec<Record>| {
        if let Some((mut record, chain)) = current {
            if let Some((file, line)) = forever_place(&chain.join("\n")) {
                // The line of our own code in the chain is the place to look at.
                put(&mut record.attributes, "code.filepath", json!(file));
                put(&mut record.attributes, "code.lineno", json!(line));
            }
            put(&mut record.attributes, "taint.chain", json!(chain));
            records.push(record);
        }
    };
    for raw in text.split_inclusive('\n') {
        let start = offset;
        offset += raw.len();
        let line = raw.trim_end_matches(['\r', '\n']);
        let Some((stamp, body, indent)) = split_line(line) else { continue };
        if indent >= 4 {
            if let Some((_, chain)) = current.as_mut() {
                chain.push(body.to_string());
            }
            continue;
        }
        finish(current.take(), &mut records);
        if start < from {
            continue;
        }
        let (addon, kind) = taint_head(body);
        let (number, text) = severity(kind);
        let mut attributes = Map::new();
        put(&mut attributes, "log.source", json!("taint.log"));
        put(&mut attributes, "log.file.path", json!(path));
        put(&mut attributes, "log.record.offset", json!(start));
        put(&mut attributes, "event.name", json!("taint"));
        put(&mut attributes, "error.kind", json!(kind));
        if let Some(addon) = addon {
            put(&mut attributes, "addon.name", json!(addon));
        }
        if let Some((file, line)) = code_place(body) {
            put(&mut attributes, "code.filepath", json!(file));
            put(&mut attributes, "code.lineno", json!(line));
        }
        let record = Record { time: taint_time(stamp, year), time_unix: None, severity_number: number, severity_text: text, body: body.to_string(), attributes };
        current = Some((record, Vec::new()));
    }
    finish(current.take(), &mut records);
    records
}

// ------------------------------------------------------------------------------------------------
// ForeverTraceDB

fn text_of(value: Option<&Value>) -> String {
    value.and_then(Value::text).unwrap_or_default()
}

fn json_of(value: Option<&Value>) -> Json {
    match value {
        Some(Value::Bool(flag)) => json!(flag),
        Some(Value::Number(number)) if number.fract() == 0.0 => json!(*number as i64),
        Some(Value::Number(number)) => json!(number),
        Some(Value::Str(text)) => json!(text),
        Some(Value::Table(table)) => {
            let mut map = Map::new();
            for (key, entry) in &table.entries {
                let name = match key {
                    Key::Str(text) => text.clone(),
                    Key::Number(number) => format!("{number}"),
                    Key::Bool(flag) => flag.to_string(),
                };
                map.insert(name, json_of(Some(entry)));
            }
            Json::Object(map)
        }
        _ => Json::Null,
    }
}

/// The time of a stamp: `at` ("2026-11-23 14:02:11") and `t`.
fn stamp_time(stamp: &Value) -> (String, Option<i64>) {
    let at = text_of(stamp.field("at")).replacen(' ', "T", 1);
    let t = stamp.field("t").and_then(Value::as_f64).map(|t| t as i64);
    (at, t)
}

/// The place and time attributes of a stamp.
fn stamp_attributes(attributes: &mut Map<String, Json>, stamp: &Value) {
    put(attributes, "game.session", json_of(stamp.field("session")));
    put(attributes, "game.map", json_of(stamp.field("map")));
    put(attributes, "game.zone", json_of(stamp.field("zone")));
    put(attributes, "game.fight", json_of(stamp.field("fight")));
    put(attributes, "event.sequence", json_of(stamp.field("seq")));
}

fn trace_attributes(path: &str, name: &str, key: String) -> Map<String, Json> {
    let mut attributes = Map::new();
    put(&mut attributes, "log.source", json!("ForeverTraceDB"));
    put(&mut attributes, "log.file.path", json!(path));
    put(&mut attributes, "log.record.key", json!(key));
    put(&mut attributes, "event.name", json!(name));
    attributes
}

fn list_of<'a>(db: &'a Table, name: &str) -> Vec<&'a Value> {
    db.get(name).and_then(Value::as_table).map(Table::list).unwrap_or_default()
}

/// Reads the text of ForeverTrace.lua: sessions, errors, events and marks, each a record.
pub fn parse_forever_trace(text: &str, path: &str) -> Result<Vec<Record>, String> {
    let variables = savedvars::parse(text).map_err(|error| format!("{path}: {error}"))?;
    let Some(db) = variables.iter().find(|(name, _)| name == "ForeverTraceDB").and_then(|(_, value)| value.as_table()) else {
        return Ok(Vec::new());
    };
    let mut records = Vec::new();

    for session in list_of(db, "sessions") {
        let number = text_of(session.field("session"));
        let how = text_of(session.field("how"));
        let mut attributes = trace_attributes(path, "session", format!("session:{number}"));
        put(&mut attributes, "game.session", json_of(session.field("session")));
        put(&mut attributes, "game.reload", json!(how == "reload"));
        put(&mut attributes, "game.build", json_of(session.field("build")));
        put(&mut attributes, "game.character", json_of(session.field("character")));
        put(&mut attributes, "game.versions", json_of(session.field("versions")));
        put(&mut attributes, "event.sequence", json_of(session.field("seq")));
        let (time, time_unix) = stamp_time(session);
        records.push(Record { time, time_unix, severity_number: 9, severity_text: "INFO", body: format!("session {number} ({how})"), attributes });
    }

    for entry in list_of(db, "errors") {
        if entry.field("test").is_some_and(Value::as_bool) {
            continue;
        }
        let kind = text_of(entry.field("kind"));
        let message = text_of(entry.field("message"));
        let stack = text_of(entry.field("stack"));
        let mut attributes = trace_attributes(path, "error", format!("error:{}", text_of(entry.field("id"))));
        put(&mut attributes, "error.kind", json!(kind));
        put(&mut attributes, "error.id", json_of(entry.field("id")));
        put(&mut attributes, "error.count", json_of(entry.field("count")));
        put(&mut attributes, "addon.name", json_of(entry.field("addon")));
        put(&mut attributes, "addon.forever", json_of(entry.field("forever")));
        put(&mut attributes, "addon.version", json_of(entry.field("version")));
        put(&mut attributes, "exception.stacktrace", json!(stack));
        put(&mut attributes, "error.locals", json_of(entry.field("locals")));
        if let Some((file, line)) = forever_place(&format!("{message}\n{stack}")).or_else(|| code_place(&message)) {
            put(&mut attributes, "code.filepath", json!(file));
            put(&mut attributes, "code.lineno", json!(line));
        }
        if let Some(origin) = secret_origin(&message) {
            put(&mut attributes, "secret.origin", json!(origin));
        }
        if let Some(first) = entry.field("first") {
            put(&mut attributes, "error.first_time", json!(stamp_time(first).0));
        }
        let last = entry.field("last");
        if let Some(last) = last {
            stamp_attributes(&mut attributes, last);
        }
        let (time, time_unix) = last.map(stamp_time).unwrap_or_default();
        let (number, text) = severity(&kind);
        records.push(Record { time, time_unix, severity_number: number, severity_text: text, body: message, attributes });
    }

    for (index, event) in list_of(db, "events").into_iter().enumerate() {
        let kind = text_of(event.field("kind"));
        let session = text_of(event.field("session"));
        let mut attributes = trace_attributes(path, &kind, format!("event:{session}:{}", event.field("seq").and_then(Value::text).unwrap_or_else(|| (index + 1).to_string())));
        put(&mut attributes, "addon.name", json_of(event.field("addon")));
        put(&mut attributes, "event.count", json_of(event.field("n")));
        stamp_attributes(&mut attributes, event);
        let (number, text) = severity(&kind);
        let (time, time_unix) = stamp_time(event);
        records.push(Record { time, time_unix, severity_number: number, severity_text: text, body: text_of(event.field("text")), attributes });
    }

    for (index, mark) in list_of(db, "marks").into_iter().enumerate() {
        let session = text_of(mark.field("session"));
        let mut attributes = trace_attributes(path, "mark", format!("mark:{session}:{}", index + 1));
        stamp_attributes(&mut attributes, mark);
        let (time, time_unix) = stamp_time(mark);
        records.push(Record { time, time_unix, severity_number: 9, severity_text: "INFO", body: text_of(mark.field("text")), attributes });
    }

    records.sort_by(|a, b| a.time.cmp(&b.time));
    Ok(records)
}

/// Reads a file by its name: taint.log, or a Forever Trace saved-variables file. `year` is for
/// taint.log (the file has none): the year of the file's last change when not given.
pub fn parse_file(path: &Path, year: Option<i32>) -> Result<Vec<Record>, String> {
    let bytes = std::fs::read(path).map_err(|error| format!("{}: {error}", path.display()))?;
    let text = String::from_utf8_lossy(&bytes);
    let shown = path.display().to_string();
    let name = path.file_name().and_then(|name| name.to_str()).unwrap_or("").to_ascii_lowercase();
    if name == "taint.log" {
        let year = year.unwrap_or_else(|| modified_year(path));
        Ok(parse_taint_log(&text, &shown, year, 0))
    } else {
        parse_forever_trace(&text, &shown)
    }
}

fn modified_year(path: &Path) -> i32 {
    let seconds = std::fs::metadata(path)
        .and_then(|meta| meta.modified())
        .ok()
        .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0);
    // Days since 1970 to a civil year (Howard Hinnant's algorithm).
    let days = seconds.div_euclid(86_400) + 719_468;
    let era = days.div_euclid(146_097);
    let doe = days - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + if month <= 2 { 1 } else { 0 }) as i32
}

/// `FPROBE-<unix seconds>-<kind>` markers in a text: (marker, seconds, kind).
pub fn probe_markers(text: &str) -> Vec<(String, i64, String)> {
    let mut found = Vec::new();
    let mut rest = text;
    while let Some(at) = rest.find("FPROBE") {
        let word: String = rest[at..].chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_').collect();
        let parts: Vec<&str> = word.split(['-', '_']).collect();
        if parts.len() >= 3 {
            if let Ok(seconds) = parts[1].parse::<i64>() {
                found.push((format!("FPROBE-{}-{}", parts[1], parts[2]), seconds, parts[2].to_string()));
            }
        }
        rest = &rest[at + word.len().max(6)..];
    }
    found
}

/// Watches files for probe markers for `seconds`, every 100 ms, and prints each new marker with
/// the time from its `time()` in the game to the moment it was seen on disk. For P1 and P3.
pub fn watch_probe_markers(files: &[std::path::PathBuf], seconds: u64) {
    use std::collections::BTreeSet;
    use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
    let read = |path: &Path| std::fs::read(path).map(|bytes| String::from_utf8_lossy(&bytes).into_owned()).unwrap_or_default();
    // Markers already in the files are old.
    let mut seen: BTreeSet<String> = files.iter().flat_map(|path| probe_markers(&read(path))).map(|(marker, _, _)| marker).collect();
    for path in files {
        println!("watching {}", path.display());
    }
    println!("type /foreverprobe live in the game, then /reload; {seconds} seconds");
    let end = Instant::now() + Duration::from_secs(seconds);
    while Instant::now() < end {
        for path in files {
            for (marker, at, kind) in probe_markers(&read(path)) {
                if seen.insert(marker.clone()) {
                    let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0);
                    println!("{kind:7} {marker} in {} after {:.1} s (the game's time() has whole seconds)", path.display(), now - at as f64);
                }
            }
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn probe_markers_are_found_in_chat_taint_and_saved_variables() {
        let text = "[1. FProbe1] Tester: FPROBE-1764000000-chat\nreading global FPROBE_1764000001_taint (true)\n[\"live\"] = \"FPROBE-1764000002-reload\",";
        let found = super::probe_markers(text);
        let kinds: Vec<&str> = found.iter().map(|(_, _, kind)| kind.as_str()).collect();
        assert_eq!(kinds, ["chat", "taint", "reload"]);
        assert_eq!(found[1].0, "FPROBE-1764000001-taint");
    }

    use super::*;

    #[test]
    fn a_record_of_taint_log_has_the_addon_the_place_and_the_chain() {
        let text = "\
11/24 03:13:58.778  Execution tainted by OpenMap while reading global OpenMap (<table: 00000227d65a8110>) - Interface/AddOns/Blizzard_SettingsDefinitions_Frame/Keybindings.lua:221
11/24 03:13:58.778      Interface/AddOns/Blizzard_SettingsDefinitions_Frame/Keybindings.lua:221
11/24 03:13:58.778      securecallfunction()
11/24 03:14:02.001  An action was blocked because of taint from ForeverBags - UseContainerItem()
11/24 03:14:02.001      Interface/AddOns/ForeverBags/Store.lua:219 OnClick()
";
        let records = parse_taint_log(text, "taint.log", 2026, 0);
        assert_eq!(records.len(), 2);
        let first = &records[0];
        assert_eq!(first.time, "2026-11-24T03:13:58.778");
        assert_eq!(first.attributes["addon.name"], "OpenMap");
        assert_eq!(first.attributes["error.kind"], "taint");
        assert_eq!(first.attributes["code.filepath"], "Interface/AddOns/Blizzard_SettingsDefinitions_Frame/Keybindings.lua");
        assert_eq!(first.attributes["code.lineno"], 221);
        assert_eq!(first.attributes["taint.chain"], json!(["Interface/AddOns/Blizzard_SettingsDefinitions_Frame/Keybindings.lua:221", "securecallfunction()"]));
        assert_eq!(first.severity_text, "WARN");
        let second = &records[1];
        assert_eq!(second.attributes["error.kind"], "blocked");
        assert_eq!(second.attributes["addon.name"], "ForeverBags");
        // The line of our own code in the chain wins over the place in the head.
        assert_eq!(second.attributes["code.filepath"], "Interface/AddOns/ForeverBags/Store.lua");
        assert_eq!(second.attributes["code.lineno"], 219);
        assert_eq!(second.severity_number, 17);
        // From the offset of the second record on, only it is read.
        let offset = second.attributes["log.record.offset"].as_u64().unwrap() as usize;
        assert_eq!(parse_taint_log(text, "taint.log", 2026, offset).len(), 1);
    }

    #[test]
    fn forever_trace_errors_events_sessions_and_marks_are_records() {
        let text = r#"
ForeverTraceDB = {
  ["session"] = 3,
  ["sessions"] = {
    { ["session"] = 3, ["t"] = 1764000000, ["at"] = "2025-11-24 15:00:00", ["how"] = "reload", ["build"] = "70959", ["versions"] = { ["ForeverBags"] = "0.1.17" } },
  },
  ["errors"] = {
    {
      ["id"] = 7, ["kind"] = "error", ["count"] = 2, ["addon"] = "ForeverBags", ["forever"] = "ForeverBags", ["ours"] = true,
      ["message"] = "Interface/AddOns/ForeverBags/Store.lua:219: attempt to compare a secret value (the secret value came from UnitHealth() at Interface/AddOns/ForeverBags/Store.lua:210)",
      ["stack"] = "[string \"@Interface/AddOns/ForeverBags/Store.lua\"]:219: in function <...>",
      ["first"] = { ["t"] = 1764000010, ["at"] = "2025-11-24 15:00:10", ["session"] = 3 },
      ["last"] = { ["t"] = 1764000020, ["at"] = "2025-11-24 15:00:20", ["session"] = 3, ["zone"] = "Elwynn Forest", ["fight"] = true, ["seq"] = 12 },
    },
    { ["id"] = 8, ["kind"] = "error", ["message"] = "test", ["test"] = true },
  },
  ["events"] = {
    { ["kind"] = "zone", ["text"] = "Westfall", ["t"] = 1764000005, ["at"] = "2025-11-24 15:00:05", ["session"] = 3, ["n"] = 2 },
  },
  ["marks"] = {
    { ["text"] = "bag opened slowly", ["t"] = 1764000030, ["at"] = "2025-11-24 15:00:30", ["session"] = 3 },
  },
}
"#;
        let records = parse_forever_trace(text, "ForeverTrace.lua").unwrap();
        let names: Vec<&str> = records.iter().map(|record| record.attributes["event.name"].as_str().unwrap()).collect();
        assert_eq!(names, ["session", "zone", "error", "mark"]);
        let error = &records[2];
        assert_eq!(error.time, "2025-11-24T15:00:20");
        assert_eq!(error.time_unix, Some(1764000020));
        assert_eq!(error.severity_text, "ERROR");
        assert_eq!(error.attributes["error.count"], 2);
        assert_eq!(error.attributes["code.filepath"], "Interface/AddOns/ForeverBags/Store.lua");
        assert_eq!(error.attributes["code.lineno"], 219);
        assert_eq!(error.attributes["secret.origin"], "(the secret value came from UnitHealth() at Interface/AddOns/ForeverBags/Store.lua:210)");
        assert_eq!(error.attributes["game.zone"], "Elwynn Forest");
        assert_eq!(error.attributes["event.sequence"], 12);
        assert_eq!(error.attributes["log.record.key"], "error:7");
        assert_eq!(records[0].attributes["game.reload"], true);
        assert_eq!(records[1].attributes["event.count"], 2);
        // One record is one JSON line.
        assert!(!serde_json::to_string(error).unwrap().contains('\n'));
    }
}
