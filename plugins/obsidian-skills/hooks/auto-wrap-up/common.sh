#!/usr/bin/env bash
# Shared functions for auto-wrap-up hooks.
# Source this file. It sources ../obsidian/lib.sh.

_AW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_AW_DIR/../obsidian/lib.sh"

# Set stat format for this OS. GNU stat uses -c. BSD stat uses -f.
if stat -c '%s' / >/dev/null 2>&1; then
  _AW_STAT=(stat -c '%s:%Y')
else
  _AW_STAT=(stat -f '%z:%m')
fi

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

# Echo <size>:<mtime> of file. Return 1 if file is not readable.
aw_transcript_sig() {
  local path="$1"
  [[ -r "$path" ]] || return 1
  "${_AW_STAT[@]}" "$path"
}

# Echo count of real user messages. Tool results do not count. Bad JSON lines are skipped.
aw_count_user_messages() {
  local path="$1"
  jq -R -n '
    [inputs | fromjson? | select(.type == "user")
      | .message.content
      | select(type == "string" or (type == "array" and any(.[]; .type == "text")))]
    | length
  ' "$path" 2>/dev/null || echo 0
}

# Return 0 if state file sig matches transcript sig now.
aw_is_unchanged() {
  local sid="$1" path="$2"
  local state="$(aw_state_dir)/$sid.json"
  [[ -f "$state" ]] || return 1
  local now saved
  now=$(aw_transcript_sig "$path") || return 1
  saved=$(jq -r '"\(.transcriptSize):\(.transcriptMtime)"' "$state" 2>/dev/null) || return 1
  [[ "$now" == "$saved" ]]
}

# Write state file with transcript sig and run time.
aw_record_success() {
  local sid="$1" path="$2"
  local sig
  sig=$(aw_transcript_sig "$path") || return 1
  jq -n --argjson size "${sig%%:*}" --argjson mtime "${sig##*:}" --arg run "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{transcriptSize: $size, transcriptMtime: $mtime, lastRun: $run}' > "$(aw_state_dir)/$sid.json"
}

# Delete state entries older than 7 days.
aw_prune_state() {
  find "$(aw_state_dir)" -mindepth 1 -maxdepth 1 -mmin +10080 -exec rm -rf {} + 2>/dev/null || true
}
