#!/usr/bin/env bash
# Resolves Obsidian vault paths for the given working directory.
# Usage: resolve.sh [cwd]
# Outputs JSON with all resolved paths. Empty {} if config missing or no project.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib.sh"

CWD="${1:-$PWD}"
TODAY=$(date +%Y-%m-%d)

# Load config; output empty JSON if missing
if ! obsidian_load_config; then
  echo '{}'
  exit 0
fi

# Resolve project folder
PROJECT_DIR=$(obsidian_resolve_project "$CWD")
PROJECT_DISPLAY=""
SESSIONS_DIR=""
REMOTE_URL=""

if [[ -n "$PROJECT_DIR" ]]; then
  PROJECT_DISPLAY="${PROJECT_DIR#$OBSIDIAN_PROJECTS_ROOT/}"
  SESSIONS_DIR="$PROJECT_DIR/sessions"
fi

# Resolve git remote URL (for MR/PR linking)
if git -C "$CWD" rev-parse --is-inside-work-tree &>/dev/null; then
  RAW_REMOTE=$(git -C "$CWD" remote get-url origin 2>/dev/null || true)
  if [[ -n "$RAW_REMOTE" ]]; then
    # Normalize SSH URLs to HTTPS
    REMOTE_URL="$RAW_REMOTE"
    REMOTE_URL="${REMOTE_URL%.git}"
    if [[ "$REMOTE_URL" == git@* ]]; then
      # git@gitlab.example.com:group/repo -> https://gitlab.example.com/group/repo
      REMOTE_URL=$(echo "$REMOTE_URL" | sed -E 's|^git@([^:]+):|https://\1/|')
    fi
  fi
fi

DAILY_NOTE_PATH="$OBSIDIAN_DAILY_NOTES/$TODAY.md"
VAULT_NAME=$(basename "$OBSIDIAN_VAULT")

CLI_AVAILABLE=false
DAILY_NOTE_PATH_CLI=""
if obsidian_cli_available; then
  CLI_AVAILABLE=true
  DAILY_NOTE_PATH_CLI=$(obsidian_daily_path || true)
fi

jq -n \
  --arg vault "$OBSIDIAN_VAULT" \
  --arg vaultName "$VAULT_NAME" \
  --arg dailyNotes "$OBSIDIAN_DAILY_NOTES" \
  --arg projectsRoot "$OBSIDIAN_PROJECTS_ROOT" \
  --arg projectDir "$PROJECT_DIR" \
  --arg projectDisplay "$PROJECT_DISPLAY" \
  --arg dailyNotePath "$DAILY_NOTE_PATH" \
  --arg sessionsDir "$SESSIONS_DIR" \
  --arg today "$TODAY" \
  --arg remoteUrl "$REMOTE_URL" \
  --arg cliAvailable "$CLI_AVAILABLE" \
  --arg dailyNotePathCli "$DAILY_NOTE_PATH_CLI" \
  '{
    vault: $vault,
    vaultName: $vaultName,
    dailyNotes: $dailyNotes,
    projectsRoot: $projectsRoot,
    projectDir: $projectDir,
    projectDisplay: $projectDisplay,
    dailyNotePath: $dailyNotePath,
    sessionsDir: $sessionsDir,
    today: $today,
    remoteUrl: $remoteUrl,
    cliAvailable: ($cliAvailable == "true"),
    dailyNotePathCli: $dailyNotePathCli
  }'
