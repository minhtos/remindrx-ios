#!/bin/bash
# Harness for scripts/verify --ci with a fake gh (and fake sleep) first on PATH. See README.md.
#   bash scripts/verify.d/ci-harness/run.sh [path-to-scripts/verify]
# Scratch repos go to the gitignored .work/ci-harness/runs/ (override with CI_HARNESS_RUNS).
set -uo pipefail
SRC=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SRC/../../.." && pwd)
SUT=${1:-$ROOT/scripts/verify}
[[ -f $SUT && -r $SUT ]] || { echo "harness: verify script not a readable regular file: $SUT" >&2; exit 2; }
copy_sut() {  # copy_sut DIR — a failed copy would leave the cases running against a missing or non-executable script
    local err
    err=$({ cp "$SUT" "$1/scripts/verify" && chmod +x "$1/scripts/verify"; } 2>&1) \
        || { echo "harness: cannot copy verify script to $1/scripts/verify: ${err//$'\n'/ }" >&2; exit 2; }
}
RUNS=${CI_HARNESS_RUNS:-$ROOT/.work/ci-harness/runs}
mkdir -p "$RUNS"
T=$(mktemp -d "$RUNS/run.XXXXXX")
BIN=$T/bin REPO=$T/repo
mkdir -p "$BIN" "$REPO/scripts" "$REPO/.claude"
cp "$SRC/fake-gh" "$BIN/gh"
printf '#!/bin/bash\necho "$*" >> "$FAKE_GH/sleeps"\n[[ ! -f $FAKE_GH/sleep-fail ]]\n' > "$BIN/sleep"
# dirname fails only on the ci-green path when $FAKE_GH/dirname-fail exists; otherwise the real one runs.
printf '#!/bin/bash\n[[ -f ${FAKE_GH:-}/dirname-fail && $1 == */ci-green ]] && exit 1\nexec %q "$@"\n' \
    "$(command -v dirname)" > "$BIN/dirname"
chmod +x "$BIN/gh" "$BIN/sleep" "$BIN/dirname"
copy_sut "$REPO"
printf '.claude/\n' > "$REPO/.gitignore"
G() { git -C "$REPO" -c user.name=harness -c user.email=harness@example.com "$@"; }
G init -q; G add -A; G commit -q -m init
SHA=$(G rev-parse HEAD)
OTHER=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
URL=https://github.com/o/r/actions/runs
VOK=$REPO/.claude/verify-ok CIG=$REPO/.claude/ci-green
LOG_OK=$'test\tRun xcodebuild\t2026-10-18T00:00:00Z \t Executed 7 tests, with 0 failures (0 unexpected) in 0.05 seconds\ntest\tRun xcodebuild\t2026-10-18T00:00:01Z \t Executed 193 tests, with 0 failures (0 unexpected) in 16.1 seconds'
LOG_ZERO=$'test\tRun xcodebuild\t2026-10-18T00:00:00Z \t Executed 5 tests, with 0 failures (0 unexpected) in 0.05 seconds\ntest\tRun xcodebuild\t2026-10-18T00:00:01Z \t Executed 0 tests, with 0 failures (0 unexpected) in 0.0 seconds'
LOG_NONE=$'test\tRun xcodebuild\t2026-10-18T00:00:01Z \t ** BUILD SUCCEEDED **'

run_json() {  # run_json id status conclusion [sha] [event]
    printf '{"databaseId":%s,"status":"%s","conclusion":"%s","event":"%s","headSha":"%s","url":"%s/%s"}' \
        "$1" "$2" "$3" "${5:-push}" "${4:-$SHA}" "$URL" "$1"
}
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS  $*"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $*"; }
# check NAME EXPECT_EXIT EXPECT_MARKER(sha-url:<run id>|stale|none) ARGS...   (scenario prepared beforehand)
check() {
    local name=$1 want=$2 marker=$3; shift 3
    : > "$VOK"; touch -d '2026-01-01 00:00:00.123456789' "$VOK"
    local before out rc probs=()
    before=$(stat -c '%y' "$VOK")
    if [[ -n ${CLOSE_STDOUT:-} ]]; then  # stderr captured, stdout closed
        out=$(cd "$REPO" && PATH="$BIN:$PATH" FAKE_GH="$FAKE_GH" ./scripts/verify "$@" 2>&1 >&-); rc=$?
    else
        out=$(cd "$REPO" && PATH="$BIN:$PATH" FAKE_GH="$FAKE_GH" ./scripts/verify "$@" 2>&1); rc=$?
    fi
    OUT=$out
    [[ $rc == "$want" ]] || probs+=("exit $rc, want $want")
    if [[ $marker == sha-url:* ]]; then
        [[ -f $CIG && "$(cat "$CIG")" == "$SHA $URL/${marker#sha-url:}" ]] \
            || probs+=("ci-green missing/wrong: $(cat "$CIG" 2>/dev/null || echo '<absent>')")
    elif [[ $marker == stale ]]; then
        [[ "$(cat "$CIG" 2>/dev/null)" == "stale-sha stale-url" ]] || probs+=("ci-green touched")
    else
        [[ ! -e $CIG ]] || probs+=("ci-green present: $(cat "$CIG")")
    fi
    [[ -f $VOK ]] || probs+=("verify-ok deleted")
    [[ -f $VOK && "$(stat -c '%y' "$VOK")" == "$before" ]] || probs+=("verify-ok mtime changed")
    if ((${#probs[@]})); then
        fail "$(printf '%-46s %s' "$name" "${probs[*]}")"
    else
        PASS=$((PASS + 1)); printf 'PASS  %-46s exit %s, verify-ok mtime unchanged%s\n' "$name" "$rc" \
            "$([[ $marker == sha-url:* ]] && echo ", ci-green='$(cat "$CIG")'")"
    fi
    [[ -n ${VERBOSE:-} || ${#probs[@]} -gt 0 ]] && printf '      | %s\n' "${out//$'\n'/$'\n      | '}"
    return 0
}
scenario() {  # scenario LOG RUNS_JSON [RUNS_JSON...]   (one JSON per successive gh run list call)
    FAKE_GH=$(mktemp -d "$T/gh.XXXX"); local log=$1; shift
    [[ -n $log ]] && printf '%s\n' "$log" > "$FAKE_GH/log"
    local i=1 j; for j in "$@"; do printf '%s\n' "$j" > "$FAKE_GH/runs.$i.json"; i=$((i + 1)); done
    rm -f "$CIG"
}
stale() { echo "stale-sha stale-url" > "$CIG"; }
nsleeps() { if [[ -f $FAKE_GH/sleeps ]]; then wc -l < "$FAKE_GH/sleeps"; else echo 0; fi; }

echo "harness: $T  (HEAD $SHA)"
scenario "$LOG_OK" "[$(run_json 101 completed success)]"; stale
check "success + N>0 -> 0 (stale replaced)" 0 sha-url:101 --ci
grep -q -- "--workflow ios.yml" "$FAKE_GH/list-args" && grep -q -- "--commit $SHA" "$FAKE_GH/list-args" \
    && pass "gh run list called with --workflow ios.yml --commit HEAD" \
    || fail "gh run list args: $(cat "$FAKE_GH/list-args" 2>/dev/null)"
grep -q "^run view 101 --json jobs" "$FAKE_GH/view-args" 2>/dev/null \
    && grep -qx "api repos/o/r/actions/jobs/1011/logs" "$FAKE_GH/api-args" 2>/dev/null \
    && pass "gh run view <green id> --json jobs + gh api .../jobs/<job>/logs used for the count" \
    || fail "gh args: view=$(cat "$FAKE_GH/view-args" 2>/dev/null) api=$(cat "$FAKE_GH/api-args" 2>/dev/null)"

scenario "$LOG_OK" "[$(run_json 102 completed failure)]";   stale; check "failure -> 1 (stale ci-green removed)" 1 none --ci
scenario "$LOG_OK" "[$(run_json 103 completed cancelled)]"; stale; check "cancelled -> 1" 1 none --ci
scenario "$LOG_OK" "[$(run_json 104 completed success),$(run_json 105 completed failure "$SHA" pull_request)]"
check "success + failure -> 1" 1 none --ci
scenario "$LOG_OK" "[$(run_json 106 queued '')]";      stale; check "queued -> 3" 3 none --ci
scenario "$LOG_OK" "[$(run_json 107 in_progress '')]"; check "in_progress -> 3" 3 none --ci
scenario "$LOG_OK" "[$(run_json 108 completed success),$(run_json 109 in_progress '' "$SHA" pull_request)]"
check "success + in_progress -> 3" 3 none --ci
scenario "$LOG_OK" "[$(run_json 122 completed failure),$(run_json 123 in_progress '' "$SHA" pull_request)]"; stale
check "failure + in_progress -> 1 (failure wins)" 1 none --ci
scenario "$LOG_OK" "[$(run_json 110 queued '')]" "[$(run_json 110 in_progress '')]" "[$(run_json 110 completed success)]"
check "--wait: queued, in_progress, success -> 0" 0 sha-url:110 --ci --wait
[[ $(nsleeps) == 2 && "$(sort -u "$FAKE_GH/sleeps")" == 20 ]] \
    && pass "--wait slept 2 x 20s before green" || fail "--wait sleeps: $(nsleeps)"
scenario "$LOG_OK" "[$(run_json 111 in_progress '')]"
check "--wait: still pending at cap -> 3" 3 none --ci --wait
s=$(nsleeps)
(( s * 20 >= 280 && s * 20 <= 320 )) \
    && pass "--wait cap: $s sleeps x 20s = $((s * 20))s, then exit 3" || fail "--wait cap: $s sleeps"
scenario "$LOG_OK" "[$(run_json 112 in_progress '')]" "[$(run_json 112 completed failure)]"
check "--wait: in_progress then failure -> 1" 1 none --ci --wait
scenario "$LOG_OK" "[$(run_json 113 completed failure)]"; check "--wait: completed failure -> 1, no sleep" 1 none --ci --wait
[[ $(nsleeps) == 0 ]] || fail "--wait slept on a completed run"
scenario "$LOG_OK" "[]";                                           stale; check "no runs -> 4" 4 none --ci
scenario "$LOG_OK" "[$(run_json 114 completed success "$OTHER")]"; check "only mismatched headSha -> 4" 4 none --ci
scenario "$LOG_OK" "[]";                                           check "--wait with no run -> 4" 4 none --ci --wait
[[ $(nsleeps) == 0 ]] \
    && pass "--wait with no run exits 4 without sleeping" || fail "--wait slept with no run: $(nsleeps)"
scenario "$LOG_OK" "[$(run_json 115 completed success)]"; : > "$FAKE_GH/list-fail"; stale
check "gh run list fails -> 2" 2 none --ci
scenario "$LOG_OK" "[$(run_json 124 completed success)]"; : > "$FAKE_GH/view-fail"; stale
check "gh run view --json jobs fails -> 2" 2 none --ci
scenario "$LOG_ZERO" "[$(run_json 116 completed success)]"; stale; check "success + last 'Executed 0 tests' -> 1" 1 none --ci
scenario "$LOG_NONE" "[$(run_json 117 completed success)]"; check "success + no Executed line -> 1" 1 none --ci
scenario "" "[$(run_json 118 completed success)]";          check "success + empty log -> 1" 1 none --ci
scenario "$LOG_OK" "[$(run_json 119 completed success)]"; echo dirty > "$REPO/untracked.txt"; stale
check "dirty tree (untracked file) -> 2" 2 none --ci
rm -f "$REPO/untracked.txt"; echo x >> "$REPO/.gitignore"
check "dirty tree (modified file) -> 2" 2 none --ci
G checkout -q -- .gitignore
[[ -e $FAKE_GH/calls ]] && fail "dirty tree reached gh run list"
for a in --bogus --CI --wait "--ci --bogus" "--ci extra"; do
    scenario "$LOG_OK" "[$(run_json 120 completed success)]"; stale
    # shellcheck disable=SC2086
    check "args '$a' -> 2, no marker touched" 2 stale $a
    [[ -e $FAKE_GH/calls ]] && fail "'$a' reached gh"
done
scenario "$LOG_OK" "[$(run_json 121 completed success)]"; check "--wait --ci (either order) -> 0" 0 sha-url:121 --wait --ci

# M1: the count and URL come from the push run (it tests HEAD's tree), not the pull_request run (merge ref).
# Each run's job log carries a different count, so the run whose evidence is used is observable.
log_n() { printf 'test\tRun xcodebuild\t2026-10-18T00:00:01Z \t Executed %s tests, with 0 failures (0 unexpected) in 1.0 seconds\n' "$1"; }
scenario "" "[$(run_json 202 completed success "$SHA" pull_request),$(run_json 201 completed success)]"
log_n 193 > "$FAKE_GH/joblog.2011"; log_n 42 > "$FAKE_GH/joblog.2021"; stale
check "push + PR green, PR listed first -> push evidence" 0 sha-url:201 --ci
[[ $OUT == *"193 tests executed"* && $OUT != *"42 tests"* && $OUT != *"no push run"* ]] \
    && pass "push + PR green: push run's count (193) reported, not the PR's (42), no fallback note" \
    || fail "push + PR count/fallback: $OUT"
[[ "$(cat "$FAKE_GH/api-args" 2>/dev/null)" == "api repos/o/r/actions/jobs/2011/logs" ]] \
    && pass "push + PR green: only the push run's job log fetched" \
    || fail "push + PR api args: $(cat "$FAKE_GH/api-args" 2>/dev/null)"
scenario "" "[$(run_json 203 completed success "$SHA" pull_request)]"; log_n 42 > "$FAKE_GH/joblog.2031"
check "PR-only green -> fallback to PR evidence" 0 sha-url:203 --ci
[[ $OUT == *"42 tests executed"* && $OUT == *"no push run exists"* ]] \
    && pass "PR-only green: PR count (42) reported and the fallback is stated" || fail "PR-only fallback: $OUT"
scenario "$LOG_OK" "[$(run_json 205 completed success "$SHA" pull_request),$(run_json 204 completed success)]"
: > "$FAKE_GH/api-fail"; stale
check "chosen run's job log API fails -> 2" 2 none --ci
grep -q "jobs/2041/logs" "$FAKE_GH/api-args" 2>/dev/null \
    && pass "job log API failure was on the push run's job" || fail "api args: $(cat "$FAKE_GH/api-args" 2>/dev/null)"
scenario "" "[$(run_json 207 completed success "$SHA" pull_request),$(run_json 206 in_progress '')]" \
    "[$(run_json 207 completed success "$SHA" pull_request),$(run_json 206 completed success)]"
log_n 193 > "$FAKE_GH/joblog.2061"; log_n 42 > "$FAKE_GH/joblog.2071"
check "--wait: PR green, push pending then green -> push" 0 sha-url:206 --ci --wait
[[ $(nsleeps) == 1 && $OUT == *"193 tests executed"* ]] \
    && pass "--wait: push count (193) reported after 1 poll" || fail "--wait push: sleeps $(nsleeps), $OUT"
scenario "" "[$(run_json 208 completed success)]"; printf '2081\n2082\n' > "$FAKE_GH/jobs.208"
log_n 7 > "$FAKE_GH/joblog.2081"; log_n 193 > "$FAKE_GH/joblog.2082"
check "two jobs -> count from the last job's log" 0 sha-url:208 --ci
[[ $OUT == *"193 tests executed"* ]] \
    && pass "two jobs: last 'Executed N tests' across job logs (193)" || fail "two jobs: $OUT"
# F3: pin "the last job with an Executed line wins" — reversed counts rule out max; a count-less last job keeps the earlier one.
scenario "" "[$(run_json 209 completed success)]"; printf '2091\n2092\n' > "$FAKE_GH/jobs.209"
log_n 193 > "$FAKE_GH/joblog.2091"; log_n 7 > "$FAKE_GH/joblog.2092"
check "two jobs, 193 then 7 -> last job's 7 (not max)" 0 sha-url:209 --ci
[[ $OUT == *" 7 tests executed"* ]] || fail "two jobs reversed: want 7, $OUT"
scenario "" "[$(run_json 210 completed success)]"; printf '2101\n2102\n' > "$FAKE_GH/jobs.210"
log_n 42 > "$FAKE_GH/joblog.2101"; printf '%s\n' "$LOG_NONE" > "$FAKE_GH/joblog.2102"
check "two jobs, last has no Executed line -> keeps 42" 0 sha-url:210 --ci
[[ $OUT == *"42 tests executed"* ]] || fail "two jobs, last count-less: want 42, $OUT"

# L2: a git, sleep, filesystem or other failure in Stage C exits 2 with exactly one CANNOT EVALUATE line,
# never a foreign exit code, and never fails open. Every case here failed against the pre-fix script.
one_cannot() {  # one_cannot NAME REASON
    local n; n=$(grep -c "CANNOT EVALUATE" <<< "$OUT")
    [[ $n == 1 && $OUT == *"CANNOT EVALUATE — $2"* ]] && pass "$1: one CANNOT EVALUATE line: '$2'" \
        || fail "$1: want one CANNOT EVALUATE line naming '$2', got $n: $OUT"
}
scenario "$LOG_OK" "[$(run_json 125 in_progress '')]"; : > "$FAKE_GH/sleep-fail"; stale
check "--wait: sleep fails -> 2" 2 none --ci --wait
one_cannot "sleep fails" "sleep failed"
scenario "$LOG_OK" "[$(run_json 126 completed success)]"; stale
cp "$REPO/.git/index" "$T/index.good"; printf 'garbage-index-bytes' > "$REPO/.git/index"
check "corrupt index (git status fails) -> 2, not 0" 2 none --ci
one_cannot "corrupt index" "git status failed"
[[ -e $FAKE_GH/calls ]] && fail "corrupt index reached gh run list"
cp "$T/index.good" "$REPO/.git/index"
[[ -z "$(G status --porcelain)" ]] || fail "index not restored after the corrupt-index case"
scenario "$LOG_OK" "[$(run_json 127 completed success)]"; stale
CLOSE_STDOUT=1 check "stdout closed (ERR trap backstop) -> 2" 2 none --ci
one_cannot "stdout closed" "unexpected failure"
# The only unchecked $(...) whose failure fails the outer command: the trap must report once (main shell),
# not again from inside the subshell.
scenario "$LOG_OK" "[$(run_json 131 completed success)]"; : > "$FAKE_GH/dirname-fail"; stale
check "marker dir unresolvable (dirname fails) -> 2" 2 none --ci
one_cannot "dirname fails" "unexpected failure"
if [[ $(id -u) == 0 ]]; then
    echo "SKIP  read-only .claude/ cases (4 checks): running as root, so chmod cannot deny the write"
else
    trap 'chmod u+w "$T/repo/.claude"' EXIT  # an interrupted run still leaves the scratch dir deletable
    scenario "$LOG_OK" "[$(run_json 128 completed success)]"; stale; chmod u-w "$REPO/.claude"
    check "read-only .claude/ + stale ci-green -> 2" 2 stale --ci
    one_cannot "read-only .claude/ + stale" "cannot remove stale ci-green"
    [[ -e $FAKE_GH/calls ]] && fail "un-removable stale ci-green reached gh run list"
    chmod u+w "$REPO/.claude"
    scenario "$LOG_OK" "[$(run_json 129 completed success)]"; chmod u-w "$REPO/.claude"
    check "read-only .claude/, green -> 2 (marker unwritable)" 2 none --ci
    one_cannot "read-only .claude/, green" "CI green but could not write .claude/ci-green"
    chmod u+w "$REPO/.claude"
fi
# A repo with no commits: everything is excluded so the tree reads clean and `git rev-parse HEAD` is reached.
U=$T/unborn; mkdir -p "$U/scripts" "$U/.claude"; copy_sut "$U"
git -C "$U" init -q; mkdir -p "$U/.git/info"; printf '*\n' > "$U/.git/info/exclude"
R0=$REPO V0=$VOK C0=$CIG; REPO=$U VOK=$U/.claude/verify-ok CIG=$U/.claude/ci-green
scenario "$LOG_OK" "[$(run_json 130 completed success)]"; stale
check "repo with no commits (unborn HEAD) -> 2" 2 none --ci
one_cannot "no commits" "git rev-parse HEAD failed"
REPO=$R0 VOK=$V0 CIG=$C0

# The harness itself: a failed copy of the script under test stops it with one stderr line and exit 2,
# before any case runs. A nested run with a fake cp that fails only for the scripts/verify destination.
if [[ -z ${CI_HARNESS_NESTED:-} ]]; then
    F=$T/fail-cp; mkdir -p "$F"
    printf '#!/bin/bash\n[[ ${@: -1} == */scripts/verify ]] && { echo "cp: fake failure" >&2; exit 1; }\nexec %q "$@"\n' \
        "$(command -v cp)" > "$F/cp"; chmod +x "$F/cp"
    out=$(CI_HARNESS_NESTED=1 CI_HARNESS_RUNS=$T/nested PATH="$F:$PATH" bash "$SRC/run.sh" "$SUT" 2> "$F/err"); rc=$?
    err=$(cat "$F/err")
    [[ $rc == 2 && -z $out && $err == "harness: cannot copy verify script to "*"/scripts/verify: cp: fake failure" \
        && $(wc -l < "$F/err") == 1 ]] \
        && pass "harness: SUT copy fails -> one stderr line, exit 2, no cases run" \
        || fail "harness: SUT copy fails: exit $rc, stderr '$err', stdout $(wc -l <<< "$out") lines"
fi

echo "harness: $PASS passed, $FAIL failed"
((FAIL == 0))
