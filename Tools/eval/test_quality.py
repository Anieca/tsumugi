import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import daily
import longform
import quality
import retype
import observations


class ObservationTests(unittest.TestCase):
    def test_groups_and_outcomes(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "metrics-2026-12-14-0.15.0.json"
            c = {"ghost.shown": 1, "ghost.typed": 1, "key.4": 19, "key.100": 1}
            path.write_text(json.dumps({"test": {"short": c, "long": c}}))
            rows = observations.read(Path(root))
            row = rows["0.15.0", "test", "全体"]
            self.assertEqual(row["ghost.shown"], 2)
            self.assertEqual(observations.p95(row, "key."), "≤4ms")
            self.assertEqual(len(observations.read(Path(root), True)), 2)
            self.assertFalse(observations.read(Path(root), day="2026-12-13"))
            row["ghost.tab"] = 1
            with self.assertRaises(ValueError):
                observations.validate(row)


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        self.old = dict(dataset="A", base=100, strokes=90, keys=80, hits=["a", "b"],
                        false_latin=["c"], missed_latin=[], wrong=2, misconverted=1, p95_ms=1)
        self.old["longform"] = {name: dict(chars=2000, units=200, input_keys=4000, manual=90,
                                           unresolved=15, space_only=0) for name in longform.DEV}
        self.new = copy.deepcopy(self.old)

    def decision(self):
        return quality.decide(self.old, self.new)[0]

    def test_tie_and_noise_are_not_improvement(self):
        self.new["p95_ms"] = 0.9
        self.assertEqual(self.decision(), "hold")

    def test_improvement_and_regression_do_not_cancel(self):
        self.new["hits"].extend(["d", "e"])
        self.assertEqual(self.decision(), "hold")
        self.new["longform"]["melos"]["manual"] -= 1
        self.assertEqual(self.decision(), "accept")
        self.new["hits"].remove("a")
        self.assertEqual(self.decision(), "reject")

    def test_prediction_cannot_trade_quality_for_speed(self):
        self.new["keys"] -= 1
        self.new["longform"]["mdn"]["manual"] -= 1
        self.assertEqual(self.decision(), "accept")
        for key in ("wrong", "misconverted", "p95_ms"):
            self.new[key] += 1
            self.assertEqual(self.decision(), "reject")
            self.new[key] -= 1

    def test_latin_and_dataset_guard(self):
        self.new["false_latin"] = []
        self.new["longform"]["spider"]["manual"] -= 1
        self.assertEqual(self.decision(), "accept")
        self.new["missed_latin"] = ["d"]
        self.assertEqual(self.decision(), "reject")
        self.new["dataset"] = "B"
        self.assertEqual(self.decision(), "invalid")

    def test_same_counts_on_a_new_day(self):
        row = {"category": "homophone", "miss": True, "count": 2}
        self.assertIsNone(daily.signature({"categories": [row]}))
        row["count"] = 3
        key = daily.signature({"date": "2026-12-01", "categories": [row]})
        self.assertTrue(key)
        self.assertEqual(key, daily.signature({"date": "2026-12-02", "categories": [row]}))

    @patch.object(longform, "run", return_value={})
    def test_daily_run_does_not_repeat_or_replace_baseline(self, run):
        summary = {"date": "2026-12-01", "categories": [{"category": "homophone", "miss": True, "count": 3}]}
        with tempfile.TemporaryDirectory() as root:
            out = Path(root)
            with patch.multiple(quality, OUT=out, BASE=out / "baseline.json"), \
                    patch.multiple(daily, ACTIVE=out / "active", LAST=out / "last-summary"):
                daily.start(summary)
                self.assertTrue(daily.ACTIVE.exists())
                with self.assertRaises(SystemExit):
                    daily.start(summary)
                daily.finish()
                self.assertFalse(daily.ACTIVE.exists())
                summary["date"] = "2026-12-02"
                with self.assertRaisesRegex(SystemExit, "新しい改善候補はありません"):
                    daily.start(summary)
                summary["categories"][0]["count"] += 1
                daily.start(summary)
                self.assertTrue(daily.ACTIVE.exists())

    def test_review_uses_version_order_and_minimum_volume(self):
        rates = {"0.9.9": {"commits": 100, "retyped": 5}, "0.10.0": {"commits": 99, "retyped": 10}}
        self.assertFalse(daily.review(rates))
        rates["0.10.0"]["commits"] = 100
        self.assertTrue(daily.review(rates))

    def test_longform_regression(self):
        self.new["longform"]["mdn"]["manual"] -= 5
        self.new["longform"]["spider"]["manual"] += 1
        self.assertEqual(self.decision(), "reject")
        self.new["longform"]["mdn"]["chars"] -= 2
        self.assertEqual(self.decision(), "invalid")

    def test_fixed_limits_survive_daily_baseline_changes(self):
        first = dict(units=175, input_keys=4814, manual=30, unresolved=5)
        second = dict(first, manual=14, unresolved=4)
        prediction = dict(model=1, base=520, shown=42, keys=313, wrong=17, misconverted=2)
        self.assertEqual(list(retype.regressions(first, second, prediction)), [])
        for row, fields in [(first, ["manual", "unresolved", "units"]),
                            (second, ["manual", "unresolved", "input_keys"]),
                            (prediction, ["keys", "wrong", "misconverted", "base"])]:
            for field in fields:
                row[field] += 1
                self.assertTrue(list(retype.regressions(first, second, prediction)), field)
                row[field] -= 1
        self.assertTrue(list(retype.regressions(first, second, dict(prediction, model=0))))
        self.assertTrue(list(retype.regressions(first, second, dict(prediction, shown=0))))

    def test_replay(self):
        rows = [dict(prefix="。", target=target, reading=reading, skip="") for target, reading in [
            ("これは API2 です", "これはAPI2です"), ("合計 3 件", "ごうけい3けん"),
            ("箸を使う", "はしをつかう"), ("架空の答え", "あ")]]
        attempts = longform.replay(json.dumps(rows).encode())
        result = longform.summarize(rows, attempts)
        self.assertEqual(attempts[0]["first"], rows[0]["target"])
        self.assertEqual(attempts[1]["first"], rows[1]["target"])
        self.assertEqual(attempts[-1]["status"], "unresolved")
        self.assertEqual(result["manual"], result["selected"] + result["unresolved"])
        self.assertEqual(result["spaces_checked"], 4)

    def test_frozen_corpus(self):
        result = quality.measure()
        self.assertEqual(result["base"], 520)
        self.assertEqual(sum(n for _, n in result["groups"].values()), len(quality.cases()))
        self.assertGreater(result["strokes"], 0)
        self.assertGreater(result["p95_ms"], 0)

    def test_retyping_only_within_app_version_and_time_window(self):
        with tempfile.TemporaryDirectory() as root:
            writing = Path(root) / "writing"
            writing.mkdir()
            events = []
            for t, kind, app, v in [(0, "commit", "a", "1"), (1, "delete", "a", "1"),
                                    (2, "commit", "a", "1"), (3, "delete", "b", "1"),
                                    (4, "commit", "b", "1"), (5, "delete", "b", "1"),
                                    (6, "commit", "b", "2"), (16, "delete", "b", "2"),
                                    (17, "commit", "b", "2"), (18, "delete", "b", "2"),
                                    (38, "commit", "b", "2")]:
                events.append(json.dumps(dict(t=f"2026-01-01T00:00:{t:02}.000Z", k=kind, app=app,
                                              version=v, s="synthetic")))
            (writing / "test.jsonl").write_text("\n".join(events))
            raw = subprocess.check_output([quality.CLI, "insights", root], cwd=root, text=True,
                                          env={"TSUMUGI_DICT": str(quality.ROOT / "build/system.dict")})
            self.assertNotIn("synthetic", raw)
            self.assertEqual(json.loads(raw)["retyping"], {"1": {"commits": 3, "retyped": 1}, "2": {"commits": 3}})


if __name__ == "__main__":
    unittest.main()
