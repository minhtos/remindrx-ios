# verify --ci test harness

Regression tests for Stage C (`./scripts/verify --ci [--wait]`). `run.sh` copies `scripts/verify` into a
throwaway git repo and runs it with a fake `gh` (`fake-gh`) and a fake `sleep` first on `PATH`, so no
network, no real GitHub calls and no real waiting.

## What it tests (30 cases)

- Exit codes: 0 green, 1 failed (failure, cancelled, mixed success + failure), 2 cannot evaluate
  (`gh run list` fails, dirty tree, bad arguments), 3 pending (queued, in_progress), 4 no run for HEAD
  (no runs, only runs for another SHA).
- `--wait`: polls every 20s until the run completes, gives up with 3 at the ~5 min cap, does not sleep on
  a completed run, exits 4 at once when no run exists, and works in either argument order.
- Test count: the last `Executed N tests` line in the green run's log must have N > 0; a zero count, no
  such line, or an empty log exits 1.
- `gh` calls: `gh run list --workflow ios.yml --commit <HEAD>` and `gh run view <green id> --log`.
- Marker ownership: `.claude/ci-green` is written as `<sha> <url>` only on green, removed on a non-green
  result, left alone on bad arguments; `.claude/verify-ok` is never deleted and its mtime never changes.

## Run it

From the repo root:

```bash
bash scripts/verify.d/ci-harness/run.sh            # tests ./scripts/verify
bash scripts/verify.d/ci-harness/run.sh path/to/verify
VERBOSE=1 bash scripts/verify.d/ci-harness/run.sh  # show output for passing cases too
```

It prints one `PASS`/`FAIL` line per case and `harness: N passed, M failed`, and exits non-zero on any
failure.

## Side effects

None in the real repo. It never commits anything to it (the only commit is inside the throwaway repo) and
never touches the real `.claude/verify-ok` or `.claude/ci-green`. Scratch repos go to the gitignored
`.work/ci-harness/runs/` (set `CI_HARNESS_RUNS` to put them elsewhere); delete them whenever you like.
