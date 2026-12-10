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

# --- Totals ---
echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
