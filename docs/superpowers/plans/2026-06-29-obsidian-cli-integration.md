# Obsidian CLI Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers-extended-cc:subagent-driven-development (recommended) or superpowers-extended-cc:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the Obsidian skills use the Obsidian CLI (when the app is running and CLI mode is on) for vault-wide search, accurate daily-note resolution, and graph queries, while falling back to the existing filesystem behavior when the CLI is unavailable.

**Architecture:** Centralize CLI detection and capability helpers in the shared `hooks/obsidian/lib.sh`. Enrich `resolve.sh` to emit `cliAvailable` and `dailyNotePathCli`. Skills consume the richer JSON and call documented helpers; every helper gates on `obsidian_cli_available` and returns non-zero so callers fall back to file I/O. Tests stub the `obsidian` binary on a temp PATH so they stay headless.

**Tech Stack:** Bash, `jq`, the Obsidian CLI (`/usr/local/bin/obsidian`), Claude Code skill markdown.

---

### Task 1: CLI detection and helpers in lib.sh

**Goal:** Add `obsidian_cli_available` and the four capability helpers to `lib.sh`, gated so they degrade safely when the CLI is absent.

**Files:**
- Modify: `plugins/obsidian-skills/hooks/obsidian/lib.sh`
- Test: `plugins/obsidian-skills/hooks/obsidian/test.sh`

**Acceptance Criteria:**
- [ ] `obsidian_cli_available` returns 0 only when `obsidian` is on PATH AND `obsidian vault` succeeds with output.
- [ ] Result is cached for the duration of a script run.
- [ ] `obsidian_search`, `obsidian_daily_path`, `obsidian_daily_append`, `obsidian_backlinks`, `obsidian_tags` each return non-zero when the CLI is unavailable.
- [ ] Existing tests still pass.

**Verify:** `bash plugins/obsidian-skills/hooks/obsidian/test.sh` → `Results: N passed, 0 failed`

**Steps:**

- [ ] **Step 1: Write failing tests for CLI detection using a stub binary**

Add to `test.sh` before the final results block (after the `obsidian_append_section` section, line ~200, before `echo ""`):

```bash
# --- Test obsidian_cli_available (stubbed binary) ---
echo "=== obsidian_cli_available ==="

stub_dir=$(mktemp -d)

# Stub that resolves a vault (app running)
cat > "$stub_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
case "$1" in
  vault) echo "name	Brain"; exit 0 ;;
  vaults) echo "Brain"; exit 0 ;;
  daily:path) echo "2026-06-29.md"; exit 0 ;;
  daily:read) echo ""; exit 0 ;;
  daily:append) exit 0 ;;
  search) echo '["Projects/devops/Houston/notes.md","Daily Notes/2026-06-29.md"]'; exit 0 ;;
  backlinks) echo '[]'; exit 0 ;;
  tags) echo '[]'; exit 0 ;;
  *) exit 1 ;;
esac
STUBEOF
chmod +x "$stub_dir/obsidian"

# Unset the cache between scenarios
_OBSIDIAN_CLI_CACHE=""
PATH="$stub_dir:$PATH" obsidian_cli_test_available() { obsidian_cli_available; }
if PATH="$stub_dir:$PATH" _OBSIDIAN_CLI_CACHE="" obsidian_cli_available; then
  echo "  PASS: cli_available true when stub resolves vault"
  PASS=$((PASS + 1))
else
  echo "  FAIL: cli_available should be true with working stub"
  FAIL=$((FAIL + 1))
fi

# Stub that fails vault resolution (app closed)
cat > "$stub_dir/obsidian" <<'STUBEOF'
#!/usr/bin/env bash
exit 1
STUBEOF
chmod +x "$stub_dir/obsidian"

if PATH="$stub_dir:$PATH" _OBSIDIAN_CLI_CACHE="" obsidian_cli_available; then
  echo "  FAIL: cli_available should be false when vault fails"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: cli_available false when stub vault fails"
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

rm -rf "$stub_dir"
```

- [ ] **Step 2: Run tests to verify the new ones fail**

Run: `bash plugins/obsidian-skills/hooks/obsidian/test.sh`
Expected: FAIL on the `obsidian_cli_available` assertions (function not defined → `set -euo pipefail` errors or fails).

- [ ] **Step 3: Implement detection and helpers in lib.sh**

Append to `plugins/obsidian-skills/hooks/obsidian/lib.sh` (after `obsidian_append_section`, end of file). Note: the cache variable is checked/set by name so tests can reset it via `_OBSIDIAN_CLI_CACHE=""` in a subshell env.

```bash
# Cache: "" = unknown, "yes" = available, "no" = unavailable
_OBSIDIAN_CLI_CACHE="${_OBSIDIAN_CLI_CACHE:-}"

obsidian_cli_available() {
  if [[ "$_OBSIDIAN_CLI_CACHE" == "yes" ]]; then return 0; fi
  if [[ "$_OBSIDIAN_CLI_CACHE" == "no" ]]; then return 1; fi

  if ! command -v obsidian >/dev/null 2>&1; then
    _OBSIDIAN_CLI_CACHE="no"
    return 1
  fi
  # A running app resolves a vault; a closed app fails here.
  if obsidian vault >/dev/null 2>&1 && [[ -n "$(obsidian vault 2>/dev/null)" ]]; then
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
  # daily:path is vault-relative to the daily-notes folder; join with the dir.
  echo "$OBSIDIAN_DAILY_NOTES/$rel"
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
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `bash plugins/obsidian-skills/hooks/obsidian/test.sh`
Expected: `Results: N passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add plugins/obsidian-skills/hooks/obsidian/lib.sh plugins/obsidian-skills/hooks/obsidian/test.sh
git commit --signoff -m "feat(obsidian): add CLI detection and capability helpers"
```

---

### Task 2: Enrich resolve.sh with CLI fields

**Goal:** `resolve.sh` emits `cliAvailable` (bool) and `dailyNotePathCli` (absolute path or empty), without breaking the existing fields.

**Files:**
- Modify: `plugins/obsidian-skills/hooks/obsidian/resolve.sh`
- Test: `plugins/obsidian-skills/hooks/obsidian/test.sh`

**Acceptance Criteria:**
- [ ] With CLI available, `resolve.sh` output has `cliAvailable: true` and a non-empty `dailyNotePathCli`.
- [ ] With CLI unavailable, `cliAvailable: false` and `dailyNotePathCli: ""`, and the existing `dailyNotePath` is still populated.
- [ ] All existing JSON fields remain present and unchanged.

**Verify:** `bash plugins/obsidian-skills/hooks/obsidian/test.sh` → `Results: N passed, 0 failed`

**Steps:**

- [ ] **Step 1: Write failing test for resolve.sh CLI fields**

Add to `test.sh` before the final results block:

```bash
# --- Test resolve.sh CLI fields ---
echo "=== resolve.sh CLI fields ==="

RESOLVE="$SCRIPT_DIR/resolve.sh"

# CLI unavailable: empty PATH for obsidian
out=$(PATH="/usr/bin:/bin" bash "$RESOLVE" "$HOME/Downloads" 2>/dev/null || echo '{}')
cli_avail=$(echo "$out" | jq -r '.cliAvailable // "MISSING"')
assert_eq "cliAvailable false without CLI" "false" "$cli_avail"
cli_daily=$(echo "$out" | jq -r '.dailyNotePathCli // "MISSING"')
assert_eq "dailyNotePathCli empty without CLI" "" "$cli_daily"
fallback_daily=$(echo "$out" | jq -r '.dailyNotePath // "MISSING"')
assert_not_empty "dailyNotePath fallback still populated" "$fallback_daily"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash plugins/obsidian-skills/hooks/obsidian/test.sh`
Expected: FAIL — `cliAvailable` is `MISSING` (field not emitted yet).

- [ ] **Step 3: Add CLI fields to resolve.sh**

In `plugins/obsidian-skills/hooks/obsidian/resolve.sh`, after the `DAILY_NOTE_PATH` / `VAULT_NAME` block (currently lines 45-46), add:

```bash
CLI_AVAILABLE=false
DAILY_NOTE_PATH_CLI=""
if obsidian_cli_available; then
  CLI_AVAILABLE=true
  DAILY_NOTE_PATH_CLI=$(obsidian_daily_path || true)
fi
```

Then extend the `jq -n` invocation: add two `--arg` lines after the existing `--arg remoteUrl` line —

```bash
  --arg cliAvailable "$CLI_AVAILABLE" \
  --arg dailyNotePathCli "$DAILY_NOTE_PATH_CLI" \
```

— and add these two keys inside the JSON object body (after `remoteUrl: $remoteUrl`). Note `cliAvailable` must be a JSON boolean, so convert the string:

```bash
    remoteUrl: $remoteUrl,
    cliAvailable: ($cliAvailable == "true"),
    dailyNotePathCli: $dailyNotePathCli
```

- [ ] **Step 4: Run test to verify it passes**

Run: `bash plugins/obsidian-skills/hooks/obsidian/test.sh`
Expected: `Results: N passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add plugins/obsidian-skills/hooks/obsidian/resolve.sh plugins/obsidian-skills/hooks/obsidian/test.sh
git commit --signoff -m "feat(obsidian): emit cliAvailable and dailyNotePathCli from resolve"
```

---

### Task 3: Update reference doc with CLI contract

**Goal:** Document the CLI capability layer, the enriched JSON schema, and the fallback rule in the shared reference so all skills point at one source of truth.

**Files:**
- Modify: `plugins/obsidian-skills/references/obsidian-vault.md`

**Acceptance Criteria:**
- [ ] Reference documents `cliAvailable` and `dailyNotePathCli` JSON fields.
- [ ] Reference documents the five helper functions and the "gate then fall back" rule.
- [ ] Reference states CLI requires the app running + CLI mode enabled.

**Verify:** `grep -c 'cliAvailable\|dailyNotePathCli\|obsidian_search\|obsidian_daily_append' plugins/obsidian-skills/references/obsidian-vault.md` → `4` or more

**Steps:**

- [ ] **Step 1: Add a CLI section to the reference**

In `plugins/obsidian-skills/references/obsidian-vault.md`, after the `## Config Resolution` section (after line 5), insert:

```markdown
## CLI Capability Layer

When the Obsidian app is running and CLI mode is enabled (Settings → General → Command Line Interface), `resolve.sh` reports `cliAvailable: true` and a `dailyNotePathCli` resolved from the user's actual daily-notes config. When the app is closed or CLI mode is off, `cliAvailable` is `false`, `dailyNotePathCli` is empty, and skills fall back to filesystem behavior using `dailyNotePath`.

Helper functions in `lib.sh` (each gates on `obsidian_cli_available` and returns non-zero when unavailable, signalling the caller to fall back):

- `obsidian_search <query>` — JSON array of vault-relative paths matching content. Spans the whole vault; filter to a project by `projectDir` prefix.
- `obsidian_daily_path` — absolute path to today's daily note per the user's config.
- `obsidian_daily_append <content>` — heading-aware append to `## Claude Activity` in the daily note.
- `obsidian_backlinks <file>` / `obsidian_tags` — graph queries as JSON.

**Rule:** Prefer the CLI when `cliAvailable` is true; otherwise use the documented filesystem fallback. Never let a skill hard-fail because the CLI is absent.
```

- [ ] **Step 2: Verify**

Run: `grep -c 'cliAvailable\|dailyNotePathCli\|obsidian_search\|obsidian_daily_append' plugins/obsidian-skills/references/obsidian-vault.md`
Expected: `4` or more.

- [ ] **Step 3: Commit**

```bash
git add plugins/obsidian-skills/references/obsidian-vault.md
git commit --signoff -m "docs(obsidian): document CLI capability layer in reference"
```

---

### Task 4: Add content search and graph queries to obsidian-context

**Goal:** `obsidian-context` uses `obsidian_search` for content matching and surfaces backlinks/tags, with the current folder-name `find` as fallback.

**Files:**
- Modify: `plugins/obsidian-skills/skills/obsidian-context/SKILL.md`

**Acceptance Criteria:**
- [ ] SKILL.md documents `cliAvailable`/`dailyNotePathCli` in its JSON schema block.
- [ ] Adds a resolution step using `obsidian_search` (filtered to `projectDir`) when CLI is available, falling back to the existing folder-name match.
- [ ] Documents surfacing backlinks/tags for the resolved project when CLI is available.
- [ ] `allowed-tools` permits the CLI: `Bash(obsidian:*)`.

**Verify:** `grep -c 'obsidian_search\|obsidian search\|cliAvailable\|backlinks' plugins/obsidian-skills/skills/obsidian-context/SKILL.md` → `3` or more

**Steps:**

- [ ] **Step 1: Add CLI to allowed-tools**

In the frontmatter `allowed-tools` list of `plugins/obsidian-skills/skills/obsidian-context/SKILL.md`, add a line:

```yaml
  - Bash(obsidian:*)
```

- [ ] **Step 2: Add the two new JSON fields to the schema block**

In the JSON schema code block under `## Config Resolution`, add before the closing brace (after the `"today"` line):

```json
  "today": "YYYY-MM-DD",  // today's date
  "cliAvailable": true,    // whether the Obsidian CLI resolves a vault (app running + CLI mode on)
  "dailyNotePathCli": "..."// CLI-resolved daily note path, empty if cliAvailable is false
```

- [ ] **Step 3: Insert a content-search step in the resolution logic**

In `## Step 1: Determine Which Project to Load`, replace the "Resolution order" list with a version that adds CLI search as a step. Find:

```markdown
Resolution order (stop at first match):
1. Check `projectMappings` values for a case-insensitive match
2. Check `projectMappings` keys for a case-insensitive match
3. Search for a folder name match under `{vault}/{projectsRoot}` (recursive, case-insensitive)
4. No match → list available project folders and ask the user to clarify
```

Replace with:

```markdown
Resolution order (stop at first match):
1. Check `projectMappings` values for a case-insensitive match
2. Check `projectMappings` keys for a case-insensitive match
3. Search for a folder name match under `{vault}/{projectsRoot}` (recursive, case-insensitive)
4. **If `cliAvailable` is true and the request reads as a topic, not a folder** (e.g. "what do we know about JWKS"), run `obsidian search query="<topic>" format=json` and present the matching notes. To scope to one project, filter the returned paths to those beginning with the project's vault-relative path. This finds notes by *content*, which the folder-name match in step 3 cannot.
5. No match → list available project folders and ask the user to clarify
```

- [ ] **Step 4: Add a graph-context subsection to Step 3**

In `## Step 3: Summarize`, after the existing bullet list ("How many notes were loaded" etc.), add:

```markdown
When `cliAvailable` is true, also surface graph context for the resolved project:
- Run `obsidian backlinks path="<project-vault-relative-note>" format=json` for the project's main note(s) to list what links *into* this project.
- Run `obsidian tags format=json` and mention tags relevant to the project.

These are real graph queries — include them only when the CLI is available; otherwise skip silently (the folder-name flow still works).
```

- [ ] **Step 5: Verify**

Run: `grep -c 'obsidian_search\|obsidian search\|cliAvailable\|backlinks' plugins/obsidian-skills/skills/obsidian-context/SKILL.md`
Expected: `3` or more.

- [ ] **Step 6: Commit**

```bash
git add plugins/obsidian-skills/skills/obsidian-context/SKILL.md
git commit --signoff -m "feat(obsidian-context): add CLI content search and graph queries"
```

---

### Task 5: Use CLI daily-note append in obsidian-wrap-up

**Goal:** `wrap-up` writes `## Claude Activity` bullets via the CLI when available (using `dailyNotePathCli` to locate and `obsidian daily:append`), falling back to the existing file I/O. Session files/index stay on file I/O.

**Files:**
- Modify: `plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md`

**Acceptance Criteria:**
- [ ] SKILL.md documents `cliAvailable`/`dailyNotePathCli` in its JSON schema block.
- [ ] Step 2 (daily note) prefers the CLI append when `cliAvailable`, with the heading-aware behavior, and falls back to file I/O otherwise.
- [ ] Session file and session index steps are unchanged (still file I/O).
- [ ] `allowed-tools` permits `Bash(obsidian:*)`.

**Verify:** `grep -c 'cliAvailable\|daily:append\|dailyNotePathCli' plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md` → `3` or more

**Steps:**

- [ ] **Step 1: Add CLI to allowed-tools**

In the frontmatter `allowed-tools` of `plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md`, add:

```yaml
  - Bash(obsidian:*)
```

- [ ] **Step 2: Add the two new JSON fields to the schema block**

In the JSON schema code block under `## Config Resolution`, add after the `"remoteUrl"` line:

```json
  "remoteUrl": "...",      // HTTPS URL of git remote origin (empty if no remote)
  "cliAvailable": true,    // whether the Obsidian CLI resolves a vault (app running + CLI mode on)
  "dailyNotePathCli": "..."// CLI-resolved daily note path, empty if cliAvailable is false
```

- [ ] **Step 3: Rewrite Step 2's append logic to prefer the CLI**

In `## Step 2: Update the Daily Note`, replace the existing `**Append logic:**` paragraph with:

```markdown
**Append logic:**

- **If `cliAvailable` is true:** Run `obsidian daily:read` to check whether `## Claude Activity` already exists. Then run `obsidian daily:append content="..."` with your bullets. If the section did not already exist, prepend a `## Claude Activity` line to the content so the first append creates the section. This uses the user's real daily-notes config (date format, folder, template) via `dailyNotePathCli`, and the append is atomic.
- **If `cliAvailable` is false:** Use the filesystem path. Read the daily note at `dailyNotePath` first. If `## Claude Activity` exists, append new bullets after the last line in that section (before the next `##` or EOF). If it doesn't exist, add the section at the end. Never duplicate the heading.
```

- [ ] **Step 4: Verify**

Run: `grep -c 'cliAvailable\|daily:append\|dailyNotePathCli' plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md`
Expected: `3` or more.

- [ ] **Step 5: Commit**

```bash
git add plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md
git commit --signoff -m "feat(obsidian-wrap-up): prefer CLI daily-note append when available"
```

---

### Task 6: Switch standup to resolve.sh + CLI daily-note reads

**Goal:** `standup` consumes `resolve.sh` JSON (instead of reading `~/.claude/obsidian.json` directly) and uses `daily:path`/`daily:read` for the lookback note when the CLI is available, falling back to the constructed path.

**Files:**
- Modify: `plugins/obsidian-skills/skills/standup/SKILL.md`

**Acceptance Criteria:**
- [ ] Step 1 uses `resolve.sh` for config (matching the other skills) instead of reading `~/.claude/obsidian.json`.
- [ ] Step 3 reads the lookback daily note via the CLI when `cliAvailable`, otherwise via the filesystem path.
- [ ] The lookback-date logic (Monday→Friday etc.) is unchanged.
- [ ] `allowed-tools` permits `Bash(obsidian:*)` and the resolve.sh script.

**Verify:** `grep -c 'resolve.sh\|cliAvailable\|daily:read' plugins/obsidian-skills/skills/standup/SKILL.md` → `2` or more

**Steps:**

- [ ] **Step 1: Update allowed-tools**

In the frontmatter `allowed-tools` of `plugins/obsidian-skills/skills/standup/SKILL.md`, add:

```yaml
  - Bash(obsidian:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
```

- [ ] **Step 2: Replace Step 1 (config loading) to use resolve.sh**

Replace the entire `## Step 1: Load Obsidian Config` section with:

```markdown
## Step 1: Load Obsidian Config

Run `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh` to get resolved paths as JSON (same contract as the other Obsidian skills). The fields you need here:

- `vault`, `dailyNotes` — vault root and daily-notes folder
- `cliAvailable` — whether the Obsidian CLI can be used
- `today` — today's date

**If `resolve.sh` returns `{}` (empty object), stop** and tell the user to run `/obsidian-setup` — this skill can't find the vault without it.

The daily notes path is `{vault}/{dailyNotes}/YYYY-MM-DD.md` for the filesystem fallback.
```

- [ ] **Step 3: Update Step 3 to use the CLI for reading the lookback note**

In `## Step 3: Read Yesterday's Daily Note`, replace the first paragraph ("Read the daily note for the lookback date...") with:

```markdown
Read the daily note for the lookback date.

- **If `cliAvailable` is true:** the CLI cannot read an arbitrary past date directly, so read the file at `{vault}/{dailyNotes}/{lookback_date}.md` with the Read tool. (The CLI's `daily:*` commands target today's note; for a specific past date, the filesystem path is correct and the folder/format already came from the user's config via `dailyNotes`.)
- **Otherwise:** read the same path with the Read tool.

Pull content from the **entire file** — all sections, all bullets. This is the raw material for the Yesterday section.
```

- [ ] **Step 4: Verify**

Run: `grep -c 'resolve.sh\|cliAvailable\|daily:read' plugins/obsidian-skills/skills/standup/SKILL.md`
Expected: `2` or more.

- [ ] **Step 5: Commit**

```bash
git add plugins/obsidian-skills/skills/standup/SKILL.md
git commit --signoff -m "refactor(standup): use resolve.sh config and honor daily-note config"
```

---

### Task 7: Add CLI-mode detection nudge to obsidian-setup

**Goal:** After writing config, `obsidian-setup` checks whether the CLI resolves a vault and, if not, nudges the user to enable CLI mode (kept optional).

**Files:**
- Modify: `plugins/obsidian-skills/skills/obsidian-setup/SKILL.md`

**Acceptance Criteria:**
- [ ] Step 6 detects CLI availability and prints an enable-CLI-mode nudge when it's off.
- [ ] The nudge names the exact setting path: Settings → General → Command Line Interface.
- [ ] Wording makes clear CLI mode is optional (skills work without it).
- [ ] `allowed-tools` permits `Bash(obsidian:*)`.

**Verify:** `grep -c 'Command Line Interface\|obsidian vault\|optional' plugins/obsidian-skills/skills/obsidian-setup/SKILL.md` → `2` or more

**Steps:**

- [ ] **Step 1: Add CLI to allowed-tools**

In the frontmatter `allowed-tools` of `plugins/obsidian-skills/skills/obsidian-setup/SKILL.md`, add:

```yaml
  - Bash(obsidian:*)
```

- [ ] **Step 2: Add a CLI-mode check to Step 6**

In `## Step 6: Verify and Confirm`, after the `jq empty` verification block, add:

```markdown
### Optional: CLI mode

The Obsidian CLI makes the skills smarter (vault-wide content search, accurate daily-note resolution, graph queries). It is **optional** — every skill falls back to direct file access without it.

Check whether it's available:

```bash
command -v obsidian >/dev/null 2>&1 && obsidian vault >/dev/null 2>&1 && echo "CLI_OK" || echo "CLI_OFF"
```

- **CLI_OK** → tell the user CLI mode is active; the skills will use it automatically.
- **CLI_OFF** → nudge them (don't block): "For smarter search and daily-note handling, open Obsidian → Settings → General → Command Line Interface and enable it. The skills work without it, but it makes them better."
```

- [ ] **Step 3: Verify**

Run: `grep -c 'Command Line Interface\|obsidian vault\|optional' plugins/obsidian-skills/skills/obsidian-setup/SKILL.md`
Expected: `2` or more.

- [ ] **Step 4: Commit**

```bash
git add plugins/obsidian-skills/skills/obsidian-setup/SKILL.md
git commit --signoff -m "feat(obsidian-setup): detect and nudge for optional CLI mode"
```

---

### Task 8: Document CLI mode in README

**Goal:** README explains optional CLI mode — what it adds and how to enable it.

**Files:**
- Modify: `README.md`

**Acceptance Criteria:**
- [ ] A "CLI mode (optional)" subsection exists explaining the benefits and the enable path.
- [ ] The Requirements section mentions the CLI as optional.

**Verify:** `grep -c 'Command Line Interface\|CLI mode' README.md` → `2` or more

**Steps:**

- [ ] **Step 1: Add a CLI-mode subsection after "How it works"**

In `README.md`, after the `## How it works` paragraph (after line 19), insert:

```markdown
## CLI mode (optional)

If you have the Obsidian app open with CLI mode enabled (**Settings → General → Command Line Interface**), the skills use the [Obsidian CLI](https://help.obsidian.md) for vault-wide content search, daily-note resolution that honors your daily-notes plugin config (date format, folder, template), and graph queries (backlinks, tags). This is entirely optional — when the app is closed or CLI mode is off, the skills fall back to reading and writing your vault files directly, exactly as before.
```

- [ ] **Step 2: Note the CLI in Requirements**

In `README.md`, in the `## Requirements` list, add a line after the `jq` bullet:

```markdown
- (Optional) The Obsidian CLI with CLI mode enabled, for smarter search and daily-note handling
```

- [ ] **Step 3: Verify**

Run: `grep -c 'Command Line Interface\|CLI mode' README.md`
Expected: `2` or more.

- [ ] **Step 4: Commit**

```bash
git add README.md
git commit --signoff -m "docs(readme): document optional Obsidian CLI mode"
```

---

### Task 9: Bump plugin and marketplace versions

**Goal:** Bump the version to reflect the new capability across the Claude Code and Codex manifests and the marketplace entry.

**Files:**
- Modify: `plugins/obsidian-skills/.claude-plugin/plugin.json`
- Modify: `plugins/obsidian-skills/.codex-plugin/plugin.json`
- Modify: `.claude-plugin/marketplace.json`

(`.agents/plugins/marketplace.json` carries no `version` field — it references the plugin whose `.codex-plugin/plugin.json` holds the version — so it is intentionally not touched.)

**Acceptance Criteria:**
- [ ] All three version-bearing manifests reflect a new minor version (`1.2.0`) consistently.

**Verify:** `grep -rh '"version"' plugins/obsidian-skills/.claude-plugin/plugin.json plugins/obsidian-skills/.codex-plugin/plugin.json .claude-plugin/marketplace.json` → all show `1.2.0`

**Steps:**

- [ ] **Step 1: Confirm current versions and exact paths**

Run: `grep -rn '"version"' plugins/obsidian-skills/.claude-plugin/plugin.json plugins/obsidian-skills/.codex-plugin/plugin.json .claude-plugin/marketplace.json`
Expected: each currently shows `1.1.0`.

- [ ] **Step 2: Bump each to 1.2.0**

In each of the three files, change `"version": "1.1.0"` to `"version": "1.2.0"`.

- [ ] **Step 3: Verify**

Run: `grep -rh '"version"' plugins/obsidian-skills/.claude-plugin/plugin.json plugins/obsidian-skills/.codex-plugin/plugin.json .claude-plugin/marketplace.json`
Expected: all show `1.2.0`.

- [ ] **Step 4: Commit**

```bash
git add plugins/obsidian-skills/.claude-plugin/plugin.json plugins/obsidian-skills/.codex-plugin/plugin.json .claude-plugin/marketplace.json
git commit --signoff -m "chore(plugin): bump version to 1.2.0 for CLI integration"
```

---

## Notes for the implementer

- Run all commands from the repo root: `/Users/jon.whitcraft/Projects/h2ik/obsidian-skills`.
- The live `obsidian` CLI is on PATH and the app is running, so manual end-to-end checks of search/daily commands are possible beyond the stubbed unit tests.
- The local `~/.claude` copies of these skills are a separate, older checkout — do not edit them; all work is under `plugins/obsidian-skills/`.
- Per project convention, every commit uses `--signoff` and Conventional Commits.
