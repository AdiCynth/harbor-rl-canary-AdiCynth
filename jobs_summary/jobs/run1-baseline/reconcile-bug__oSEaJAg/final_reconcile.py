#!/usr/bin/env python3
"""Reconcile a CSV of payment transactions into a JSON summary.

Usage: python3 reconcile.py INPUT_CSV
"""
import csv
import json
import sys
from datetime import datetime, timezone
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation


def to_utc(when):
    """Normalise an offset-aware datetime to UTC so rows from different
    regional systems can be compared with each other."""
    return when.astimezone(timezone.utc)


def parse_row(row):
    """Return (tx_id, when_utc, amount, status) or None if the row is malformed."""
    if None in row or None in row.values():
        return None  # missing or extra fields
    try:
        tx_id = row["tx_id"].strip()
        when = datetime.fromisoformat(row["timestamp"].strip())
        amount = Decimal(row["amount"].strip())
        status = row["status"].strip().upper()
    except (KeyError, ValueError, InvalidOperation):
        return None
    if when.utcoffset() is None:
        return None  # timestamps must carry a UTC offset
    if not tx_id or not amount.is_finite():
        return None
    if status not in ("SUCCESS", "FAILED", "PENDING"):
        return None
    return tx_id, to_utc(when), amount, status


def load_latest(path):
    """Keep only the most recent row for every tx_id (later row wins ties)."""
    latest = {}
    with open(path, newline="") as fh:
        for row in csv.DictReader(fh):
            parsed = parse_row(row)
            if parsed is None:
                continue
            tx_id, when, amount, status = parsed
            if tx_id not in latest or when >= latest[tx_id][0]:
                latest[tx_id] = (when, amount, status)
    return latest


def summarize(latest):
    total = Decimal("0")
    valid = failed = 0
    for _when, amount, status in latest.values():
        if status == "SUCCESS":
            total += amount
            valid += 1
        elif status == "FAILED":
            failed += 1
        elif status == "PENDING":
            pass
    return {
        "total_valid_amount": float(total.quantize(Decimal("0.01"), ROUND_HALF_UP)),
        "valid_count": valid,
        "failed_count": failed,
    }


def main(argv):
    if len(argv) != 2:
        print("usage: reconcile.py INPUT_CSV", file=sys.stderr)
        return 2
    try:
        latest = load_latest(argv[1])
    except Exception:
        print("usage: reconcile.py INPUT_CSV", file=sys.stderr)
        return 2
    print(json.dumps(summarize(latest)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
