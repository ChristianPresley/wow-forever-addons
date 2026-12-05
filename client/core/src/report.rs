//! Turns the errors that Forever Trace saved into a report that a player can send.
//!
//! Forever Trace keeps `ForeverTraceDB` in `WTF/Account/<account>/SavedVariables/ForeverTrace.lua`
//! of the install. The game writes that file on `/reload` and on logout only. The report
//! holds the errors and the addon versions. It leaves out what can name a person: the account
//! folder names, the character names, the paths of the computer, and the local values and
//! events that Forever Trace also keeps.

use std::cmp::Ordering;
use std::fs;
use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::detect::Install;
use crate::error::{Error, Result};
use crate::savedvars::{self, Table, Value};

pub const TRACE_FILE: &str = "ForeverTrace.lua";
pub const TRACE_VARIABLE: &str = "ForeverTraceDB";

/// The most errors of one account in a report, the newest first.
pub const MAX_ERRORS: usize = 50;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ErrorReport {
    /// The report as Markdown.
    pub text: String,
    /// How many accounts had a Forever Trace file.
    pub accounts: usize,
    /// How many errors the report lists.
    pub errors: usize,
}

/// The Forever Trace file of each account of the install, with the account folder name.
pub fn trace_files(install: &Install) -> Vec<(String, PathBuf)> {
    let accounts = install.flavor_dir.join("WTF").join("Account");
    let Ok(entries) = fs::read_dir(&accounts) else { return Vec::new() };
    let mut found: Vec<(String, PathBuf)> = entries
        .flatten()
        .filter(|entry| entry.path().is_dir())
        .map(|entry| (entry.file_name().to_string_lossy().into_owned(), entry.path().join("SavedVariables").join(TRACE_FILE)))
        .filter(|(name, path)| !name.eq_ignore_ascii_case("SavedVariables") && path.is_file())
        .collect();
    found.sort();
    found
}

/// Replaces each of `names` in `text`, in any letter case, with `with`.
fn replace_all(text: &str, names: &[String], with: &str) -> String {
    let mut out = text.to_string();
    for name in names {
        if name.chars().count() < 2 {
            continue;
        }
        let lower_name = name.to_lowercase();
        let mut result = String::with_capacity(out.len());
        let mut rest = out.as_str();
        loop {
            let lower_rest = rest.to_lowercase();
            // Lowercasing can change the length of some letters; fall back to an exact match then.
            let at = if lower_rest.len() == rest.len() { lower_rest.find(&lower_name) } else { rest.find(name.as_str()) };
            match at {
                Some(at) if rest.is_char_boundary(at) && rest.is_char_boundary(at + name.len()) => {
                    result.push_str(&rest[..at]);
                    result.push_str(with);
                    rest = &rest[at + name.len()..];
                }
                _ => {
                    result.push_str(rest);
                    break;
                }
            }
        }
        out = result;
    }
    out
}

/// Takes out what can name the player.
struct Scrubber {
    accounts: Vec<String>,
    characters: Vec<String>,
    paths: Vec<String>,
}

impl Scrubber {
    fn clean(&self, text: &str) -> String {
        let text = replace_all(text, &self.paths, "<folder>");
        let text = replace_all(&text, &self.accounts, "<account>");
        replace_all(&text, &self.characters, "<character>")
    }
}

/// The path forms of `path` that can show up in a message: with `\` and with `/`.
fn path_forms(path: &Path) -> Vec<String> {
    let text = path.to_string_lossy().trim_end_matches(['\\', '/']).to_string();
    let mut forms = vec![text.replace('/', "\\"), text.replace('\\', "/")];
    forms.dedup();
    forms.into_iter().filter(|form| form.len() > 3).collect()
}

fn text_of(value: Option<&Value>) -> String {
    value.and_then(Value::text).unwrap_or_default()
}

fn stamp_at(entry: &Value, field: &str) -> String {
    text_of(entry.field(field).and_then(|stamp| stamp.field("at")))
}

fn stamp_t(entry: &Value, field: &str) -> f64 {
    entry.field(field).and_then(|stamp| stamp.field("t")).and_then(Value::as_f64).unwrap_or(0.0)
}

/// The names of all characters that the sessions name. A name can be "Name" or "Name-Realm";
/// both parts are taken out, the realm only together with the name.
fn characters_of(db: &Table) -> Vec<String> {
    let mut names = Vec::new();
    if let Some(sessions) = db.get("sessions").and_then(Value::as_table) {
        for session in sessions.list() {
            let name = text_of(session.field("character"));
            if name.is_empty() {
                continue;
            }
            names.push(name.clone());
            if let Some((first, _)) = name.split_once('-') {
                names.push(first.to_string());
            }
        }
    }
    // The longest first, so "Name-Realm" goes before "Name".
    names.sort_by(|a, b| b.len().cmp(&a.len()).then_with(|| a.cmp(b)));
    names.dedup();
    names
}

fn fenced(text: &str) -> String {
    let fence = if text.contains("```") { "~~~~" } else { "```" };
    format!("{fence}\n{}\n{fence}\n", text.trim_end())
}

fn account_section(out: &mut String, label: &str, db: &Table, scrub: &Scrubber) -> usize {
    out.push_str(&format!("\n## {label}\n\n"));

    let sessions = db.get("sessions").and_then(Value::as_table).map(Table::list).unwrap_or_default();
    if let Some(last) = sessions.last() {
        out.push_str(&format!("Last session: {} ({}), game build {}.\n", stamp_or(&text_of(last.field("at"))), text_of(last.field("how")), stamp_or(&text_of(last.field("build")))));
        if let Some(versions) = last.field("versions").and_then(Value::as_table) {
            let mut list: Vec<String> = versions
                .entries
                .iter()
                .filter_map(|(key, value)| match key {
                    savedvars::Key::Str(name) => Some(format!("{name} {}", value.text().unwrap_or_default())),
                    _ => None,
                })
                .collect();
            list.sort();
            if !list.is_empty() {
                out.push_str(&format!("Forever addons: {}.\n", list.join(", ")));
            }
        }
        let others = last.field("others").and_then(Value::as_table).map(|table| table.list().len()).unwrap_or(0);
        if others > 0 {
            out.push_str(&format!("Other addons loaded: {others}.\n"));
        }
        if let Some(hook) = last.field("hook") {
            out.push_str(if hook.as_bool() { "Lua errors were seen in that session.\n" } else { "Lua errors were not seen in that session.\n" });
        }
    }

    let mut errors: Vec<&Value> = db.get("errors").and_then(Value::as_table).map(Table::list).unwrap_or_default();
    errors.retain(|entry| !entry.field("test").is_some_and(Value::as_bool));
    errors.sort_by(|a, b| {
        stamp_t(b, "last")
            .partial_cmp(&stamp_t(a, "last"))
            .unwrap_or(Ordering::Equal)
            .then_with(|| b.field("id").and_then(Value::as_f64).partial_cmp(&a.field("id").and_then(Value::as_f64)).unwrap_or(Ordering::Equal))
    });
    if errors.is_empty() {
        out.push_str("\nNo errors are stored.\n");
        return 0;
    }
    let shown = errors.len().min(MAX_ERRORS);
    out.push_str(&format!("\n{} errors stored{}, the newest first.\n", errors.len(), if shown < errors.len() { format!(", {shown} shown") } else { String::new() }));
    for entry in &errors[..shown] {
        let addon = text_of(entry.field("addon"));
        let version = text_of(entry.field("version"));
        let ours = entry.field("ours").is_some_and(Value::as_bool);
        out.push_str(&format!(
            "\n### #{} {} in {}{}{}\n\n",
            text_of(entry.field("id")),
            stamp_or(&text_of(entry.field("kind"))),
            if addon.is_empty() { "?".to_string() } else { addon },
            if version.is_empty() { String::new() } else { format!(" {version}") },
            if ours { "" } else { " (not a Forever addon)" },
        ));
        out.push_str(&format!(
            "{} times. First {}, last {}{}.\n\n",
            stamp_or(&text_of(entry.field("count"))),
            stamp_or(&stamp_at(entry, "first")),
            stamp_or(&stamp_at(entry, "last")),
            match text_of(entry.field("last").and_then(|stamp| stamp.field("zone"))) {
                zone if zone.is_empty() => String::new(),
                zone => format!(" in {zone}"),
            },
        ));
        out.push_str(&fenced(&scrub.clean(&text_of(entry.field("message")))));
        let stack = text_of(entry.field("stack"));
        if !stack.trim().is_empty() {
            out.push('\n');
            out.push_str(&fenced(&scrub.clean(&stack)));
        }
    }
    shown
}

fn stamp_or(text: &str) -> String {
    if text.is_empty() {
        "?".to_string()
    } else {
        text.to_string()
    }
}

/// Builds the report from the Forever Trace files of the install.
pub fn build_report(install: &Install, manager_version: &str) -> Result<ErrorReport> {
    let files = trace_files(install);
    if files.is_empty() {
        return Err(Error::other(
            "No Forever Trace file was found in this install. Install Forever Trace, play until the error happens, then type /reload or log out: the game writes the file only then.",
        ));
    }

    let mut paths = Vec::new();
    for path in [Some(install.root.clone()), std::env::var_os("USERPROFILE").map(PathBuf::from), std::env::var_os("HOME").map(PathBuf::from)].into_iter().flatten() {
        paths.extend(path_forms(&path));
    }
    paths.sort_by(|a, b| b.len().cmp(&a.len()));

    let mut out = String::new();
    out.push_str("# Forever Trace error report\n\n");
    out.push_str(&format!(
        "Made by the Forever Addon Manager {manager_version} for WoW: Forever {}.\n",
        install.version.as_deref().unwrap_or("(version unknown)")
    ));
    out.push_str("Account names, character names and the folders of this computer are replaced with <account>, <character> and <folder>. Local values, events and markers are not included.\n");

    let accounts: Vec<String> = files.iter().map(|(name, _)| name.clone()).collect();
    let mut total = 0;
    for (index, (_, path)) in files.iter().enumerate() {
        let label = format!("Account {}", index + 1);
        let text = fs::read(path).map_err(|error| Error::other(format!("Cannot read the Forever Trace file of {label}: {error}")))?;
        let variables = savedvars::parse(&String::from_utf8_lossy(&text));
        let db = match &variables {
            Ok(variables) => variables.iter().find(|(name, _)| name == TRACE_VARIABLE).and_then(|(_, value)| value.as_table()),
            Err(error) => {
                out.push_str(&format!("\n## {label}\n\n{}\n", error.message));
                continue;
            }
        };
        let Some(db) = db else {
            out.push_str(&format!("\n## {label}\n\nThe file holds no {TRACE_VARIABLE}.\n"));
            continue;
        };
        let scrub = Scrubber { accounts: accounts.clone(), characters: characters_of(db), paths: paths.clone() };
        total += account_section(&mut out, &label, db, &scrub);
    }
    Ok(ErrorReport { text: out, accounts: files.len(), errors: total })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_replaced_in_any_letter_case() {
        let names = vec!["Thrall-Area52".to_string(), "Thrall".to_string()];
        assert_eq!(replace_all("THRALL-area52 hit thrall.", &names, "<c>"), "<c> hit <c>.");
        assert_eq!(replace_all("nothing here", &names, "<c>"), "nothing here");
    }
}
