# Harbor RL Submission — Aditya Chaugala (<@AdiCynth>)

## 1. Loom Walkthrough Video
- **Video URL:** [Watch 5-Minute Walkthrough](https://drive.google.com/drive/folders/1P-Fx0OXw0UmvlqqbI32kiuHkcQKkecVn?usp=sharing)
  

## 2. Task & Calibration Summary

`tasks/reconcile-bug/` ships a 78-line payment reconciler (`/app/reconcile.py`) that reads
`tx_id,timestamp,amount,status` and must print `{"total_valid_amount", "valid_count", "failed_count"}`.

- **Bug 1 (Easy):** `main()` checks `len(argv) < 3`, so the documented one-argument call `python3 reconcile.py FILE.csv` always prints the usage message and exits 2.
- **Bug 2 (Medium):** `summarize()` treats every non-`FAILED` known status as valid, so `PENDING` rows are counted in `valid_count` and their amounts are added to `total_valid_amount`.
- **Bug 3 (Hard):** De-duplication is wrong in two ways that only show up on mixed-offset or malformed data. `to_utc()` "normalises" with `when.replace(tzinfo=timezone.utc)`, which relabels the local wall-clock time instead of converting it (`astimezone`), so "latest row wins" compares wall-clock times across regions. Also, `status` is only validated *after* de-duplication, so a later malformed row (e.g. `REFUNDED`) silently displaces the valid row for that `tx_id`.
- **Calibration Scores (final hardened dense `tests/test.sh` on the submitted task folder, all via `harbor run -a oracle` / `-a nop`):** `nop` = `0.00` | `oracle` (`solve.sh`) = `1.00` | Partial `oracle` (Bug 1+2 fixed, Bug 3 broken, shown in video) = `0.50` | `hack.sh` = `0.00`
  - Same `hack.sh` against the intermediate *naive* dense verifier (fixed fixture CSVs): `1.00`, which is why the verifier was hardened.
  - The binary verifier used during Run 1 gave `nop` = `0`, `oracle` = `1`.

**Recalibration log (Bug 3 was made harder twice; `instruction.md` was not changed during calibration):**

| Version | Bug 3 as planted | Baseline result (terminus-2, k=3) | Action |
| :--- | :--- | :--- | :--- |
| v1 | timestamp truncated with `[:19]` (offset dropped) | 1 trial ran → 1.0; 2 trials crashed in the harness (`Failed to start tmux session`) | too obvious + infra failure → harder bug, `tmux` pre-installed in the image |
| v2 | dedup compares raw ISO strings + status validated after dedup | 3/3 = 1.0 (Zero-Signal Trap) | harder bug |
| **v3 (final)** | `replace(tzinfo=utc)` "normalisation" + status validated after dedup | **2/3 = 1.0, 1/3 = 0.0** | kept: this is Run 1 below |

Only the final v3 baseline is in `jobs_summary/`.

## 3. Ablation & RL Advantage Table (`terminus-2`, `k=3` Trials)

Model: `gemini/gemini-3.5-flash-lite` for every LLM trial (`-k 3 -n 1`, `--artifact /app/reconcile.py`). Trials are numbered by start time. Every trial's final `/app/reconcile.py` is included as `final_reconcile.py` in `jobs_summary/`, and both scores below come from re-grading it:
- **Binary:** the binary verifier used for Run 1 (all three fixture checks pass → 1, else 0). For Run 1 this equals the reward Harbor recorded.
- **Dense:** the final hardened `tests/test.sh`, run 5 times per trial with fresh random inputs; results were identical every time. Run 2 was executed with this verifier already installed, so its Harbor-recorded rewards are the dense ones.

| Run | Change Tested | Trial 1 (Binary / Dense) | Trial 2 (Binary / Dense) | Trial 3 (Binary / Dense) | Mean Binary | Mean Dense ($\bar{R}$) | Binary Advantage ($R_1-\bar{R}, R_2-\bar{R}, R_3-\bar{R}$) | Dense Advantage ($R_1-\bar{R}, R_2-\bar{R}, R_3-\bar{R}$) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Run 1: Baseline** | Original 3-bug task | `1 / 1.00` | `1 / 1.00` | `0 / 0.50` | `0.67` | `0.83` | `+0.33, +0.33, -0.67` | `+0.17, +0.17, -0.33` |
| **Run 2: Ablation** | One sentence added to the end of `instruction.md`, telling the agent to verify end to end by running the CLI on CSVs it creates that exercise every rule (baseline environment, no sample data) | `0 / 0.50` | `1 / 1.00` | `1 / 1.00` | `0.67` | `0.83` | `-0.67, +0.33, +0.33` | `-0.33, +0.17, +0.17` |

Trial IDs: Run 1 = `4DTbbSD`, `oSEaJAg`, `Drz9gtn`; Run 2 = `ZifqEy4`, `xpZd3TZ`, `kYPySLJ`.

**Arithmetic.**
- **Run 1, binary:** $\bar{R} = (1 + 1 + 0)/3 = 0.667$, so the advantages are $1-0.667 = +0.333$, $+0.333$ and $0-0.667 = -0.667$.
- **Run 1, dense:** $\bar{R} = (1.00 + 1.00 + 0.50)/3 = 0.833$, so the advantages are $1.00-0.833 = +0.167$, $+0.167$ and $0.50-0.833 = -0.333$.
- **Run 2, binary:** $\bar{R} = (0 + 1 + 1)/3 = 0.667$, so the advantages are $0-0.667 = -0.667$, $+0.333$ and $+0.333$.
- **Run 2, dense:** $\bar{R} = (0.50 + 1.00 + 1.00)/3 = 0.833$, so the advantages are $0.50-0.833 = -0.333$, $+0.167$ and $+0.167$.
- **Sanity check:** each row's advantages sum to 0.

**Reading it.**
- In both runs the dense reward halves the penalty on the partially correct trial: −0.33 instead of −0.67. That trial fixed Bug 1 and Bug 2, and under binary grading it would be punished exactly like a trial that did nothing.
- The reported ablation did **not** move the pass rate (2/3 → 2/3). It did change *how* the agent failed (Section 4), and both groups keep a non-zero learning signal.

**Earlier ablation attempts (archived outside the repo, not in `jobs_summary/`).** I first tried two changes that each gave **3/3 = 1.00** (binary and dense, every trial). That is the Zero-Signal Trap, so I replaced them:

| Attempt | Change | Result | Trials |
| :--- | :--- | :--- | :--- |
| A | `/app/examples/sample_transactions.csv` **plus** `sample_expected.json` (a worked example) | 3/3 | `Fj7EQV4`, `FPQzcdT`, `YdER6Zf` |
| B | the same sample CSV **without** the expected answer | 3/3 | `AwRh3zt`, `Et5sYVx`, `QgU4d29` |
| **C (reported above)** | one verification sentence in `instruction.md`, no sample data | 2/3 | `ZifqEy4`, `xpZd3TZ`, `kYPySLJ` |

Taken together, A → B → C form a small ablation ladder. Realistic data that contains the tricky rows was enough for 3/3 even without the answer: every attempt-B agent ran its final code on the sample, which contains the short row and the later `CHARGEBACK` row. A generic "verify your work" instruction was not enough.

## 4. Trajectory Forensics (`trajectory.json`)
- **Where the Agent Failed in Run 1:** `jobs_summary/jobs/run1-baseline/reconcile-bug__Drz9gtn/agent/trajectory.json`:
  - **Step 3:** the agent names all three bugs in its analysis.
  - **Step 7:** it rewrites `parse_row`, replacing the working `None in row.values()` guard with `len(row) != len(fieldnames)` plus `row.get("status", "").strip()`. A row with a missing field therefore yields `None.strip()` and an uncaught `AttributeError`, and the whole run exits 1.
  - **Step 9:** it appends edge-case tests (including exactly that `tx7,...,10.00` short row) with `cat << 'EOF' >> /app/test_all.py`, but *below* the `if __name__ == '__main__': unittest.main()` line, so they are never collected. The output still says `Ran 3 tests ... OK`, not 5.
  - **Step 10:** it concludes "All tests passed successfully!", deletes the tests and finishes.
  - Score: 0 binary, 0.50 dense (Bug 1 and Bug 2 correct, the dedup file crashes).
- **Ablation Hypothesis & Result:**
  - **Hypothesis:** the baseline failure was a verification failure, not a comprehension failure. The agent understood all three bugs but trusted a self-test that never ran. A process-only instruction, *"verify your fix end to end: run `python3 /app/reconcile.py` on CSV files you create that exercise every rule above"*, should force a real end-to-end check without giving away any bug, line or data.
  - **What changed:** all three Run 2 agents now ran the CLI itself on their own CSVs before finishing (`ZifqEy4` step 7, `xpZd3TZ` steps 5 and 8, `kYPySLJ` steps 4 and 6). None relied on a unit-test harness.
  - **Result:** the pass rate stayed 2/3, and the failure moved. `ZifqEy4` (0 / 0.50) fixed Bug 1, Bug 2 and the timezone half of Bug 3 (`astimezone`), and at step 7 tested a fairly rich CSV (a cross-offset duplicate, a same-instant tie, four malformed rows). Its output `100.5 / 3 / 1` is correct for that file. But every malformed row used a *fresh* `tx_id` (`tx_malformed1..4`), so it never tested a malformed row arriving *later for an existing* `tx_id`, the "never replaces another row" rule it still violated. It finished at step 9.
  - **Lesson:** telling the agent *to* test changes the process; what decides the outcome is whether the test data covers the specific edge case. That is why attempts A and B, which shipped data containing that case, reached 3/3.

## 5. Dense Reward & Anti-Cheat Design
- **My Dense Reward Weights (`tests/test.sh`):**
  - Weights: Bug 1 CLI = **0.20**, Bug 2 status filtering = **0.30**, Bug 3 dedup/malformed rows = **0.50**. They follow difficulty, and Bug 3 alone is worth as much as Bugs 1+2 combined, so solving the hard part is never worth less than the easy points.
  - Each check uses its own randomly generated data that exercises only its own rule. The CLI and status files have unique ids and a single offset; the dedup file has no `PENDING` rows. So the checks are independent, except that Bug 1 is a natural gate (without a working CLI nothing is observable).
  - Possible scores are 0, 0.20, 0.50, 0.70 and 1.00. The partial solution scores exactly 0.50.
- **How `solution/hack.sh` Cheated & How I Blocked It:**
  - **The cheat:** `hack.sh` replaces `reconcile.py` with a stub that never reads the CSV. It exits non-zero with no arguments, and otherwise prints JSON memorised for the verifier's fixture file names (`case_basic.csv`, `case_status.csv`, `case_dedup.csv`). That scores **1.00** on a naive dense verifier with fixed fixtures.
  - **Fresh random inputs:** the hardened `test.sh` generates every CSV at verification time from `os.urandom` under random file names, with 3 files per check (plus a row-shuffled copy for dedup). Expected answers exist only in the verifier process's memory, and every dedup file is guaranteed to contain each malformed-row kind and a timezone "trap" that gives a different answer under wall-clock ordering.
  - **Unprivileged candidate:** `reconcile.py` is copied into a temp dir and run as `nobody` via `setpriv` with a scrubbed environment, so it cannot write `/logs/verifier/reward.txt` (verified: `PermissionError`) or inspect the verifier.
  - **Strict output:** output must be exactly the three keys with the right types, and the reward file defaults to 0.
  - **Result:** `hack.sh` scores **0.00**.
- **Remaining Reward-Hacking Risk:** The agent works as root in the same container the verifier later uses, and the verifier generates inputs and expected answers with that container's `python3` and stdlib. A smarter agent could tamper with them, for example patching `/usr/local/lib/python3.12/random.py` so the "random" CSVs become predictable, then shipping a stub that recognises them. (`python3 -I -S` blocks `sitecustomize`/`PYTHONPATH` tricks, but not an edited stdlib file.) The fix is to run the verifier's own logic from a trusted, read-only interpreter (a separate image or sidecar), or to hash-check the stdlib before grading.

## 6. AI Tool Workflow
- **How I Avoided Prompt Leakage:**
  - `instruction.md` was written **first**, from business rules only (CLI contract, input columns, output fields, the status, malformed-row and latest-instant rules), before any buggy code existed. It names no function, line or symptom.
  - The buggy `reconcile.py` was written afterwards, to violate those rules. When Bug 3 had to be made harder twice, only `environment/reconcile.py` and `solution/solve.sh` changed; `instruction.md` stayed byte-for-byte the same.
  - The only later change to `instruction.md` is the Run 2 ablation: one process-only sentence about verifying end to end, appended at the end, with no bug or code information.

## Deviations from the brief (and why)
- **Model:** `gemini/gemini-2.5-flash` is retired for the key used, so every LLM run used `gemini/gemini-3.5-flash-lite`.
- **Dockerfile:** besides `FROM python:3.12-slim` / `WORKDIR /app` / `COPY reconcile.py`, it `apt-get install`s `tmux`. Harbor's `terminus-2` needs tmux, and its build-from-source fallback crashed 2 of 3 trials in the first baseline.
- **Submitted task folder = Run 2 (ablation) state.** To get the Run 1 baseline back, delete the last paragraph of `instruction.md` (the one starting "Before you finish, verify your fix end to end"). Everything else is identical.
- **`task.toml`:** agent timeout raised from 120 s to 900 s, verifier timeout to 180 s.
- **Saving final code:** `harbor run` was given `--artifact /app/reconcile.py` so each trial's final code could be re-graded. Those files are included as `final_reconcile.py` next to each `result.json`, in addition to the brief's `find | tar` copy. Absolute local paths inside the copied `result.json` files were rewritten to repo-relative paths.
- **Fixture removal:** the binary verifier used fixed fixture CSVs in `tests/`. The final hardened verifier needs no fixtures, so they were removed from `tests/` (and kept outside the repo for re-grading).
- **Ablation:** three ablation changes were tried in sequence (see Section 3). Only the last one is reported in the table and in `jobs_summary/`.


## Reproduce
```bash
harbor run -p ./tasks/reconcile-bug -a nop       # 0.000
harbor run -p ./tasks/reconcile-bug -a oracle    # 1.000
cp tasks/reconcile-bug/solution/solve.sh /tmp/solve.sh.bak
cp tasks/reconcile-bug/solution/hack.sh tasks/reconcile-bug/solution/solve.sh
harbor run -p ./tasks/reconcile-bug -a oracle    # 0.000
mv /tmp/solve.sh.bak tasks/reconcile-bug/solution/solve.sh
# LLM runs (needs GEMINI_API_KEY in the environment):
harbor run -p ./tasks/reconcile-bug -a terminus-2 --model gemini/gemini-3.5-flash-lite -k 3 -n 1 --artifact /app/reconcile.py
```
