use std::fs::{self, OpenOptions};
use std::io::Write;
use wfam_observe::*;

const SAMPLE: &str = include_str!("samples/taint.log");

fn parse_all(text: &str) -> Vec<Record> {
    let mut p = TaintParser::new("Logs/taint.log", None);
    let mut out = Vec::new();
    let mut off = 0u64;
    for line in text.split_inclusive('\n') {
        p.line(off, line.trim_end_matches('\n'), &mut out);
        off += line.len() as u64;
    }
    p.flush(&mut out);
    out
}

#[test]
fn sample_parses_into_records_with_chains() {
    let recs = parse_all(SAMPLE);
    let headers = SAMPLE.lines().filter(|l| l.get(18..20) == Some("  ") && l.get(20..21) != Some(" ")).count();
    assert_eq!(recs.len(), headers);
    let r = &recs[0];
    assert!(r.time.ends_with("-11-24T03:13:58.778"), "{}", r.time);
    assert_eq!(r.severity_number, 13);
    assert_eq!(r.attributes["log.source"], "taint.log");
    assert_eq!(r.attributes["error.kind"], "taint");
    assert_eq!(r.attributes["addon.name"], "Questie");
    assert_eq!(r.attributes["taint.chain"].as_array().unwrap().len(), 15);
    assert_eq!(r.offset(), Some(0));
    // Offsets are distinct and increasing, so (file, id, offset) deduplicates.
    assert!(recs.windows(2).all(|w| w[0].offset() < w[1].offset()));
}

#[test]
fn non_blizzard_frame_wins_as_code_location() {
    let text = "01/02 03:04:05.678  An action was blocked because of taint from ForeverBags - UseContainerItem()\n\
01/02 03:04:05.678      Interface/AddOns/Blizzard_X/A.lua:10 f()\n\
01/02 03:04:05.678      Interface/AddOns/ForeverBags/Bags.lua:42 Click()\n";
    let r = &parse_all(text)[0];
    assert_eq!(r.attributes["error.kind"], "blocked");
    assert_eq!(r.severity_text, "ERROR");
    assert_eq!(r.severity_number, 17);
    assert_eq!(r.attributes["addon.name"], "ForeverBags");
    assert_eq!(r.attributes["code.filepath"], "Interface/AddOns/ForeverBags/Bags.lua");
    assert_eq!(r.attributes["code.lineno"], 42);
}

#[test]
fn tail_resumes_handles_partial_lines_and_truncation() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("taint.log");
    let (a, b) = SAMPLE.split_at(SAMPLE.len() / 2);
    fs::write(&path, a).unwrap();
    let mut tail = Tail::new(path.clone(), TaintParser::new("Logs/taint.log", None));
    let mut pos = Position::default();
    let mut out = Vec::new();
    tail.poll(&mut pos, &mut out, |p, id| p.set_id(id)).unwrap();
    assert!(pos.offset <= a.len() as u64 && SAMPLE.as_bytes()[pos.offset as usize - 1] == b'\n');
    OpenOptions::new().append(true).open(&path).unwrap().write_all(b.as_bytes()).unwrap();
    tail.poll(&mut pos, &mut out, |p, id| p.set_id(id)).unwrap();
    tail.parser.flush(&mut out);
    assert_eq!(pos.offset, SAMPLE.len() as u64);
    assert_eq!(out.len(), parse_all(SAMPLE).len());

    // Truncate (game restart): the tail starts again from 0.
    let first = SAMPLE.lines().next().unwrap();
    fs::write(&path, format!("{first}\n")).unwrap();
    let mut again = Vec::new();
    tail.poll(&mut pos, &mut again, |p, id| p.set_id(id)).unwrap();
    tail.parser.flush(&mut again);
    assert_eq!(again.len(), 1);
    assert_eq!(again[0].offset(), Some(0));
}

#[test]
fn checkpoint_round_trips() {
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("checkpoint.json");
    let mut cp = Checkpoint::default();
    cp.files.insert("Logs/taint.log".into(), Position { id: "7".into(), offset: 99 });
    cp.save(&p).unwrap();
    assert_eq!(Checkpoint::load(&p).files["Logs/taint.log"].offset, 99);
}
