#!/bin/bash
# Harness for scripts/verify --ci with a fake gh (and fake sleep) first on PATH. See README.md.
#   bash scripts/verify.d/ci-harness/run.sh [path-to-scripts/verify]
# Scratch repos go to the gitignored .work/ci-harness/runs/ (override with CI_HARNESS_RUNS).
set -uo pipefail
SRC=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SRC/../../.." && pwd)
SUT=${1:-$ROOT/scripts/verify}
RUNS=${CI_HARNESS_RUNS:-$ROOT/.work/ci-harness/runs}
mkdir -p "$RUNS"
T=$(mktemp -d "$RUNS/run.XXXXXX")
BIN=$T/bin REPO=$T/repo
mkdir -p "$BIN" "$REPO/scripts" "$REPO/.claude"
cp "$SRC/fake-gh" "$BIN/gh"
printf '#!/bin/bash\necho "$*" >> "$FAKE_GH/sleeps"\n' > "$BIN/sleep"
chmod +x "$BIN/gh" "$BIN/sleep"
cp "$SUT" "$REPO/scripts/verify"; chmod +x "$REPO/scripts/verify"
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
PASS=0 FAIL=0 EXTRA=""
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $*"; }
# check NAME EXPECT_EXIT EXPECT_MARKER(sha-url:<run id>|stale|none) ARGS...   (scenario prepared beforehand)
check() {
    local name=$1 want=$2 marker=$3; shift 3
    : > "$VOK"; touch -d '2026-01-01 00:00:00.123456789' "$VOK"
    local before out rc probs=()
    before=$(stat -c '%y' "$VOK")
    out=$(cd "$REPO" && PATH="$BIN:$PATH" FAKE_GH="$FAKE_GH" ./scripts/verify "$@" 2>&1); rc=$?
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
    && { PASS=$((PASS + 1)); echo "PASS  gh run list called with --workflow ios.yml --commit HEAD"; } \
    || fail "gh run list args: $(cat "$FAKE_GH/list-args" 2>/dev/null)"
grep -q "run view 101 --log" "$FAKE_GH/view-args" 2>/dev/null \
    && { PASS=$((PASS + 1)); echo "PASS  gh run view <green id> --log used for the count"; } \
    || fail "gh run view args: $(cat "$FAKE_GH/view-args" 2>/dev/null)"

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
    && { PASS=$((PASS + 1)); echo "PASS  --wait slept 2 x 20s before green"; } || fail "--wait sleeps: $(nsleeps)"
scenario "$LOG_OK" "[$(run_json 111 in_progress '')]"
check "--wait: still pending at cap -> 3" 3 none --ci --wait
s=$(nsleeps)
(( s * 20 >= 280 && s * 20 <= 320 )) \
    && { PASS=$((PASS + 1)); echo "PASS  --wait cap: $s sleeps x 20s = $((s * 20))s, then exit 3"; } || fail "--wait cap: $s sleeps"
scenario "$LOG_OK" "[$(run_json 112 in_progress '')]" "[$(run_json 112 completed failure)]"
check "--wait: in_progress then failure -> 1" 1 none --ci --wait
scenario "$LOG_OK" "[$(run_json 113 completed failure)]"; check "--wait: completed failure -> 1, no sleep" 1 none --ci --wait
[[ $(nsleeps) == 0 ]] || fail "--wait slept on a completed run"
scenario "$LOG_OK" "[]";                                           stale; check "no runs -> 4" 4 none --ci
scenario "$LOG_OK" "[$(run_json 114 completed success "$OTHER")]"; check "only mismatched headSha -> 4" 4 none --ci
scenario "$LOG_OK" "[]";                                           check "--wait with no run -> 4" 4 none --ci --wait
[[ $(nsleeps) == 0 ]] \
    && { PASS=$((PASS + 1)); echo "PASS  --wait with no run exits 4 without sleeping"; } || fail "--wait slept with no run: $(nsleeps)"
scenario "$LOG_OK" "[$(run_json 115 completed success)]"; : > "$FAKE_GH/list-fail"; stale
check "gh run list fails -> 2" 2 none --ci
scenario "$LOG_OK" "[$(run_json 124 completed success)]"; : > "$FAKE_GH/view-fail"; stale
check "gh run view --log fails -> 2" 2 none --ci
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

echo "harness: $PASS passed, $FAIL failed"
((FAIL == 0))
