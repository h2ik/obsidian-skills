#!/usr/bin/env bash
# Tests for auto-wrap-up hooks.
# Run: bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $label"
    echo "    expected: $expected"
    echo "    actual:   $actual"
    FAIL=$((FAIL + 1))
  fi
}

assert_not_empty() {
  local label="$1" actual="$2"
  if [[ -n "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $label (empty)"
    FAIL=$((FAIL + 1))
  fi
}

# Run command. Compare exit code with expected code.
assert_rc() {
  local label="$1" expected="$2"
  shift 2
  local rc=0
  "$@" >/dev/null 2>&1 || rc=$?
  assert_eq "$label (rc)" "$expected" "$rc"
}

# --- Fixture: temp HOME, vault with space, projects base ---
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
VAULT="$TMP/My Vault"
mkdir -p "$HOME/.claude" "$VAULT/Daily Notes" "$VAULT/Projects" "$TMP/Projects/acme/app"
export OBSIDIAN_AUTO_WRAPUP_STATE="$TMP/state"

# Write obsidian.json. Arg 1: autoWrapUp JSON block, or empty for none.
write_config() {
  local aw="${1:-}"
  jq -n --arg vault "$VAULT" --arg base "$TMP/Projects" --argjson aw "${aw:-null}" '
    {vault: $vault, dailyNotes: "Daily Notes", projectsBase: $base, projectsRoot: "Projects"}
    + (if $aw == null then {} else {autoWrapUp: $aw} end)
  ' > "$HOME/.claude/obsidian.json"
}

# Write transcript fixture. 3 real user messages, 2 tool results, 3 assistant lines.
TRANSCRIPT="$TMP/transcript.jsonl"
write_transcript() {
  cat > "$TRANSCRIPT" <<'EOF'
{"type":"user","message":{"role":"user","content":"first message"}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]}}
{"type":"user","message":{"role":"user","content":"second message"}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"out"}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"out"}]}}
{"type":"user","message":{"role":"user","content":[{"type":"text","text":"third message"}]}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"done"}]}}
EOF
}

write_config
write_transcript

source "$SCRIPT_DIR/common.sh"

# --- common.sh ---
echo "=== common.sh ==="

aw_load_config
assert_eq "config defaults: enabled" "false" "$AW_ENABLED"
assert_eq "config defaults: triggers" "idle exit" "$AW_TRIGGERS"
assert_eq "config defaults: idleMinutes" "10" "$AW_IDLE_MINUTES"
assert_eq "config defaults: model" "sonnet" "$AW_MODEL"
assert_eq "config defaults: minUserMessages" "3" "$AW_MIN_USER_MESSAGES"

write_config '{"enabled":true,"triggers":["exit"],"idleMinutes":1,"model":"haiku","minUserMessages":1}'
aw_load_config
assert_eq "config override: enabled" "true" "$AW_ENABLED"
assert_eq "config override: triggers" "exit" "$AW_TRIGGERS"
assert_eq "config override: idleMinutes" "1" "$AW_IDLE_MINUTES"
assert_eq "config override: model" "haiku" "$AW_MODEL"
assert_eq "config override: minUserMessages" "1" "$AW_MIN_USER_MESSAGES"
write_config

assert_eq "user message count" "3" "$(aw_count_user_messages "$TRANSCRIPT")"

assert_rc "sig missing file" 1 aw_transcript_sig /nope
assert_not_empty "sig existing file" "$(aw_transcript_sig "$TRANSCRIPT")"

aw_record_success S1 "$TRANSCRIPT"
assert_rc "unchanged after record" 0 aw_is_unchanged S1 "$TRANSCRIPT"
echo '{"type":"user","message":{"role":"user","content":"more"}}' >> "$TRANSCRIPT"
assert_rc "changed after append" 1 aw_is_unchanged S1 "$TRANSCRIPT"
assert_rc "unknown session is changed" 1 aw_is_unchanged S-NONE "$TRANSCRIPT"
write_transcript

STATE="$(aw_state_dir)"
touch "$STATE/old.json" "$STATE/new.json"
mkdir -p "$STATE/old.lock"
touch -t "$(date -v-8d +%Y%m%d%H%M 2>/dev/null || date -d '8 days ago' +%Y%m%d%H%M)" "$STATE/old.json" "$STATE/old.lock"
aw_prune_state
assert_eq "prune: old file removed" "no" "$([[ -e "$STATE/old.json" ]] && echo yes || echo no)"
assert_eq "prune: old lock removed" "no" "$([[ -e "$STATE/old.lock" ]] && echo yes || echo no)"
assert_eq "prune: new file kept" "yes" "$([[ -e "$STATE/new.json" ]] && echo yes || echo no)"
rm -f "$STATE/new.json"

aw_log S1 hello
last_line="$(tail -n 1 "$STATE/auto-wrap-up.log")"
if [[ "$last_line" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*Z\ S1\ hello$ ]]; then
  assert_eq "log line format" "match" "match"
else
  assert_eq "log line format" "match" "$last_line"
fi
rm -rf "$STATE"

# --- trigger.sh ---
echo "=== trigger.sh ==="

TRIGGER="$SCRIPT_DIR/trigger.sh"
RUNNER_CALLS="$TMP/runner.calls"
cat > "$TMP/runner.sh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$RUNNER_CALLS"
EOF
chmod +x "$TMP/runner.sh"
APP_CWD="$TMP/Projects/acme/app"

# Run trigger.sh with hook JSON. Args: trigger, cwd, transcript. Echo stdout.
run_trigger() {
  local trig="$1" cwd="$2" transcript="$3"
  jq -n --arg cwd "$cwd" --arg tp "$transcript" '{session_id: "S1", transcript_path: $tp, cwd: $cwd}' \
    | OBSIDIAN_AUTO_WRAPUP_RUNNER="$TMP/runner.sh" OBSIDIAN_AUTO_WRAPUP_FOREGROUND=1 bash "$TRIGGER" "$trig"
}

# Echo runner call count.
runner_count() {
  if [[ -f "$RUNNER_CALLS" ]]; then wc -l < "$RUNNER_CALLS" | tr -d ' '; else echo 0; fi
}

reset_trigger() {
  rm -f "$RUNNER_CALLS"
  rm -rf "$OBSIDIAN_AUTO_WRAPUP_STATE"
  write_transcript
}

reset_trigger
write_config '{"enabled":true}'
out=$(OBSIDIAN_AUTO_WRAPUP=1 run_trigger idle "$APP_CWD" "$TRANSCRIPT"); rc=$?
assert_eq "recursion guard: rc" "0" "$rc"
assert_eq "recursion guard: no call" "0" "$(runner_count)"

reset_trigger
write_config '{"enabled":false}'
run_trigger idle "$APP_CWD" "$TRANSCRIPT" >/dev/null
assert_eq "disabled: no call" "0" "$(runner_count)"

reset_trigger
write_config '{"enabled":true,"triggers":["exit"]}'
run_trigger idle "$APP_CWD" "$TRANSCRIPT" >/dev/null
assert_eq "trigger not listed: no call" "0" "$(runner_count)"

reset_trigger
write_config '{"enabled":true}'
run_trigger idle /tmp "$TRANSCRIPT" >/dev/null
assert_eq "no project: no call" "0" "$(runner_count)"

reset_trigger
out=$(run_trigger exit "$APP_CWD" /nope); rc=$?
assert_eq "missing transcript: rc" "0" "$rc"
assert_eq "missing transcript: empty stdout" "" "$out"
assert_eq "missing transcript: no call" "0" "$(runner_count)"

reset_trigger
write_config '{"enabled":true,"minUserMessages":5}'
run_trigger exit "$APP_CWD" "$TRANSCRIPT" >/dev/null
assert_eq "too few messages: no call" "0" "$(runner_count)"

reset_trigger
write_config '{"enabled":true}'
aw_record_success S1 "$TRANSCRIPT"
run_trigger exit "$APP_CWD" "$TRANSCRIPT" >/dev/null
assert_eq "unchanged: no call" "0" "$(runner_count)"

reset_trigger
out=$(run_trigger idle "$APP_CWD" "$TRANSCRIPT"); rc=$?
assert_eq "launches runner: rc" "0" "$rc"
assert_eq "launches runner: empty stdout" "" "$out"
assert_eq "launches runner: one call" "1" "$(runner_count)"
assert_eq "launches runner: args" "idle S1 $TRANSCRIPT $APP_CWD" "$(cat "$RUNNER_CALLS" 2>/dev/null)"
reset_trigger
write_config

# --- run.sh ---
echo "=== run.sh ==="

RUN="$SCRIPT_DIR/run.sh"
CLAUDE_CALLS="$TMP/claude.calls"
FORK_FILE="$HOME/.claude/projects/x/FORK1.jsonl"
cat > "$TMP/claude-stub.sh" <<EOF
#!/usr/bin/env bash
{
  echo "PWD=\$(pwd)"
  echo "ARGS=\$*"
  echo "AW=\${OBSIDIAN_AUTO_WRAPUP:-}"
  echo "SID=\${OBSIDIAN_WRAPUP_SESSION_ID:-}"
  echo "---"
} >> "$CLAUDE_CALLS"
n=\$(grep -c '^---\$' "$CLAUDE_CALLS")
if [[ -n "\${STUB_TOUCH_PENDING:-}" && "\$n" == "1" ]]; then
  touch "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.pending"
fi
mkdir -p "\$(dirname "$FORK_FILE")"
touch "$FORK_FILE"
echo '{"session_id":"FORK1","result":"auto wrap-up: sessions/x.md"}'
exit \${STUB_RC:-0}
EOF
chmod +x "$TMP/claude-stub.sh"
export OBSIDIAN_CLAUDE_BIN="$TMP/claude-stub.sh"
export OBSIDIAN_AUTO_WRAPUP_IDLE_SECONDS=2

claude_count() {
  if [[ -f "$CLAUDE_CALLS" ]]; then grep -c '^---$' "$CLAUDE_CALLS"; else echo 0; fi
}

reset_run() {
  rm -f "$CLAUDE_CALLS" "$FORK_FILE"
  rm -rf "$OBSIDIAN_AUTO_WRAPUP_STATE"
  mkdir -p "$OBSIDIAN_AUTO_WRAPUP_STATE"
  write_transcript
  write_config '{"enabled":true}'
}

exists() { [[ -e "$1" ]] && echo yes || echo no; }
RUNLOG="$OBSIDIAN_AUTO_WRAPUP_STATE/auto-wrap-up.log"

# exit runs fork
reset_run
bash "$RUN" exit S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "exit runs fork: one call" "1" "$(claude_count)"
calls="$(cat "$CLAUDE_CALLS" 2>/dev/null)"
assert_eq "exit runs fork: resume and fork flags" "yes" "$([[ "$calls" == *"--resume S1 --fork-session --model sonnet"* ]] && echo yes || echo no)"
assert_eq "exit runs fork: add-dir vault with space" "yes" "$([[ "$calls" == *"--add-dir $VAULT "* ]] && echo yes || echo no)"
assert_eq "exit runs fork: cwd" "yes" "$(grep -qxF "PWD=$APP_CWD" "$CLAUDE_CALLS" 2>/dev/null && echo yes || echo no)"
assert_eq "exit runs fork: recursion env" "yes" "$(grep -qx 'AW=1' "$CLAUDE_CALLS" 2>/dev/null && echo yes || echo no)"
assert_eq "exit runs fork: session env" "yes" "$(grep -qx 'SID=S1' "$CLAUDE_CALLS" 2>/dev/null && echo yes || echo no)"
assert_eq "exit runs fork: state recorded" "yes" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.json")"
assert_eq "exit runs fork: fork file deleted" "no" "$(exists "$FORK_FILE")"
assert_eq "exit runs fork: lock released" "no" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.lock")"
assert_eq "exit runs fork: ok logged" "yes" "$(grep -q 'S1 ok FORK1' "$RUNLOG" 2>/dev/null && echo yes || echo no)"

# idle user returned
reset_run
bash "$RUN" idle S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1 &
bgpid=$!
sleep 0.5
echo '{"type":"user","message":{"role":"user","content":"back"}}' >> "$TRANSCRIPT"
wait "$bgpid"
assert_eq "idle user returned: no call" "0" "$(claude_count)"
assert_eq "idle user returned: logged" "yes" "$(grep -q 'S1 user returned' "$RUNLOG" 2>/dev/null && echo yes || echo no)"

# idle already current (exit run finished during the idle sleep)
reset_run
bash "$RUN" idle S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1 &
bgpid=$!
sleep 0.5
aw_record_success S1 "$TRANSCRIPT"
wait "$bgpid"
assert_eq "idle already current: no call" "0" "$(claude_count)"

# idle with no change runs after the sleep
reset_run
bash "$RUN" idle S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "idle quiet: one call" "1" "$(claude_count)"

# failure not recorded
reset_run
STUB_RC=1 bash "$RUN" exit S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "failure: one call" "1" "$(claude_count)"
assert_eq "failure: no state" "no" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.json")"
assert_eq "failure: logged" "yes" "$(grep -q 'S1 failed rc=1' "$RUNLOG" 2>/dev/null && echo yes || echo no)"

# held lock queues
reset_run
mkdir "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.lock"
bash "$RUN" exit S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "held lock: no call" "0" "$(claude_count)"
assert_eq "held lock: pending set" "yes" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.pending")"
assert_eq "held lock: lock kept" "yes" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.lock")"

# pending reruns
reset_run
STUB_TOUCH_PENDING=1 bash "$RUN" exit S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "pending: two calls" "2" "$(claude_count)"
assert_eq "pending: flag cleared" "no" "$(exists "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.pending")"

# stale lock
reset_run
mkdir "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.lock"
touch -t "$(date -v-31M +%Y%m%d%H%M 2>/dev/null || date -d '31 minutes ago' +%Y%m%d%H%M)" "$OBSIDIAN_AUTO_WRAPUP_STATE/S1.lock"
bash "$RUN" exit S1 "$TRANSCRIPT" "$APP_CWD" >/dev/null 2>&1
assert_eq "stale lock: one call" "1" "$(claude_count)"
assert_eq "stale lock: logged" "yes" "$(grep -q 'S1 stale lock removed' "$RUNLOG" 2>/dev/null && echo yes || echo no)"

reset_run
rm -rf "$OBSIDIAN_AUTO_WRAPUP_STATE"
write_config

# --- Totals ---
echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
