#!/usr/bin/env bash
# SessionStart hook: loads Obsidian project context into Claude.
# Reads cwd from stdin JSON, resolves to project folder, returns
# markdown content as additionalContext.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../obsidian/lib.sh"

# Read hook input from stdin
INPUT=$(cat)
CWD=$(echo "$INPUT" | jq -r '.cwd // empty')

if [[ -z "$CWD" ]]; then
  exit 0
fi

# Load config; exit silently if missing
obsidian_load_config || exit 0

# Resolve project folder
PROJECT_DIR=$(obsidian_resolve_project "$CWD")

if [[ -z "$PROJECT_DIR" || ! -d "$PROJECT_DIR" ]]; then
  exit 0
fi

# Find .md files, sorted by modification time (newest first)
MD_FILES=()
while IFS= read -r -d '' f; do
  MD_FILES+=("$f")
done < <(find "$PROJECT_DIR" -maxdepth 1 -name "*.md" -print0 | xargs -0 ls -t 2>/dev/null | tr '\n' '\0')

SESSIONS_DIR="$PROJECT_DIR/sessions"
TECH_DEBT_INDEX="$PROJECT_DIR/tech-debt/tech-debt.md"
if [[ ${#MD_FILES[@]} -eq 0 && ! -d "$SESSIONS_DIR" && ! -f "$TECH_DEBT_INDEX" ]]; then
  exit 0
fi

# Derive a display name for the project
PROJECT_DISPLAY="${PROJECT_DIR#$OBSIDIAN_PROJECTS_ROOT/}"

# Build context string with size guard
MAX_CHARS=10000
CONTEXT="## Obsidian Context: $PROJECT_DISPLAY"$'\n\n'
TRUNCATED=false

# Tech debt loads first, ahead of the freeform notes. It is the one file in a
# project folder that is a live to-do list rather than a record, and the loop
# below can exhaust MAX_CHARS on two long design docs -- every block after that
# point is gated on TRUNCATED and silently skipped. Only the generated index is
# injected (titles, status, priority, age); the item bodies are one link away and
# would cost roughly 30x more for detail that is rarely needed up front.
TECH_DEBT_MAX_CHARS=4000
if [[ -f "$TECH_DEBT_INDEX" ]]; then
  TD_CONTENT=$(cat "$TECH_DEBT_INDEX")
  if [[ ${#TD_CONTENT} -gt $TECH_DEBT_MAX_CHARS ]]; then
    TD_CONTENT="${TD_CONTENT:0:$TECH_DEBT_MAX_CHARS}"$'\n''[Index truncated -- open tech-debt/tech-debt.md for the full list]'
  fi
  CONTEXT+="### tech-debt/tech-debt.md (index)"$'\n'"$TD_CONTENT"$'\n\n'
fi

if [[ ${#MD_FILES[@]} -gt 0 ]]; then
  for f in "${MD_FILES[@]}"; do
    FILENAME=$(basename "$f")
    FILE_CONTENT=$(cat "$f")
    ENTRY="### $FILENAME"$'\n'"$FILE_CONTENT"$'\n\n'

    if [[ $(( ${#CONTEXT} + ${#ENTRY} )) -gt $MAX_CHARS ]]; then
      TRUNCATED=true
      break
    fi

    CONTEXT+="$ENTRY"
  done
fi

# Read session index and recent session files
if [[ -d "$SESSIONS_DIR" && "$TRUNCATED" != true ]]; then
  # Read the index (Folder Notes base note)
  INDEX_FILE="$SESSIONS_DIR/sessions.md"
  if [[ -f "$INDEX_FILE" ]]; then
    ENTRY="### sessions/sessions.md (index)"$'\n'"$(cat "$INDEX_FILE")"$'\n\n'
    if [[ $(( ${#CONTEXT} + ${#ENTRY} )) -le $MAX_CHARS ]]; then
      CONTEXT+="$ENTRY"
    else
      TRUNCATED=true
    fi
  fi

  # Read last 3 session files by modification time (excluding the index)
  if [[ "$TRUNCATED" != true ]]; then
    SESSION_FILES=()
    while IFS= read -r -d '' sf; do
      [[ "$(basename "$sf")" == "sessions.md" ]] && continue
      SESSION_FILES+=("$sf")
      [[ ${#SESSION_FILES[@]} -ge 3 ]] && break
    done < <(find "$SESSIONS_DIR" -maxdepth 1 -name "*.md" -print0 | xargs -0 ls -t 2>/dev/null | tr '\n' '\0')

    for sf in "${SESSION_FILES[@]}"; do
      FILENAME="sessions/$(basename "$sf")"
      FILE_CONTENT=$(cat "$sf")
      ENTRY="### $FILENAME"$'\n'"$FILE_CONTENT"$'\n\n'

      if [[ $(( ${#CONTEXT} + ${#ENTRY} )) -gt $MAX_CHARS ]]; then
        TRUNCATED=true
        break
      fi

      CONTEXT+="$ENTRY"
    done
  fi
fi

if [[ "$TRUNCATED" == true ]]; then
  CONTEXT+='[Truncated -- use /obsidian-context to load specific files]'$'\n'
fi

# Output JSON for Claude Code hook system
jq -n --arg ctx "$CONTEXT" '{
  "hookSpecificOutput": {
    "hookEventName": "SessionStart",
    "additionalContext": $ctx
  }
}'
