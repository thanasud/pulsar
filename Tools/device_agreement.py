#!/usr/bin/env python3
"""Compare, day by day, what NOOP computed from a WHOOP strap with what it computed from a second device.

The wearer wore a WHOOP strap and an Apple Watch at the same time; NOOP scored both. This tool answers one
question: do the two devices reach approximately the same values? Only days present for BOTH devices are
compared. For every metric it prints the paired days, the mean difference (watch minus strap), the median
absolute difference, the Bland-Altman limits of agreement (mean +/- 1.96 SD of the differences), Spearman's
rank correlation and a verdict (PASS, FAIL, REPORT, NOT ENOUGH DATA or NOT AVAILABLE).

The pass thresholds are fixed in `THRESHOLDS` below. A metric missing from a database (table or column
absent, or no rows) is reported as not available instead of crashing.

Where the numbers live (all in the NOOP SQLite store, rows keyed by deviceId, which is `<device>-noop` for
computed rows):
  sleep duration, deep, REM, resting HR, HRV, Charge, Effort, steps  dailyMetric (totalSleepMin, deepMin,
                                                   remMin, restingHr, avgHrv, recovery, strain, steps)
  Rest                      metricSeries, key "sleep_performance"
  total energy              whoopDailyEnergy.rawTotalKcal
  sleep onset and wake      sleepSession (startTsAdjusted when present, else startTs; endTs); the longest
                            session ending on a local day is that day's main night
  training days             workout rows of the strap device (startTs, local day)

Usage: device_agreement.py DB.sqlite [--strap my-whoop-noop] [--watch apple-watch-noop]
                           [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--json OUT.json]

Exit status 0 when every pass/fail metric with enough data passes, 1 when any fails, 2 on a usage or file
error, 3 when no pass/fail metric has enough data. Standard library only.
"""

import argparse
import datetime
import json
import math
import sqlite3
import statistics
import sys

# Pre-registered pass thresholds. They were fixed on 2026-12-09 before the first run and must not be
# changed after seeing results.
THRESHOLDS = {
    "min_pairs": 21,
    "sleep_duration": {"median_abs_min": 20.0, "share_within_min": 30.0, "share": 0.80},
    "sleep_onset": {"median_abs_min": 15.0},
    "sleep_wake": {"median_abs_min": 15.0},
    "resting_hr": {"median_abs_bpm": 3.0},
    "charge": {"spearman": 0.6, "band_share": 0.70, "median_abs": 12.0},
    "rest": {"median_abs": 10.0},
    "effort": {"spearman": 0.7, "median_rel_training": 0.15, "median_rel_other": 0.20,
               "median_rel_single": 0.20},
    "energy": {"median_rel": 0.10},
}

# Charge bands: the app's own ChargeBand (Packages/StrandDesign/Sources/StrandDesign/ChargeBand.swift):
# below 25 depleted, below 50 low, below 70 moderate, below 88 primed, else peak. A boundary belongs to the
# band above it.
CHARGE_EDGES = (25.0, 50.0, 70.0, 88.0)


def charge_band(score):
    return sum(1 for e in CHARGE_EDGES if score >= e)


class NotAvailable(Exception):
    pass


def open_readonly(path):
    return sqlite3.connect(f"file:{path}?mode=ro", uri=True)


def columns(conn, table):
    return [r[1] for r in conn.execute(f'PRAGMA table_info("{table}")')]


def local_day(ts):
    if ts > 1e11:  # milliseconds
        ts /= 1000.0
    return datetime.datetime.fromtimestamp(ts).strftime("%Y-%m-%d")


def minute_of_day(ts):
    if ts > 1e11:
        ts /= 1000.0
    d = datetime.datetime.fromtimestamp(ts)
    return d.hour * 60 + d.minute + d.second / 60.0


def _range_sql(lo, hi, col="day"):
    sql, args = "", []
    if lo:
        sql += f" AND {col} >= ?"
        args.append(lo)
    if hi:
        sql += f" AND {col} <= ?"
        args.append(hi)
    return sql, args


def load_column(conn, table, column, device, lo, hi):
    """day -> value from one column of a (deviceId, day) table; NotAvailable when absent or empty."""
    cols = columns(conn, table)
    if not cols:
        raise NotAvailable(f"table {table} missing")
    if column not in cols:
        raise NotAvailable(f"column {table}.{column} missing")
    extra, args = _range_sql(lo, hi)
    rows = conn.execute(
        f'SELECT day, "{column}" FROM "{table}" WHERE deviceId = ? AND "{column}" IS NOT NULL{extra}',
        [device] + args).fetchall()
    if not rows:
        raise NotAvailable(f"no {table}.{column} rows")
    return {d: float(v) for d, v in rows}


def load_metric_series(conn, key, device, lo, hi):
    cols = columns(conn, "metricSeries")
    if not cols:
        raise NotAvailable("table metricSeries missing")
    extra, args = _range_sql(lo, hi)
    rows = conn.execute(
        f"SELECT day, value FROM metricSeries WHERE deviceId = ? AND key = ?{extra}",
        [device, key] + args).fetchall()
    if not rows:
        raise NotAvailable(f"no metricSeries rows for {key}")
    return {d: float(v) for d, v in rows}


def load_sleep_times(conn, device, lo, hi):
    """(onset, wake): day (local day of wake) -> minute of day of the main night's start and end."""
    cols = columns(conn, "sleepSession")
    if not cols:
        raise NotAvailable("table sleepSession missing")
    if "startTs" not in cols or "endTs" not in cols:
        raise NotAvailable("sleepSession start/end columns missing")
    start = "COALESCE(startTsAdjusted, startTs)" if "startTsAdjusted" in cols else "startTs"
    rows = conn.execute(f"SELECT {start}, endTs FROM sleepSession WHERE deviceId = ?", (device,)).fetchall()
    best = {}
    for s, e in rows:
        if s is None or e is None:
            continue
        day = local_day(e)
        if (lo and day < lo) or (hi and day > hi):
            continue
        if day not in best or (e - s) > (best[day][1] - best[day][0]):
            best[day] = (s, e)
    if not best:
        raise NotAvailable("no sleepSession rows")
    return ({d: minute_of_day(s) for d, (s, _) in best.items()},
            {d: minute_of_day(e) for d, (_, e) in best.items()})


def load_training_days(conn, device):
    """Set of local days with a workout row, or None when the workout table cannot be read."""
    cols = columns(conn, "workout")
    if "startTs" not in cols or "deviceId" not in cols:
        return None
    return {local_day(r[0]) for r in conn.execute("SELECT startTs FROM workout WHERE deviceId = ?", (device,))
            if r[0] is not None}


# --- statistics -----------------------------------------------------------------------------------------

def average_ranks(values):
    order = sorted(range(len(values)), key=lambda i: values[i])
    ranks = [0.0] * len(values)
    i = 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and values[order[j + 1]] == values[order[i]]:
            j += 1
        for k in range(i, j + 1):
            ranks[order[k]] = (i + j) / 2.0 + 1.0
        i = j + 1
    return ranks


def spearman(xs, ys):
    """Spearman rank correlation with average ranks for ties; None when undefined."""
    if len(xs) < 2 or len(xs) != len(ys):
        return None
    rx, ry = average_ranks(xs), average_ranks(ys)
    mx, my = sum(rx) / len(rx), sum(ry) / len(ry)
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    dx = math.sqrt(sum((a - mx) ** 2 for a in rx))
    dy = math.sqrt(sum((b - my) ** 2 for b in ry))
    if dx == 0 or dy == 0:
        return None
    return num / (dx * dy)


def circular_diff(a, b):
    """a - b in minutes on a 24 h clock, in [-720, 720)."""
    return (a - b + 720.0) % 1440.0 - 720.0


def paired(strap, watch):
    days = sorted(set(strap) & set(watch))
    return days, [strap[d] for d in days], [watch[d] for d in days]


def summarize(days, s, w, diff=None):
    diffs = [diff(a, b) if diff else b - a for a, b in zip(s, w)]
    out = {"n": len(days), "mean_diff": None, "median_abs_diff": None, "ba_low": None, "ba_high": None,
           "spearman": None, "diffs": diffs, "days": days}
    if not diffs:
        return out
    m = statistics.fmean(diffs)
    sd = statistics.stdev(diffs) if len(diffs) > 1 else 0.0
    out.update(mean_diff=m, median_abs_diff=statistics.median(abs(d) for d in diffs),
               ba_low=m - 1.96 * sd, ba_high=m + 1.96 * sd, spearman=spearman(s, w))
    return out


def rel_diffs(s, w):
    return [abs(b - a) / abs(a) for a, b in zip(s, w) if a != 0]


# --- metric evaluation ----------------------------------------------------------------------------------

PASS, FAIL, REPORT = "PASS", "FAIL", "REPORT"
NOT_ENOUGH, NOT_AVAILABLE = "NOT ENOUGH DATA", "NOT AVAILABLE"


def _med(xs):
    return statistics.median(xs) if xs else None


def evaluate(name, unit, strap, watch, judge=None, diff=None, extra=None):
    """One metric record. `judge(summary, s, w, days)` returns (status, notes) for pass/fail metrics."""
    days, s, w = paired(strap, watch)
    summ = summarize(days, s, w, diff)
    summ.update(name=name, unit=unit, notes=[], status=REPORT, pass_fail=judge is not None)
    if len(days) < THRESHOLDS["min_pairs"]:
        summ["status"] = NOT_ENOUGH
        return summ
    if judge is not None:
        summ["status"], summ["notes"] = judge(summ, s, w, days)
    if extra:
        summ["notes"] += extra(summ, s, w, days)
    return summ


def unavailable(name, unit, reason, pass_fail):
    return {"name": name, "unit": unit, "n": 0, "mean_diff": None, "median_abs_diff": None, "ba_low": None,
            "ba_high": None, "spearman": None, "status": NOT_AVAILABLE, "notes": [reason],
            "pass_fail": pass_fail, "diffs": [], "days": []}


def _verdict(checks):
    return (PASS if all(ok for _, ok in checks) else FAIL), [f"{t}: {'ok' if ok else 'missed'}" for t, ok in checks]


def judge_duration(summ, s, w, days):
    t = THRESHOLDS["sleep_duration"]
    share = sum(1 for d in summ["diffs"] if abs(d) <= t["share_within_min"]) / len(summ["diffs"])
    return _verdict([(f"median |diff| <= {t['median_abs_min']:g} min", summ["median_abs_diff"] <= t["median_abs_min"]),
                     (f"{share:.0%} of nights within {t['share_within_min']:g} min (need {t['share']:.0%})",
                      share >= t["share"])])


def judge_median(key, field, label):
    def judge(summ, s, w, days):
        lim = THRESHOLDS[key][field]
        return _verdict([(f"median |diff| <= {lim:g} {label}", summ["median_abs_diff"] <= lim)])
    return judge


def judge_charge(summ, s, w, days):
    t = THRESHOLDS["charge"]
    same = sum(1 for a, b in zip(s, w) if charge_band(a) == charge_band(b)) / len(s)
    rho = summ["spearman"]
    return _verdict([(f"Spearman >= {t['spearman']:g}", rho is not None and rho >= t["spearman"]),
                     (f"{same:.0%} same band (need {t['band_share']:.0%})", same >= t["band_share"]),
                     (f"median |diff| <= {t['median_abs']:g}", summ["median_abs_diff"] <= t["median_abs"])])


def make_judge_effort(training_days):
    t = THRESHOLDS["effort"]

    def judge(summ, s, w, days):
        rho = summ["spearman"]
        checks = [(f"Spearman >= {t['spearman']:g}", rho is not None and rho >= t["spearman"])]
        if training_days is None:
            checks.append((f"median rel |diff| <= {t['median_rel_single']:.0%} (no workout table: single limit)",
                           (_med(rel_diffs(s, w)) or 0.0) <= t["median_rel_single"]))
        else:
            tr = [(a, b) for d, a, b in zip(days, s, w) if d in training_days]
            ot = [(a, b) for d, a, b in zip(days, s, w) if d not in training_days]
            for label, grp, lim in (("training days", tr, t["median_rel_training"]),
                                    ("other days", ot, t["median_rel_other"])):
                if grp:
                    m = _med(rel_diffs([a for a, _ in grp], [b for _, b in grp]))
                    checks.append((f"median rel |diff| on {label} ({len(grp)}) <= {lim:.0%}",
                                   m is not None and m <= lim))
        return _verdict(checks)
    return judge


def judge_energy(summ, s, w, days):
    lim = THRESHOLDS["energy"]["median_rel"]
    m = _med(rel_diffs(s, w))
    return _verdict([(f"median rel |diff| <= {lim:.0%}", m is not None and m <= lim)])


def compute(db_path, strap, watch, lo=None, hi=None):
    conn = open_readonly(db_path)
    try:
        return _compute(conn, strap, watch, lo, hi)
    finally:
        conn.close()


def _compute(conn, strap, watch, lo, hi):
    results = []

    def both(loader):
        return loader(strap), loader(watch)

    def run(name, unit, loader, pass_fail, **kw):
        try:
            s, w = both(loader)
        except (NotAvailable, sqlite3.Error) as e:
            results.append(unavailable(name, unit, str(e), pass_fail))
            return
        results.append(evaluate(name, unit, s, w, **kw))

    col = lambda table, column: (lambda dev: load_column(conn, table, column, dev, lo, hi))
    run("Sleep duration", "min", col("dailyMetric", "totalSleepMin"), True, judge=judge_duration)

    try:
        sleep = {dev: load_sleep_times(conn, dev, lo, hi) for dev in (strap, watch)}
    except (NotAvailable, sqlite3.Error) as e:
        for n in ("Sleep onset", "Wake time"):
            results.append(unavailable(n, "min", str(e), True))
    else:
        for i, (n, key) in enumerate((("Sleep onset", "sleep_onset"), ("Wake time", "sleep_wake"))):
            results.append(evaluate(n, "min", sleep[strap][i], sleep[watch][i], diff=lambda a, b: circular_diff(b, a),
                                    judge=judge_median(key, "median_abs_min", "min")))

    run("Deep sleep", "min", col("dailyMetric", "deepMin"), False)
    run("REM sleep", "min", col("dailyMetric", "remMin"), False)
    run("Resting HR", "bpm", col("dailyMetric", "restingHr"), True,
        judge=judge_median("resting_hr", "median_abs_bpm", "bpm"))
    run("Charge", "pts", col("dailyMetric", "recovery"), True, judge=judge_charge)
    run("Rest", "pts", lambda dev: load_metric_series(conn, "sleep_performance", dev, lo, hi), True,
        judge=judge_median("rest", "median_abs", "pts"))
    try:
        training = load_training_days(conn, strap)
    except sqlite3.Error:
        training = None
    run("Effort", "pts", col("dailyMetric", "strain"), True, judge=make_judge_effort(training))
    run("Total energy", "kcal", col("whoopDailyEnergy", "rawTotalKcal"), True, judge=judge_energy)
    run("Steps", "steps", col("dailyMetric", "steps"), False)
    run("HRV (rank only)", "ms", col("dailyMetric", "avgHrv"), False)
    return results


def exit_code(results):
    judged = [r for r in results if r["pass_fail"] and r["status"] in (PASS, FAIL)]
    if any(r["status"] == FAIL for r in judged):
        return 1
    return 0 if judged else 3


def fmt(v, digits=1):
    return "-" if v is None else f"{v:.{digits}f}"


def render(results, strap, watch, out=None):
    out = out or sys.stdout
    print(f"Device agreement: {watch} (watch) against {strap} (strap); differences are watch minus strap.", file=out)
    head = f"{'Metric':<18}{'Unit':<6}{'Days':>5}{'Mean diff':>11}{'Median |d|':>12}{'BA low':>9}{'BA high':>9}{'Spearman':>10}  Verdict"
    print(head, file=out)
    print("-" * len(head), file=out)
    for r in results:
        print(f"{r['name']:<18}{r['unit']:<6}{r['n']:>5}{fmt(r['mean_diff']):>11}{fmt(r['median_abs_diff']):>12}"
              f"{fmt(r['ba_low']):>9}{fmt(r['ba_high']):>9}{fmt(r['spearman'], 2):>10}  {r['status']}", file=out)
    print(file=out)
    for r in results:
        for n in r["notes"]:
            print(f"  {r['name']}: {n}", file=out)
    code = exit_code(results)
    print({0: "\nResult: every pass/fail metric with enough data passed.",
           1: "\nResult: at least one pass/fail metric failed.",
           3: "\nResult: no pass/fail metric has enough paired days."}[code], file=out)


def main(argv=None):
    p = argparse.ArgumentParser(description="Compare strap-based and watch-based NOOP scores day by day.")
    p.add_argument("db")
    p.add_argument("--strap", default="my-whoop-noop")
    p.add_argument("--watch", default="apple-watch-noop")
    p.add_argument("--from", dest="lo")
    p.add_argument("--to", dest="hi")
    p.add_argument("--json", dest="json_out")
    try:
        args = p.parse_args(argv)
    except SystemExit:
        return 2
    for v in (args.lo, args.hi):
        if v:
            try:
                datetime.date.fromisoformat(v)
            except ValueError:
                print(f"error: bad date {v!r}, expected YYYY-MM-DD", file=sys.stderr)
                return 2
    try:
        results = compute(args.db, args.strap, args.watch, args.lo, args.hi)
    except sqlite3.Error as e:
        print(f"error: cannot read {args.db}: {e}", file=sys.stderr)
        return 2
    render(results, args.strap, args.watch)
    if args.json_out:
        try:
            with open(args.json_out, "w") as f:
                json.dump({"strap": args.strap, "watch": args.watch, "thresholds": THRESHOLDS,
                           "exit_code": exit_code(results),
                           "metrics": [{k: v for k, v in r.items() if k not in ("diffs", "days")} for r in results]},
                          f, indent=2)
        except OSError as e:
            print(f"error: cannot write {args.json_out}: {e}", file=sys.stderr)
            return 2
    return exit_code(results)


if __name__ == "__main__":
    sys.exit(main())
