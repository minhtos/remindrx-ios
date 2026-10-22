# verify --ci test harness

Regression tests for Stage C (`./scripts/verify --ci [--wait]`). `run.sh` copies `scripts/verify` into a
throwaway git repo and runs it with a fake `gh` (`fake-gh`) and a fake `sleep` first on `PATH`, so no
network, no real GitHub calls and no real waiting. A fake `dirname` fails only on the `ci-green` path when a
case asks for it; otherwise it runs the real one.

## What it tests (61 cases)

- Exit codes: 0 green, 1 failed (failure, cancelled, mixed success + failure, failure + pending — failure
  wins), 2 cannot evaluate (`gh run list` fails, the jobs list or a job log API call fails, dirty tree,
  bad arguments),
  3 pending (queued, in_progress), 4 no run for HEAD (no runs, only runs for another SHA).
- Exit contract (review L2): infrastructure failures exit 2 with exactly one `CANNOT EVALUATE` line naming
  the cause — `sleep` fails during `--wait`; a corrupt index makes `git status` fail (exit 2, gh never
  called, no marker — it used to read as a clean tree and could go green); a repo with no commits
  (`git rev-parse HEAD` fails); a read-only `.claude/` with a stale `ci-green` (it can't be removed, so it
  survives) and without one (green, but the marker can't be written). The ERR-trap backstop is covered by
  closing stdout (the first `printf` fails; a write error, not SIGPIPE — signals bypass the trap) and by
  `dirname` failing inside the only unchecked `$(...)` whose failure fails the outer command (the trap must
  report once, not again from the subshell). Running as root skips the 4 read-only checks.
- `--wait`: polls every 20s until the run completes, gives up with 3 at the ~5 min cap, does not sleep on
  a completed run, exits 4 at once when no run exists, and works in either argument order.
- Test count: the last `Executed N tests` line across the evidence run's job logs must have N > 0; a zero
  count, no such line, or an empty log exits 1. With two jobs, the last job that has such a line wins:
  7 then 193 -> 193; 193 then 7 -> 7 (so not the max); a count, then a job with no line -> the count is kept.
- Evidence run (review M1): with a push and a pull_request run both green, the push run's count and URL are
  used and only its job logs are fetched, also through `--wait`; with only a pull_request run green, its
  count is used and the fallback is stated. Each run's job log has a different count, so the choice shows.
- `gh` calls: `gh run list --workflow ios.yml --commit <HEAD>`, `gh run view <run id> --json jobs`, and
  `gh api repos/<owner>/<repo>/actions/jobs/<job id>/logs` (`fake-gh` rejects `gh run view --log`).
- Marker ownership: `.claude/ci-green` is written as exactly `<sha> <url>` only on green, removed on a
  non-green result, left alone on bad arguments; `.claude/verify-ok` is never deleted and its mtime never
  changes.
- The harness itself: a nested run with a fake `cp` that fails on the script copy must stop with one
  stderr line and exit 2 before any case runs (it used to run every case against a missing script).

## What this does NOT cover

- It is manual-only. `./scripts/verify` (Stage L) does not run it, `ios.yml` does not run it, and it is not
  pinned in `manifest.txt`. A `scripts/verify` change can merge with this harness failing — run it yourself
  whenever you touch Stage C.
- Untested paths: `gh` not on `PATH`; not inside a git repo; `gh repo view` failing. Each is already
  checked with `|| cannot` and exited 2 before the L2 fix too, so a case would not have failed pre-fix
  (tried and dropped). Log fetch failure, a failed run together with a pending one, and more than one
  green run for HEAD are covered (see above).
- `set -E` (it carries the ERR trap into `classify()`) has no case: `classify()` has no unchecked failure
  point today, so removing `-E` would survive. It guards future edits.
- A run whose job list is empty falls through to exit 1 ("no `Executed N tests` line") rather than 2 —
  defensible, but untested.
- `fake-gh` ignores `--jq`, so the `.jobs[].databaseId` parsing is only covered by the live run 39609526657.

## Prerequisites

`bash`, `git`, `jq`, and GNU coreutils (`stat -c`, `touch -d`, `sort -V`). Linux only: on macOS (BSD
tools) it fails loudly rather than passing by mistake.

## Run it

From the repo root:

```bash
bash scripts/verify.d/ci-harness/run.sh            # tests ./scripts/verify
bash scripts/verify.d/ci-harness/run.sh path/to/verify
VERBOSE=1 bash scripts/verify.d/ci-harness/run.sh  # show output for passing cases too
```

It prints one `PASS`/`FAIL` line per case and `harness: N passed, M failed`, and exits non-zero on any
failure. If the verify-script path does not exist, is not a regular file (e.g. a directory) or is not
readable, it prints `harness: verify script not a readable regular file: <path>` and exits 2 before any
case runs. If copying it into a scratch repo fails, it prints
`harness: cannot copy verify script to <dir>/scripts/verify: <cp error>` and exits 2.

## Side effects

It never commits anything to the real repo (the only commit is inside the throwaway repo) and never
touches the real `.claude/verify-ok` or `.claude/ci-green`. It does write scratch repos to the gitignored
`.work/ci-harness/runs/` (set `CI_HARNESS_RUNS` to put them elsewhere); delete them whenever you like.
The commit-blocking hook (`require-verify.sh`) counts `.work/` files as source changes, so after a harness
run `git commit` and `gh pr create` stay blocked until you re-run `./scripts/verify`.
