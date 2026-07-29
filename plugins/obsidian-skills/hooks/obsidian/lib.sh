#!/usr/bin/env bash
# Shared library for Obsidian integration hooks and skills.
# Source this file relative to its own location:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

OBSIDIAN_CONFIG="$HOME/.claude/obsidian.json"

obsidian_load_config() {
  if [[ ! -f "$OBSIDIAN_CONFIG" ]]; then
    return 1
  fi

  local config
  config=$(cat "$OBSIDIAN_CONFIG")

  if ! echo "$config" | jq empty 2>/dev/null; then
    return 1
  fi

  local raw_vault
  raw_vault=$(echo "$config" | jq -r '.vault // empty')
  if [[ -z "$raw_vault" ]]; then
    return 1
  fi

  # Expand ~ to HOME
  OBSIDIAN_VAULT="${raw_vault/#\~/$HOME}"
  OBSIDIAN_DAILY_NOTES="$OBSIDIAN_VAULT/$(echo "$config" | jq -r '.dailyNotes // "Daily Notes"')"
  OBSIDIAN_PROJECTS_ROOT="$OBSIDIAN_VAULT/$(echo "$config" | jq -r '.projectsRoot // "Projects"')"
  OBSIDIAN_MAPPINGS=$(echo "$config" | jq -r '.projectMappings // {}')

  # Local filesystem root where repos are checked out. Tilde-expanded.
  local raw_base
  raw_base=$(echo "$config" | jq -r '.projectsBase // "~/Projects"')
  OBSIDIAN_PROJECTS_BASE="${raw_base/#\~/$HOME}"
  OBSIDIAN_PROJECTS_BASE="${OBSIDIAN_PROJECTS_BASE%/}"

  export OBSIDIAN_VAULT OBSIDIAN_DAILY_NOTES OBSIDIAN_PROJECTS_ROOT OBSIDIAN_MAPPINGS OBSIDIAN_PROJECTS_BASE
}

obsidian_resolve_project() {
  local cwd="$1"

  # Must be under the configured projects base to resolve
  local projects_prefix="${OBSIDIAN_PROJECTS_BASE:-$HOME/Projects}/"
  if [[ "$cwd" != "$projects_prefix"* ]]; then
    echo ""
    return 0
  fi

  # Strip projects base prefix to get project key
  local project_key="${cwd#$projects_prefix}"

  # Strip trailing slashes
  project_key="${project_key%/}"

  # Handle worktree paths so a worktree resolves to its parent project:
  #  - sibling convention: <project>--worktrees/<branch> or <project>--claude-worktrees/<branch>
  #  - nested convention:  <project>/.claude/worktrees/<branch> (Claude Code) or <project>/.git/worktrees/<branch>
  project_key=$(echo "$project_key" | sed -E 's/--[a-z-]*worktrees\/[^/]+//; s|/\.[a-z]+/worktrees/[^/]+||')
  # Clean up any double slashes or trailing slashes from stripping
  project_key=$(echo "$project_key" | sed -E 's|/+|/|g; s|/$||')

  # Check projectMappings for an override
  local mapped
  mapped=$(echo "$OBSIDIAN_MAPPINGS" | jq -r --arg key "$project_key" '.[$key] // empty')

  if [[ -n "$mapped" ]]; then
    echo "$OBSIDIAN_PROJECTS_ROOT/$mapped"
  else
    echo "$OBSIDIAN_PROJECTS_ROOT/$project_key"
  fi
}

obsidian_ensure_daily() {
  local today
  today=$(date +%Y-%m-%d)
  local daily_path="$OBSIDIAN_DAILY_NOTES/$today.md"

  if [[ ! -d "$OBSIDIAN_DAILY_NOTES" ]]; then
    mkdir -p "$OBSIDIAN_DAILY_NOTES"
  fi

  if [[ ! -f "$daily_path" ]]; then
    touch "$daily_path"
  fi

  echo "$daily_path"
}

obsidian_append_section() {
  local file="$1"
  local heading="$2"
  local content="$3"

  # Ensure parent directory exists
  mkdir -p "$(dirname "$file")"

  # Use mkdir as atomic lock (works on macOS without flock)
  local lockdir="${file}.lock"
  local max_wait=5
  local waited=0
  while ! mkdir "$lockdir" 2>/dev/null; do
    sleep 1
    ((waited++))
    if [[ $waited -ge $max_wait ]]; then
      echo "Failed to acquire lock on $file" >&2
      return 1
    fi
  done
  if [[ ! -f "$file" ]]; then
    # New file: write heading + content
    printf '## %s\n%s\n' "$heading" "$content" > "$file"
    rmdir "$lockdir" 2>/dev/null
  elif grep -q "^## ${heading}$" "$file"; then
    # Section exists: find it and append before next ## or EOF
    local tmp
    tmp=$(mktemp)
    awk -v heading="## ${heading}" -v content="$content" '
      BEGIN { found=0; inserted=0 }
      {
        if ($0 == heading) {
          found=1
          print
          next
        }
        if (found && !inserted && /^## /) {
          printf "\n%s\n\n", content
          inserted=1
          found=0
        }
        print
      }
      END {
        if (found && !inserted) {
          printf "\n%s\n", content
        }
      }
    ' "$file" > "$tmp"
    if ! mv "$tmp" "$file"; then
      rm -f "$tmp"
      rmdir "$lockdir" 2>/dev/null
      return 1
    fi
    rmdir "$lockdir" 2>/dev/null
  else
    # Section does not exist: append at end
    printf '\n## %s\n%s\n' "$heading" "$content" >> "$file"
    rmdir "$lockdir" 2>/dev/null
  fi
}

# Cache: "" = unknown, "yes" = available, "no" = unavailable
_OBSIDIAN_CLI_CACHE="${_OBSIDIAN_CLI_CACHE:-}"

obsidian_cli_available() {
  if [[ "$_OBSIDIAN_CLI_CACHE" == "yes" ]]; then return 0; fi
  if [[ "$_OBSIDIAN_CLI_CACHE" == "no" ]]; then return 1; fi

  if ! command -v obsidian >/dev/null 2>&1; then
    _OBSIDIAN_CLI_CACHE="no"
    return 1
  fi
  # A running app prints tab-delimited key/value metadata (name<TAB>...,
  # path<TAB>..., ...) and exits 0. A CLOSED app also exits 0 but prints the
  # plain sentence "Vault not found." to stdout, so exit status and non-empty
  # output are insufficient to tell them apart — require the machine format.
  local vault_out
  if vault_out=$(obsidian vault 2>/dev/null) && [[ "$vault_out" == *$'\t'* ]]; then
    _OBSIDIAN_CLI_CACHE="yes"
    return 0
  fi
  _OBSIDIAN_CLI_CACHE="no"
  return 1
}

# Vault-wide content search. Echoes a JSON array of vault-relative paths.
obsidian_search() {
  local query="$1"
  obsidian_cli_available || return 1
  obsidian search query="$query" format=json 2>/dev/null
}

# Echoes the absolute path to today's daily note, per the user's daily-notes config.
obsidian_daily_path() {
  obsidian_cli_available || return 1
  local rel
  rel=$(obsidian daily:path 2>/dev/null) || return 1
  [[ -z "$rel" ]] && return 1
  # daily:path is vault-relative to the vault ROOT (e.g. "Daily Notes/2026-07-16.md"),
  # so join with the vault root, not the daily-notes folder.
  echo "$OBSIDIAN_VAULT/$rel"
}

# Heading-aware append to the daily note's "## Claude Activity" section.
obsidian_daily_append() {
  local content="$1"
  obsidian_cli_available || return 1
  local existing
  existing=$(obsidian daily:read 2>/dev/null) || return 1
  if ! grep -q '^## Claude Activity$' <<<"$existing"; then
    content=$'## Claude Activity\n'"$content"
  fi
  obsidian daily:append content="$content" 2>/dev/null
}

# Graph queries. Echo JSON.
obsidian_backlinks() {
  local file="$1"
  obsidian_cli_available || return 1
  obsidian backlinks path="$file" format=json 2>/dev/null
}

obsidian_tags() {
  obsidian_cli_available || return 1
  obsidian tags format=json 2>/dev/null
}
