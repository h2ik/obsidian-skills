#!/usr/bin/env bash
# Shared functions for auto-wrap-up hooks.
# Source this file. It sources ../obsidian/lib.sh.

_AW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_AW_DIR/../obsidian/lib.sh"

# Load obsidian config and autoWrapUp block. Return 1 if config is bad.
aw_load_config() {
  obsidian_load_config || return 1
  local aw
  aw=$(jq -c '.autoWrapUp // {}' "$OBSIDIAN_CONFIG" 2>/dev/null) || return 1
  AW_ENABLED=$(jq -r 'if .enabled == true then "true" else "false" end' <<<"$aw")
  AW_TRIGGERS=$(jq -r '(.triggers // ["idle","exit"]) | join(" ")' <<<"$aw")
  AW_IDLE_MINUTES=$(jq -r '.idleMinutes // 10' <<<"$aw")
  AW_MODEL=$(jq -r '.model // "sonnet"' <<<"$aw")
  AW_MIN_USER_MESSAGES=$(jq -r '.minUserMessages // 3' <<<"$aw")
  export AW_ENABLED AW_TRIGGERS AW_IDLE_MINUTES AW_MODEL AW_MIN_USER_MESSAGES
}

# Echo state dir. Make it if missing.
aw_state_dir() {
  local dir="${OBSIDIAN_AUTO_WRAPUP_STATE:-$HOME/.claude/obsidian-auto-wrapup}"
  mkdir -p "$dir"
  echo "$dir"
}

# Append one UTC log line: <time> <session_id> <message>.
aw_log() {
  local sid="$1" msg="$2"
  printf '%s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$sid" "$msg" >> "$(aw_state_dir)/auto-wrap-up.log"
}

# jq filter: real conversation lines. Drops meta lines and slash-command lines.
_AW_REAL_LINES='
  def is_command:
    (.message.content | type) == "string"
    and (.message.content | test("^\\s*<(command-name|command-message|local-command-)"));
  inputs | fromjson? | select(.type == "user" or .type == "assistant")
    | select(.isMeta != true) | select(is_command | not)
'

# Echo content sig of transcript: <real line count>:<last real uuid>.
# Slash-command lines do not change it. Return 1 if file is not readable.
aw_transcript_sig() {
  local path="$1"
  [[ -r "$path" ]] || return 1
  jq -R -n -r "[$_AW_REAL_LINES] | \"\\(length):\\(last.uuid // \"\")\"" "$path" 2>/dev/null
}

# Echo count of real user messages. Tool results and slash commands do not count.
aw_count_user_messages() {
  local path="$1"
  jq -R -n "
    [$_AW_REAL_LINES | select(.type == \"user\")
      | .message.content
      | select(type == \"string\" or (type == \"array\" and any(.[]; .type == \"text\")))]
    | length
  " "$path" 2>/dev/null || echo 0
}

# Return 0 if saved content sig matches transcript content sig now.
aw_is_unchanged() {
  local sid="$1" path="$2"
  local state="$(aw_state_dir)/$sid.json"
  [[ -f "$state" ]] || return 1
  local now saved
  now=$(aw_transcript_sig "$path") || return 1
  saved=$(jq -r '.contentSig // empty' "$state" 2>/dev/null) || return 1
  [[ -n "$saved" && "$now" == "$saved" ]]
}

# Write state file with content sig and run time.
# Arg 3: sig taken before the run. If empty, take sig now.
aw_record_success() {
  local sid="$1" path="$2" sig="${3:-}"
  if [[ -z "$sig" ]]; then
    sig=$(aw_transcript_sig "$path") || return 1
  fi
  jq -n --arg sig "$sig" --arg run "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{contentSig: $sig, lastRun: $run}' > "$(aw_state_dir)/$sid.json"
}

# Delete state entries older than 7 days.
aw_prune_state() {
  find "$(aw_state_dir)" -mindepth 1 -maxdepth 1 -mmin +10080 -exec rm -rf {} + 2>/dev/null || true
}
