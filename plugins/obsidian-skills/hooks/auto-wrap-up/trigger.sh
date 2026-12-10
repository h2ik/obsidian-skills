#!/usr/bin/env bash
# Notification (idle_prompt) and SessionEnd hook.
# Usage: trigger.sh <idle|exit>. Reads hook JSON on stdin.
# Checks guards. Starts run.sh detached. Always exits 0. Prints nothing.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TRIG="${1:-}"
INPUT=$(cat)

# Guard 1: recursion. This process is the headless wrap-up.
[[ "${OBSIDIAN_AUTO_WRAPUP:-}" == "1" ]] && exit 0

source "$DIR/common.sh"

# Guard 2: config missing or feature off. No log, so no state dir for users who never enable it.
aw_load_config || exit 0
[[ "$AW_ENABLED" == "true" ]] || exit 0

SID=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null)
TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null)
CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null)
[[ -n "$SID" && -n "$CWD" ]] || exit 0

# Guard 3: trigger not in config.
case " $AW_TRIGGERS " in
  *" $TRIG "*) ;;
  *) aw_log "$SID" "skip $TRIG: trigger not enabled"; exit 0 ;;
esac

# Guard 4: cwd is not a project.
if [[ -z "$(obsidian_resolve_project "$CWD")" ]]; then
  aw_log "$SID" "skip $TRIG: no project for cwd"
  exit 0
fi

# Guard 5: transcript not readable.
if [[ -z "$TRANSCRIPT" || ! -r "$TRANSCRIPT" ]]; then
  aw_log "$SID" "skip $TRIG: transcript not readable"
  exit 0
fi

# Guard 6: too few user messages.
COUNT=$(aw_count_user_messages "$TRANSCRIPT")
if (( COUNT < AW_MIN_USER_MESSAGES )); then
  aw_log "$SID" "skip $TRIG: $COUNT user messages"
  exit 0
fi

# Guard 7: no change since last wrap-up.
if aw_is_unchanged "$SID" "$TRANSCRIPT"; then
  aw_log "$SID" "skip $TRIG: transcript unchanged"
  exit 0
fi

RUNNER="${OBSIDIAN_AUTO_WRAPUP_RUNNER:-$DIR/run.sh}"
LOG="$(aw_state_dir)/auto-wrap-up.log"
aw_log "$SID" "start $TRIG"

if [[ "${OBSIDIAN_AUTO_WRAPUP_FOREGROUND:-}" == "1" ]]; then
  "$RUNNER" "$TRIG" "$SID" "$TRANSCRIPT" "$CWD" </dev/null >>"$LOG" 2>&1
else
  nohup "$RUNNER" "$TRIG" "$SID" "$TRANSCRIPT" "$CWD" </dev/null >>"$LOG" 2>&1 &
  disown
fi
exit 0
