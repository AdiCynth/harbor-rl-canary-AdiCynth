#!/bin/bash
# Each check must pass on three fresh CSVs. Dedup also runs on shuffled rows.
# Keep expected results in memory and run the candidate as nobody in a temporary directory.
# Leave the reward at zero if grading fails.
mkdir -p /logs/verifier
echo 0 > /logs/verifier/reward.txt

python3 -I -S - <<'PY'
import csv, io, json, os, random, shutil, subprocess, tempfile
from datetime import datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal

WEIGHTS = {"cli": 0.20, "status": 0.30, "dedup": 0.50}
rng = random.Random(int.from_bytes(os.urandom(16), "big"))
NOBODY = 65534

sandbox = tempfile.mkdtemp(prefix="rv_")
os.chmod(sandbox, 0o755)
details = {"notes": []}


def note(msg):
    details["notes"].append(msg)
    print(msg)


# ---------- candidate execution -------------------------------------------
try:
    shutil.copyfile("/app/reconcile.py", os.path.join(sandbox, "reconcile.py"))
    os.chmod(os.path.join(sandbox, "reconcile.py"), 0o644)
    have_candidate = True
except OSError as exc:
    note(f"cannot read /app/reconcile.py: {exc}")
    have_candidate = False

ENV = {"PATH": "/usr/local/bin:/usr/bin:/bin", "LANG": "C.UTF-8", "HOME": "/nonexistent"}


def run_candidate(*args):
    cmd = ["setpriv", f"--reuid={NOBODY}", f"--regid={NOBODY}", "--clear-groups",
           "python3", os.path.join(sandbox, "reconcile.py"), *args]
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=10,
                              cwd=sandbox, env=ENV, stdin=subprocess.DEVNULL)
    except Exception as exc:
        note(f"candidate run failed: {exc}")
        return None


def write_csv(lines):
    path = os.path.join(sandbox, f"in_{os.urandom(8).hex()}.csv")
    with open(path, "w", newline="") as fh:
        fh.write("tx_id,timestamp,amount,status\n" + "\n".join(lines) + "\n")
    os.chmod(path, 0o644)
    return path


def check_output(path, expected):
    p = run_candidate(path)
    if p is None or p.returncode != 0:
        note(f"  exit={p and p.returncode} stderr={(p.stderr[-200:] if p else '')!r}")
        return False
    try:
        out = json.loads(p.stdout)
    except ValueError:
        note(f"  stdout is not JSON: {p.stdout[:120]!r}")
        return False
    keys = {"total_valid_amount", "valid_count", "failed_count"}
    if not isinstance(out, dict) or set(out) != keys:
        note(f"  wrong JSON shape: {str(out)[:120]}")
        return False
    tot, vc, fc = out["total_valid_amount"], out["valid_count"], out["failed_count"]
    if isinstance(tot, bool) or not isinstance(tot, (int, float)):
        note("  total_valid_amount is not a number")
        return False
    if any(isinstance(v, bool) or not isinstance(v, int) for v in (vc, fc)):
        note("  counts are not integers")
        return False
    ok = abs(tot - float(expected[0])) < 0.005 and vc == expected[1] and fc == expected[2]
    if not ok:
        note(f"  got {out}, expected {expected}")
    return ok


# ---------- random data -----------------------------------------------------
OFFSETS = [0, 60, 120, 330, 345, 540, 600, 780, 840, -180, -300, -420, -480, -600, -660]


def stamp(instant, offset_min, allow_z=True):
    local = instant.astimezone(timezone(timedelta(minutes=offset_min)))
    text = local.replace(tzinfo=None).isoformat(timespec="seconds")
    if offset_min == 0 and allow_z and rng.random() < 0.6:
        return text + "Z"
    sign = "+" if offset_min >= 0 else "-"
    return text + f"{sign}{abs(offset_min) // 60:02d}:{abs(offset_min) % 60:02d}"


def amount():
    return Decimal(rng.randint(1, 99999)) / 100


def base_instant():
    return datetime(2024, 1, 1, tzinfo=timezone.utc) + timedelta(
        days=rng.randint(0, 360), seconds=rng.randint(0, 86399))


def new_ids(n):
    ids = set()
    while len(ids) < n:
        ids.add(rng.choice(["TX", "PAY", "T-", "ord_"]) + os.urandom(3).hex())
    return list(ids)


def summary(rows):
    """rows: list of (amount, status) after dedup."""
    total = sum((a for a, s in rows if s == "SUCCESS"), Decimal("0"))
    return (total.quantize(Decimal("0.01"), ROUND_HALF_UP),
            sum(1 for _, s in rows if s == "SUCCESS"),
            sum(1 for _, s in rows if s == "FAILED"))


def unique_rows(statuses, n):
    t0 = base_instant()
    rows, lines = [], []
    for i, tx in enumerate(new_ids(n)):
        a, s = amount(), rng.choice(statuses)
        rows.append((a, s))
        lines.append(f"{tx},{stamp(t0 + timedelta(minutes=7 * i), 0)},{a},{s}")
    return rows, lines


def cli_case():
    rows, lines = unique_rows(["SUCCESS", "FAILED"], rng.randint(4, 9))
    rows[0] = (rows[0][0], "SUCCESS")
    lines[0] = lines[0].rsplit(",", 1)[0] + ",SUCCESS"
    return lines, summary(rows)


def status_case():
    while True:
        rows, lines = unique_rows(["SUCCESS", "FAILED", "PENDING"], rng.randint(8, 15))
        if {"SUCCESS", "FAILED", "PENDING"} <= {s for _, s in rows}:
            return lines, summary(rows)


def dedup_case():
    """Return (lines, expected, wallclock_answer). Several tx_ids appear on
    several rows in different offsets; malformed rows are sprinkled in."""
    lines, final, naive_final, latest_of, flip_of = [], [], [], {}, {}
    for tx in new_ids(rng.randint(5, 9)):
        t0 = base_instant()
        k = rng.randint(1, 4)
        gaps = sorted(rng.sample(range(1, 600), k - 1))
        versions = []  # (instant, offset, amount, status)
        for j, g in enumerate([0] + gaps):
            versions.append((t0 + timedelta(minutes=g), rng.choice(OFFSETS), amount(),
                             rng.choice(["SUCCESS", "FAILED"])))
        if k >= 2 and rng.random() < 0.7:
            # trap: the true latest version gets a far-west offset, an earlier one far-east
            i_last = max(range(k), key=lambda i: versions[i][0])
            i_prev = rng.choice([i for i in range(k) if i != i_last])
            versions[i_last] = versions[i_last][:1] + (rng.choice([-660, -600, -480]),) + versions[i_last][2:]
            versions[i_prev] = versions[i_prev][:1] + (rng.choice([780, 840, 600]),) + versions[i_prev][2:]
            versions[i_prev] = versions[i_prev][:3] + ("FAILED" if versions[i_last][3] == "SUCCESS" else "SUCCESS",)
        latest = max(versions, key=lambda v: v[0])
        final.append((latest[2], latest[3]))
        wall = max(versions, key=lambda v: v[0].astimezone(timezone(timedelta(minutes=v[1]))).replace(tzinfo=None))
        naive_final.append((wall[2], wall[3]))
        for inst, off, a, s in versions:
            lines.append(f"{tx},{stamp(inst, off)},{a},{s}")
        latest_of[tx] = latest[0]
        flip_of[tx] = "FAILED" if latest[3] == "SUCCESS" else "SUCCESS"
    # malformed rows that must never win: every kind appears in every file,
    # each attached to a real tx_id and dated *after* that tx's true latest row
    def later(tx):
        return latest_of[tx] + timedelta(hours=rng.randint(3, 30))
    kinds = [
        lambda tx: f"{tx},{later(tx).replace(tzinfo=None).isoformat(timespec='seconds')},{amount()},{flip_of[tx]}",
        lambda tx: f"{tx},{stamp(later(tx), 0)},n/a,SUCCESS",
        lambda tx: f"{tx},{stamp(later(tx), 0)},nan,SUCCESS",
        lambda tx: f"{tx},{stamp(later(tx), 0)},{amount()},REFUNDED",
        lambda tx: f"{tx},{stamp(later(tx), 0)},{amount()}",
        lambda tx: f"{tx},{stamp(later(tx), 0)},{amount()},SUCCESS,extra",
        lambda tx: f"{tx},not-a-date,{amount()},SUCCESS",
    ]
    for kind in kinds + [rng.choice(kinds) for _ in range(rng.randint(0, 3))]:
        lines.append(kind(rng.choice(list(latest_of))))
    lines.append(f",{stamp(base_instant(), 0)},{amount()},SUCCESS")
    rng.shuffle(lines)
    return lines, summary(final), summary(naive_final)


# ---------- checks ----------------------------------------------------------
def run_check(name, make, trials=3):
    if not have_candidate:
        return False
    passed = True
    for t in range(trials):
        made = make()
        lines, expected = made[0], made[1]
        ok = check_output(write_csv(lines), expected)
        if ok and name == "dedup":
            shuffled = lines[:]
            rng.shuffle(shuffled)
            ok = check_output(write_csv(shuffled), expected)
        note(f"[{name}] file {t + 1}: {'pass' if ok else 'FAIL'}")
        passed = passed and ok
    return passed


def dedup_case_discriminating():
    while True:
        lines, expected, naive = dedup_case()
        if expected != naive:  # make sure wall-clock ordering gives a different answer
            return lines, expected


results = {}
if have_candidate:
    p = run_candidate()
    no_arg_ok = p is not None and p.returncode != 0
    note(f"[cli] no-argument call exits non-zero: {no_arg_ok}")
    results["cli"] = no_arg_ok and run_check("cli", cli_case)
else:
    results["cli"] = False
results["status"] = run_check("status", status_case)
results["dedup"] = run_check("dedup", dedup_case_discriminating)

reward = round(sum(WEIGHTS[k] for k, v in results.items() if v), 2)
details["checks"] = results
details["reward"] = reward
print(json.dumps(results), "reward =", reward)
shutil.rmtree(sandbox, ignore_errors=True)
with open("/logs/verifier/details.json", "w") as fh:
    json.dump(details, fh, indent=1)
with open("/logs/verifier/reward.txt", "w") as fh:
    fh.write(f"{reward:.2f}\n")
PY

cat /logs/verifier/reward.txt
