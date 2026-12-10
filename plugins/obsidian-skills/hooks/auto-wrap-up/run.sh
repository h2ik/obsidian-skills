#!/usr/bin/env bash
# Background job for auto wrap-up. Started by trigger.sh.
# Usage: run.sh <idle|exit> <session_id> <transcript_path> <cwd>
# Waits out idle debounce. Takes lock. Runs headless fork of session. Always exits 0.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$DIR/../.." && pwd)"
TRIG="$1" SID="$2" TRANSCRIPT="$3" CWD="$4"

source "$DIR/common.sh"

aw_load_config || exit 0
aw_prune_state
STATE="$(aw_state_dir)"
LOCK="$STATE/$SID.lock"
PENDING="$STATE/$SID.pending"
MAX_RUNS=3

# Idle debounce. Exit if user typed or state is already current.
if [[ "$TRIG" == "idle" ]]; then
  before=$(aw_transcript_sig "$TRANSCRIPT") || exit 0
  sleep "${OBSIDIAN_AUTO_WRAPUP_IDLE_SECONDS:-$((AW_IDLE_MINUTES * 60))}"
  after=$(aw_transcript_sig "$TRANSCRIPT") || exit 0
  if [[ "$before" != "$after" ]]; then
    aw_log "$SID" "user returned"
    exit 0
  fi
  if aw_is_unchanged "$SID" "$TRANSCRIPT"; then
    aw_log "$SID" "already current"
    exit 0
  fi
fi

# Take lock. Remove lock older than 30 min. Queue a rerun if lock is held.
if ! mkdir "$LOCK" 2>/dev/null; then
  if [[ -n "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ]]; then
    rm -rf "$LOCK"
    aw_log "$SID" "stale lock removed"
  fi
  if ! mkdir "$LOCK" 2>/dev/null; then
    touch "$PENDING"
    aw_log "$SID" "queued"
    exit 0
  fi
fi
trap 'rm -rf "$LOCK"' EXIT

PROMPT="Run the wrap-up skill in Auto Mode. Original session ID: $SID. Trigger: $TRIG. This is a headless run: do not ask questions and do not wait for input."

# Run headless fork. Echo JSON output. Return claude exit code.
run_fork() {
  (
    cd "$CWD" || exit 1
    OBSIDIAN_AUTO_WRAPUP=1 OBSIDIAN_WRAPUP_SESSION_ID="$SID" \
      "${OBSIDIAN_CLAUDE_BIN:-claude}" -p \
      --resume "$SID" --fork-session \
      --model "$AW_MODEL" \
      --add-dir "$OBSIDIAN_VAULT" \
      --allowedTools "Skill" "Read" "Write" "Edit" "Glob" "Grep" \
        "Bash(date:*)" "Bash(ls:*)" "Bash(mkdir:*)" "Bash(jq:*)" "Bash(grep:*)" "Bash(obsidian:*)" \
        "Bash(${PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)" \
      --output-format json \
      "$PROMPT"
  )
}

# Delete fork transcript, so fork does not show in claude --resume.
delete_fork_file() {
  local fork_id="$1"
  [[ "$fork_id" =~ ^[A-Za-z0-9-]+$ ]] || return 0
  local f
  f=$(find "$HOME/.claude/projects" -maxdepth 2 -name "$fork_id.jsonl" 2>/dev/null | head -n 1)
  if [[ -n "$f" ]]; then
    rm -f "$f"
  else
    aw_log "$SID" "fork file not found $fork_id"
  fi
}

runs=0
while (( runs < MAX_RUNS )); do
  runs=$((runs + 1))
  rc=0
  # Take sig before fork. A turn sent during the fork stays not done.
  sig_before=$(aw_transcript_sig "$TRANSCRIPT")
  out=$(run_fork 2>>"$STATE/auto-wrap-up.log") || rc=$?
  fork_id=$(jq -r '.session_id // empty' <<<"$out" 2>/dev/null)
  result=$(jq -r '.result // empty' <<<"$out" 2>/dev/null | head -n 1)
  [[ -n "$fork_id" ]] && delete_fork_file "$fork_id"
  if (( rc == 0 )); then
    aw_record_success "$SID" "$TRANSCRIPT" "$sig_before"
    aw_log "$SID" "ok $fork_id $result"
  else
    aw_log "$SID" "failed rc=$rc"
  fi
  [[ -f "$PENDING" ]] || break
  rm -f "$PENDING"
  aw_log "$SID" "rerun"
done
exit 0
