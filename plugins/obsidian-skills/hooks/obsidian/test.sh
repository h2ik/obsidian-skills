#!/usr/bin/env bash
# Integration tests for obsidian lib.sh
# Run: bash hooks/obsidian/test.sh (from the plugin root)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib.sh"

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

# --- Test obsidian_load_config ---
echo "=== obsidian_load_config ==="

obsidian_load_config
assert_not_empty "OBSIDIAN_VAULT is set" "$OBSIDIAN_VAULT"
assert_not_empty "OBSIDIAN_DAILY_NOTES is set" "$OBSIDIAN_DAILY_NOTES"
assert_not_empty "OBSIDIAN_PROJECTS_ROOT is set" "$OBSIDIAN_PROJECTS_ROOT"
assert_not_empty "OBSIDIAN_MAPPINGS is set" "$OBSIDIAN_MAPPINGS"

# Vault path should not start with ~ (iCloud paths may contain ~ in directory names)
if [[ "$OBSIDIAN_VAULT" == /* ]]; then
  echo "  PASS: vault path is absolute (tilde expanded)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: vault path is not absolute (tilde not expanded)"
  FAIL=$((FAIL + 1))
fi

# --- Test obsidian_resolve_project ---
echo "=== obsidian_resolve_project ==="

# Mapped project
result=$(obsidian_resolve_project "$HOME/Projects/devops/houston")
assert_eq "mapped project (houston)" "$OBSIDIAN_PROJECTS_ROOT/devops/Houston" "$result"

# Unmapped project falls through
result=$(obsidian_resolve_project "$HOME/Projects/labs/agents")
assert_eq "unmapped project (labs/agents)" "$OBSIDIAN_PROJECTS_ROOT/labs/agents" "$result"

# Worktree path resolves to base
result=$(obsidian_resolve_project "$HOME/Projects/devops/houston--worktrees/fix-bug")
assert_eq "worktree path strips suffix" "$OBSIDIAN_PROJECTS_ROOT/devops/Houston" "$result"

result=$(obsidian_resolve_project "$HOME/Projects/devops/houston--claude-worktrees/feature-x")
assert_eq "claude-worktree path strips suffix" "$OBSIDIAN_PROJECTS_ROOT/devops/Houston" "$result"

# Non-project directory returns empty
result=$(obsidian_resolve_project "$HOME/.claude")
assert_eq "non-project dir returns empty" "" "$result"

result=$(obsidian_resolve_project "$HOME/Downloads")
assert_eq "Downloads returns empty" "" "$result"

# --- Test custom projectsBase override ---
echo "=== projectsBase override ==="

SAVED_BASE="$OBSIDIAN_PROJECTS_BASE"

# A repo under a custom base resolves; the old ~/Projects path no longer does
OBSIDIAN_PROJECTS_BASE="$HOME/code"
result=$(obsidian_resolve_project "$HOME/code/labs/agents")
assert_eq "custom base resolves project" "$OBSIDIAN_PROJECTS_ROOT/labs/agents" "$result"

result=$(obsidian_resolve_project "$HOME/Projects/labs/agents")
assert_eq "custom base ignores ~/Projects" "" "$result"

# Mappings and worktree stripping still apply under a custom base
result=$(obsidian_resolve_project "$HOME/code/devops/houston")
assert_eq "custom base honors mappings" "$OBSIDIAN_PROJECTS_ROOT/devops/Houston" "$result"

result=$(obsidian_resolve_project "$HOME/code/devops/houston--worktrees/fix-bug")
assert_eq "custom base strips worktree suffix" "$OBSIDIAN_PROJECTS_ROOT/devops/Houston" "$result"

# Empty base falls back to ~/Projects
OBSIDIAN_PROJECTS_BASE=""
result=$(obsidian_resolve_project "$HOME/Projects/labs/agents")
assert_eq "empty base falls back to ~/Projects" "$OBSIDIAN_PROJECTS_ROOT/labs/agents" "$result"

OBSIDIAN_PROJECTS_BASE="$SAVED_BASE"

# --- Test obsidian_ensure_daily ---
echo "=== obsidian_ensure_daily ==="

daily_path=$(obsidian_ensure_daily)
today=$(date +%Y-%m-%d)
assert_eq "daily note path ends with today's date" "$OBSIDIAN_DAILY_NOTES/$today.md" "$daily_path"

if [[ -f "$daily_path" ]]; then
  echo "  PASS: daily note file exists"
  PASS=$((PASS + 1))
else
  echo "  FAIL: daily note file does not exist"
  FAIL=$((FAIL + 1))
fi

# --- Test obsidian_append_section ---
echo "=== obsidian_append_section ==="

# Test with new file
test_dir=$(mktemp -d)
test_file="$test_dir/test-append.md"

obsidian_append_section "$test_file" "Claude Activity" "- Did a thing"
if grep -q "^## Claude Activity$" "$test_file"; then
  echo "  PASS: section heading created in new file"
  PASS=$((PASS + 1))
else
  echo "  FAIL: section heading not found in new file"
  FAIL=$((FAIL + 1))
fi

if grep -q "^- Did a thing$" "$test_file"; then
  echo "  PASS: content written to new file"
  PASS=$((PASS + 1))
else
  echo "  FAIL: content not written to new file"
  FAIL=$((FAIL + 1))
fi

# Test appending to existing section
obsidian_append_section "$test_file" "Claude Activity" "- Did another thing"
count=$(grep -c "^## Claude Activity$" "$test_file")
assert_eq "section heading appears only once after append" "1" "$count"

if grep -q "^- Did another thing$" "$test_file"; then
  echo "  PASS: second content appended"
  PASS=$((PASS + 1))
else
  echo "  FAIL: second content not appended"
  FAIL=$((FAIL + 1))
fi

# Test appending new section to file with existing content
echo "Some existing notes" > "$test_dir/test-existing.md"
obsidian_append_section "$test_dir/test-existing.md" "Claude Activity" "- Session note"
if head -1 "$test_dir/test-existing.md" | grep -q "Some existing notes"; then
  echo "  PASS: existing content preserved"
  PASS=$((PASS + 1))
else
  echo "  FAIL: existing content was overwritten"
  FAIL=$((FAIL + 1))
fi

if grep -q "^## Claude Activity$" "$test_dir/test-existing.md"; then
  echo "  PASS: new section added to existing file"
  PASS=$((PASS + 1))
else
  echo "  FAIL: new section not added to existing file"
  FAIL=$((FAIL + 1))
fi

# Test section insertion before another section
cat > "$test_dir/test-multi.md" <<'TESTEOF'
## Claude Activity
- First item

## Other Section
- Other stuff
TESTEOF

obsidian_append_section "$test_dir/test-multi.md" "Claude Activity" "- Second item"
# Verify "Second item" appears before "Other Section"
second_line=$(grep -n "Second item" "$test_dir/test-multi.md" | head -1 | cut -d: -f1)
other_line=$(grep -n "## Other Section" "$test_dir/test-multi.md" | head -1 | cut -d: -f1)
if [[ "$second_line" -lt "$other_line" ]]; then
  echo "  PASS: content inserted before next section"
  PASS=$((PASS + 1))
else
  echo "  FAIL: content not inserted before next section"
  FAIL=$((FAIL + 1))
fi

# --- Test obsidian_cli_available (stubbed binary) ---
echo "=== obsidian_cli_available ==="

stub_dir=$(mktemp -d)

# Stub that resolves a vault (app running)
cat > "$stub_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
case "$1" in
  vault) printf 'name\tBrain\npath\t/tmp/vault\nfiles\t1\nfolders\t1\nsize\t1\n'; exit 0 ;;
  vaults) echo "Brain"; exit 0 ;;
  daily:path) echo "Daily Notes/2026-06-29.md"; exit 0 ;;
  daily:read) echo ""; exit 0 ;;
  daily:append) exit 0 ;;
  search) echo '["Projects/devops/Houston/notes.md","Daily Notes/2026-06-29.md"]'; exit 0 ;;
  backlinks) echo '[]'; exit 0 ;;
  tags) echo '[]'; exit 0 ;;
  *) exit 1 ;;
esac
STUBEOF
chmod +x "$stub_dir/obsidian"

if PATH="$stub_dir:$PATH" _OBSIDIAN_CLI_CACHE="" obsidian_cli_available; then
  echo "  PASS: cli_available true when stub resolves vault"
  PASS=$((PASS + 1))
else
  echo "  FAIL: cli_available should be true with working stub"
  FAIL=$((FAIL + 1))
fi

# Stub mimicking a CLOSED app: the real CLI prints "Vault not found." to
# STDOUT and exits 0 (NOT non-zero). Regression guard for the false positive.
cat > "$stub_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
echo "Vault not found."
exit 0
STUBEOF
chmod +x "$stub_dir/obsidian"

if PATH="$stub_dir:$PATH" _OBSIDIAN_CLI_CACHE="" obsidian_cli_available; then
  echo "  FAIL: cli_available should be false on the 'Vault not found.' sentinel"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: cli_available false on 'Vault not found.' sentinel (stdout, exit 0)"
  PASS=$((PASS + 1))
fi

# No obsidian on PATH at all
if PATH="/usr/bin:/bin" _OBSIDIAN_CLI_CACHE="" obsidian_cli_available 2>/dev/null; then
  echo "  FAIL: cli_available should be false with no obsidian on PATH"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: cli_available false with no obsidian on PATH"
  PASS=$((PASS + 1))
fi

# obsidian_daily_path joins daily:path (vault-root-relative) with the vault
# root, NOT the daily-notes folder, so the folder name is not doubled.
cat > "$stub_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
case "$1" in
  vault) printf 'name\tBrain\npath\t/tmp/vault\n'; exit 0 ;;
  daily:path) echo "Daily Notes/2026-06-29.md"; exit 0 ;;
  *) exit 1 ;;
esac
STUBEOF
chmod +x "$stub_dir/obsidian"

result=$(PATH="$stub_dir:$PATH" _OBSIDIAN_CLI_CACHE="" obsidian_daily_path)
assert_eq "daily_path joins against vault root (no doubled folder)" \
  "$OBSIDIAN_VAULT/Daily Notes/2026-06-29.md" "$result"

rm -rf "$stub_dir"

# --- Test resolve.sh CLI fields ---
echo "=== resolve.sh CLI fields ==="

RESOLVE="$SCRIPT_DIR/resolve.sh"
stub2_dir=$(mktemp -d)
# Stub mimicking a closed app (prints the sentinel, exits 0) => CLI unavailable
cat > "$stub2_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
echo "Vault not found."
exit 0
STUBEOF
chmod +x "$stub2_dir/obsidian"

out=$(PATH="$stub2_dir:$PATH" bash "$RESOLVE" "$HOME/Downloads" 2>/dev/null || echo '{}')
cli_avail=$(echo "$out" | jq -r 'if has("cliAvailable") then .cliAvailable else "MISSING" end')
assert_eq "cliAvailable false without CLI" "false" "$cli_avail"
cli_daily=$(echo "$out" | jq -r '.dailyNotePathCli // "MISSING"')
assert_eq "dailyNotePathCli empty without CLI" "" "$cli_daily"
fallback_daily=$(echo "$out" | jq -r '.dailyNotePath // "MISSING"')
assert_not_empty "dailyNotePath fallback still populated" "$fallback_daily"

rm -rf "$stub2_dir"

# Cleanup
rm -rf "$test_dir"

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [[ $FAIL -gt 0 ]]; then exit 1; fi
