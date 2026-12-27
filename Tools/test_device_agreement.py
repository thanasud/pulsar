"""Tests for device_agreement.py: strap against watch agreement on small synthetic NOOP databases."""

import contextlib
import datetime
import importlib.util
import io
import pathlib
import sqlite3
import tempfile
import unittest

_SPEC = importlib.util.spec_from_file_location("device_agreement", pathlib.Path(__file__).with_name("device_agreement.py"))
da = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(da)

STRAP, WATCH = "my-whoop-noop", "apple-watch-noop"
START = datetime.date(2026, 11, 1)


def day(i):
    return (START + datetime.timedelta(days=i)).isoformat()


def ts(i, hour, minute=0):
    return int(datetime.datetime.combine(START + datetime.timedelta(days=i), datetime.time(hour, minute)).timestamp())


def make_db(path, n=30, watch_sleep_offset=0.0, tables=("dailyMetric", "metricSeries", "sleepSession", "workout",
                                                        "whoopDailyEnergy")):
    c = sqlite3.connect(path)
    if "dailyMetric" in tables:
        c.execute("CREATE TABLE dailyMetric (deviceId TEXT, day TEXT, totalSleepMin REAL, deepMin REAL, remMin REAL,"
                  " restingHr INTEGER, avgHrv REAL, recovery REAL, strain REAL, steps INTEGER, PRIMARY KEY(deviceId, day))")
    if "metricSeries" in tables:
        c.execute("CREATE TABLE metricSeries (deviceId TEXT, day TEXT, key TEXT, value REAL, PRIMARY KEY(deviceId, day, key))")
    if "sleepSession" in tables:
        c.execute("CREATE TABLE sleepSession (deviceId TEXT, startTs INTEGER, endTs INTEGER, startTsAdjusted INTEGER)")
    if "workout" in tables:
        c.execute("CREATE TABLE workout (deviceId TEXT, startTs INTEGER, endTs INTEGER, sport TEXT)")
    if "whoopDailyEnergy" in tables:
        c.execute("CREATE TABLE whoopDailyEnergy (deviceId TEXT, day TEXT, rawTotalKcal REAL)")
    for dev, off in ((STRAP, 0.0), (WATCH, watch_sleep_offset)):
        for i in range(n):
            base = 400 + (i * 7) % 60
            if "dailyMetric" in tables:
                c.execute("INSERT INTO dailyMetric VALUES (?,?,?,?,?,?,?,?,?,?)",
                          (dev, day(i), base + off, 60 + i % 9, 80 + i % 11, 50 + i % 5, 40 + i, 10 + (i * 13) % 80,
                           5 + (i * 3) % 14, 6000 + i * 100))
            if "metricSeries" in tables:
                c.execute("INSERT INTO metricSeries VALUES (?,?,?,?)", (dev, day(i), "sleep_performance", 60 + i % 30))
            if "sleepSession" in tables:
                c.execute("INSERT INTO sleepSession VALUES (?,?,?,NULL)", (dev, ts(i, 23) - 86400, ts(i, 7)))
                c.execute("INSERT INTO sleepSession VALUES (?,?,?,NULL)", (dev, ts(i, 14), ts(i, 14, 30)))  # nap
            if "whoopDailyEnergy" in tables:
                c.execute("INSERT INTO whoopDailyEnergy VALUES (?,?,?)", (dev, day(i), 2400 + i * 5))
    if "workout" in tables:
        for i in range(0, n, 3):
            c.execute("INSERT INTO workout VALUES (?,?,?,'run')", (STRAP, ts(i, 18), ts(i, 19)))
    c.commit()
    c.close()


class DeviceAgreementTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.path = str(pathlib.Path(self._tmp.name) / "noop.sqlite")

    def run_cli(self, *extra):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = da.main([self.path, *extra])
        return code, out.getvalue()

    def by_name(self):
        return {r["name"]: r for r in da.compute(self.path, STRAP, WATCH)}

    def test_identical_devices_pass(self):
        make_db(self.path)
        code, _ = self.run_cli()
        self.assertEqual(code, 0)
        res = self.by_name()
        for name in ("Sleep duration", "Sleep onset", "Wake time", "Resting HR", "Charge", "Rest", "Effort", "Total energy"):
            self.assertEqual(res[name]["status"], "PASS", name)
        self.assertEqual(res["Deep sleep"]["status"], "REPORT")
        self.assertAlmostEqual(res["Charge"]["spearman"], 1.0)

    def test_constant_sleep_offset_fails_duration(self):
        make_db(self.path, watch_sleep_offset=40.0)
        code, _ = self.run_cli()
        self.assertEqual(code, 1)
        self.assertEqual(self.by_name()["Sleep duration"]["status"], "FAIL")

    def test_ten_days_not_enough_data(self):
        make_db(self.path, n=10)
        code, out = self.run_cli()
        self.assertEqual(code, 3)
        self.assertIn("NOT ENOUGH DATA", out)

    def test_spearman_with_ties(self):
        # ranks x: 1.5 1.5 3 4 ; ranks y: 1 2 3.5 3.5 ; hand-computed rho = 0.7 / sqrt(0.9 * 0.9)... see below
        xs, ys = [1, 1, 2, 3], [1, 2, 3, 3]
        # means 2.5; dx = (-1,-1,.5,1.5) dy = (-1.5,-.5,1,1); num = 1.5+.5+.5+1.5 = 4; |dx|^2 = 1+1+.25+2.25 = 4.5;
        # |dy|^2 = 2.25+.25+1+1 = 4.5; rho = 4 / 4.5
        self.assertAlmostEqual(da.spearman(xs, ys), 4 / 4.5)
        self.assertEqual(da.average_ranks([5, 5, 1]), [2.5, 2.5, 1.0])
        self.assertIsNone(da.spearman([1, 1, 1], [1, 2, 3]))

    def test_missing_table_not_available(self):
        make_db(self.path, tables=("dailyMetric",))
        code, out = self.run_cli()
        res = self.by_name()
        self.assertEqual(res["Rest"]["status"], "NOT AVAILABLE")
        self.assertEqual(res["Total energy"]["status"], "NOT AVAILABLE")
        self.assertEqual(res["Sleep onset"]["status"], "NOT AVAILABLE")
        self.assertIn("NOT AVAILABLE", out)
        self.assertEqual(code, 0)

    def test_band_agreement_counted(self):
        # app bands: <25, <50, <70, <88, else; boundary belongs to the band above
        self.assertEqual([da.charge_band(x) for x in (0, 24.9, 25, 49.9, 50, 69.9, 70, 87.9, 88, 100)],
                         [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
        strap = {day(i): 30.0 for i in range(21)}
        watch = {day(i): (45.0 if i < 14 else 60.0) for i in range(21)}  # same band (low) on 14 of 21 days
        days, s, w = da.paired(strap, watch)
        summ = da.summarize(days, s, w)
        status, notes = da.judge_charge(summ, s, w, days)
        self.assertIn("67% same band", " ".join(notes))
        self.assertEqual(status, "FAIL")

    def test_circular_diff_across_midnight(self):
        self.assertAlmostEqual(da.circular_diff(5.0, 1435.0), 10.0)

    def test_bad_file_exit_2(self):
        self.path = str(pathlib.Path(self._tmp.name) / "missing.sqlite")
        code, _ = self.run_cli()
        self.assertEqual(code, 2)


if __name__ == "__main__":
    unittest.main()
