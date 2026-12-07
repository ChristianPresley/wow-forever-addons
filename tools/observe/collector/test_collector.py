"""Run: python tools/observe/collector/test_collector.py  (needs only the standard library)."""
import json, os, sys, tempfile, unittest

os.environ["DB_PATH"] = os.path.join(tempfile.mkdtemp(), "t.db")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import collector  # noqa: E402


def rec(offset, body="Execution tainted by Questie while reading global X (<table: 00000227d65a8110>)", kind="taint"):
    return json.dumps({"time": "2026-11-24T03:13:58.778", "severity_number": 13, "severity_text": "WARN", "body": body,
                       "attributes": {"log.source": "taint.log", "log.file.path": "Logs/taint.log", "log.file.id": "1",
                                      "log.record.offset": offset, "error.kind": kind, "addon.name": "Questie",
                                      "watch.session": "s1", "taint.chain": ["a.lua:1"]}})


class CollectorTest(unittest.TestCase):
    def test_dedupe_group_replay(self):
        self.assertEqual(collector.ingest([rec(0), rec(100, body=rec(0) and "Execution tainted by Questie while reading global X (<table: 00000227aaaa0000>)")]), 2)
        self.assertEqual(collector.ingest([rec(0), rec(100)]), 0)  # same (file, id, offset): ignored
        groups = collector.groups({})
        self.assertEqual(len(groups), 1)  # table addresses differ, stack is the same
        self.assertEqual(groups[0]["n"], 2)
        self.assertEqual([r["rkey"] for r in collector.replay({"addon": ["Questie"]})], ["0", "100"])
        self.assertEqual(collector.reloads({})["addons"], ["Questie"])

    def test_trace_records_dedupe_on_key(self):
        r = json.dumps({"time": "2026-12-05T01:00:00", "time_unix": 1796460000, "severity_number": 17,
                        "severity_text": "ERROR", "body": "boom", "attributes": {
                            "log.source": "ForeverTraceDB", "log.file.path": "ForeverTrace.lua",
                            "log.record.key": "error:7", "error.kind": "error", "addon.forever": "ForeverBags",
                            "exception.stacktrace": "Interface/AddOns/ForeverBags/Bags.lua:42: in f"}})
        self.assertEqual(collector.ingest([r, r]), 1)
        self.assertEqual(collector.replay({"addon": ["ForeverBags"]})[0]["severity"], "ERROR")


if __name__ == "__main__":
    unittest.main()
