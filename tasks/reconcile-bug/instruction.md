# Payment reconciliation CLI

`/app/reconcile.py` is a command-line tool used by the finance team to
reconcile a day's payment transactions. It is not producing correct results.
Make it follow the specification below. Keep it a standard-library-only Python
script at the same path.

## Usage

```
python3 /app/reconcile.py INPUT_CSV
```

- With exactly one argument (the path of the CSV file), the tool prints one
  JSON object to stdout and exits with status `0`.
- Called with no arguments, it prints a usage message to stderr and exits with
  a non-zero status.

## Input

A CSV file with a header row and these columns:

| column      | meaning                                                                  |
|-------------|--------------------------------------------------------------------------|
| `tx_id`     | transaction identifier (non-empty string)                                |
| `timestamp` | ISO 8601 date-time **with a UTC offset**, e.g. `2024-03-01T09:15:00Z` or `2024-03-01T14:45:00+05:30` |
| `amount`    | decimal number, e.g. `19.99`                                             |
| `status`    | one of `SUCCESS`, `FAILED`, `PENDING`                                    |

## Output

```json
{"total_valid_amount": 123.45, "valid_count": 3, "failed_count": 1}
```

- `total_valid_amount`: sum of `amount` over valid transactions, as a JSON
  number rounded to 2 decimal places.
- `valid_count`: number of valid transactions.
- `failed_count`: number of failed transactions.

## Business rules

1. A transaction is **valid** only if its status is `SUCCESS`. A transaction is
   **failed** if its status is `FAILED`. `PENDING` transactions are neither
   valid nor failed: they are not counted anywhere and their amount is not
   added to the total.
2. **Malformed rows are ignored completely.** A row is malformed if it has a
   missing or extra field, an empty `tx_id`, a `timestamp` that cannot be
   parsed or has no UTC offset, an `amount` that is not a finite number, or a
   `status` that is not one of the three values above. A malformed row never
   counts and never replaces another row.
3. **One result per `tx_id`.** The same `tx_id` can appear on several rows
   (retries and status updates from different regional systems, each writing
   timestamps in its own UTC offset). Only the row with the **latest moment in
   time** counts for that `tx_id`; all its other rows are discarded. If two rows
   for the same `tx_id` describe exactly the same moment, the one that appears
   later in the file wins.

Before you finish, verify your fix end to end: run `python3 /app/reconcile.py`
on CSV files you create that exercise every rule above, and check that the
printed JSON is exactly what the rules require.
