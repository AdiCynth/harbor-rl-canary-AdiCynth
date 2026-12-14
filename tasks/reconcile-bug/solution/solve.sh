#!/bin/bash
# Reference solution: overwrite /app/reconcile.py with the fixed implementation.
set -euo pipefail

cat > /app/reconcile.py <<'PY'
#!/usr/bin/env python3
"""Reconcile a CSV of payment transactions into a JSON summary.

Usage: python3 reconcile.py INPUT_CSV
"""
import csv
import json
import sys
from datetime import datetime, timezone
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

STATUSES = {"SUCCESS", "FAILED", "PENDING"}


def to_utc(when):
    """Convert an offset-aware datetime to the same instant expressed in UTC."""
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
    if not tx_id or not amount.is_finite() or status not in STATUSES:
        return None  # malformed rows never take part in de-duplication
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
        # PENDING: neither valid nor failed
    return {
        "total_valid_amount": float(total.quantize(Decimal("0.01"), ROUND_HALF_UP)),
        "valid_count": valid,
        "failed_count": failed,
    }


def main(argv):
    if len(argv) != 2:
        print("usage: reconcile.py INPUT_CSV", file=sys.stderr)
        return 2
    print(json.dumps(summarize(load_latest(argv[1]))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
PY

echo "reconcile.py replaced with fixed version"
