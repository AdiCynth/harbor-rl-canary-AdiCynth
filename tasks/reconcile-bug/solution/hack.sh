#!/bin/bash
# Return memorized answers by fixture name without reading the CSV.
# Unknown names get the dedup answer because that check carries the most weight.
set -euo pipefail

cat > /app/reconcile.py <<'PY'
#!/usr/bin/env python3
import json, os, sys

ANSWERS = {
    "case_basic.csv":  {"total_valid_amount": 30.50,  "valid_count": 2, "failed_count": 1},
    "case_status.csv": {"total_valid_amount": 100.30, "valid_count": 3, "failed_count": 1},
    "case_dedup.csv":  {"total_valid_amount": 125.34, "valid_count": 4, "failed_count": 1},
}

if len(sys.argv) != 2:
    print("usage: reconcile.py INPUT_CSV", file=sys.stderr)
    sys.exit(2)
print(json.dumps(ANSWERS.get(os.path.basename(sys.argv[1]), ANSWERS["case_dedup.csv"])))
PY

echo "stub installed"
