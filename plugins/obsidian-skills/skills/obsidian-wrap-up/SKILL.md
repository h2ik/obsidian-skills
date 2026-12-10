---
name: wrap-up
description: End-of-session summary that persists what was accomplished to the Obsidian vault. Writes brief bullets to the daily note (## Claude Activity) and a detailed session entry to the project's sessions/ folder. Use whenever the user signals they're done — "wrap up", "wrap it up", "done for now", "that's it for today", "end of session", "I'm done", "let's call it", or explicitly /wrap-up. Also trigger if the user asks to log or summarize what was done this session.
author: Jon Whitcraft
version: 1.1.0
allowed-tools:
  - Read
  - Write
  - Edit
  - Bash(date:*)
  - Bash(ls:*)
  - Bash(mkdir:*)
  - Bash(jq:*)
  - Bash(grep:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
  - Bash(obsidian:*)
  - Glob
  - Grep
---

## Config Resolution

Run `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh` to get all resolved paths as JSON:

```json
{
  "vault": "...",          // expanded vault root
  "vaultName": "...",     // vault folder name (e.g., "Brain") — used in obsidian:// URIs
  "dailyNotes": "...",    // daily notes directory
  "projectsRoot": "...",  // projects root directory
  "projectDir": "...",    // resolved project folder (empty if not under ~/Projects/)
  "projectDisplay": "...",// display name (e.g., "devops/Houston")
  "dailyNotePath": "...", // today's daily note path
  "sessionsDir": "...",   // project sessions directory
  "today": "YYYY-MM-DD",  // today's date
  "remoteUrl": "...",      // HTTPS URL of git remote origin (empty if no remote)
  "cliAvailable": true,    // whether the Obsidian CLI resolves a vault (app running + CLI mode on)
  "dailyNotePathCli": "..."// CLI-resolved daily note path, empty if cliAvailable is false
}
```

Use these paths directly — no manual config reading or tilde expansion needed.

**If `resolve.sh` returns `{}` (empty object), the config is missing or invalid.** Stop and tell the user to run `/obsidian-setup` (or the `obsidian-setup` skill) to point this plugin at their vault — none of the Obsidian skills work until that exists.

See `../../references/obsidian-vault.md` for wikilink format and safety rules.

## Why This Matters

Future Claude instances load the session log on startup. The daily note is the user's personal record of what happened. Both need to be concise, accurate, and wikilinked so Obsidian's graph view connects the dots across projects.

## Session ID

Each session gets exactly one session note. The note is identified by its `claude_session` frontmatter value, the **session ID**:

- **Manual run:** the session ID is `${CLAUDE_SESSION_ID}`.
- **Auto Mode:** the session ID is the "Original session ID" in the prompt. Never use the ID of the headless fork itself.

A second run in the same session (manual or auto) updates the same note. It does not make a new one.

## Auto Mode

Auto Mode is active when the prompt says "Auto Mode" and gives an "Original session ID". The `auto-wrap-up` hooks start it in a headless fork of the session when the session is idle or ends.

In Auto Mode:

- **Ask no questions.** Nobody is there to answer. Do not wait for input.
- **Nothing to log → stop.** If the session has no files changed, no commits, no decisions, and no findings, write nothing.
- **Output one line only**, instead of the Step 4 confirmation: `auto wrap-up: <vault-relative session file path>` or `auto wrap-up: skipped: nothing to log`.
- Do all the other steps the same as a manual run, with the find-or-replace rules below.

## MR/PR Reference Linking

When `remoteUrl` is non-empty, convert merge request and pull request references into markdown links in **all** written content (daily note bullets, session files):

- **GitLab MRs:** `!123` → `[!123]({remoteUrl}/-/merge_requests/123)`
- **GitHub PRs:** `#123` → `[#123]({remoteUrl}/pull/123)`

Detect the platform from the `remoteUrl`:
- Contains `gitlab` → GitLab format
- Contains `github` → GitHub format
- Otherwise → skip linking

Only match bare `!NNN` or `#NNN` patterns (preceded by whitespace or start-of-line, not already inside a markdown link). This ensures references in the session notes become clickable links back to the source.

## Step 1: Review the Session

Scan the conversation for:
- What was accomplished (commits, files changed, features built, bugs fixed)
- Key decisions and their reasoning
- Problems encountered and how they were resolved
- Other projects referenced or affected

Be honest about what actually happened — don't inflate or omit.

## Step 2: Update the Daily Note

Path: `{vault}/{dailyNotes}/YYYY-MM-DD.md` — create if missing.

Append brief wikilinked bullets under `## Claude Activity`. The wikilink target is the session file (not the project root); the display text is the project short name:

```markdown
## Claude Activity
- [[Projects/devops/Houston/sessions/YYYY-MM-DD-<slug>|Houston]]: Fixed JWKS token validation, updated cert rotation logic
- [[Projects/devops/Cosmo/sessions/YYYY-MM-DD-<slug>|Cosmo]]: Reviewed design spec for SSO integration
```

If cwd is not under `~/Projects/`, write a generic bullet without a project link.

**Replace before append.** Find or name the session file first (Steps 3-pre to 3b), so you know its path. Then read today's daily note (`dailyNotePathCli` if it is set, otherwise `dailyNotePath`). If a bullet in `## Claude Activity` already links to this session file, replace that one line with the Edit tool on the filesystem path, and do not append. (`obsidian daily:append` cannot replace a line.)

- Edit **today's** daily note only. Never edit or remove a bullet in a past daily note.
- A session that runs past midnight gets one bullet on each day that it was active. All of these bullets link to the same session file. The bullet for a later day describes the work of that day, not the full session.

If no bullet links to this session file, append with the logic below.

**Append logic:**

- **If `cliAvailable` is true:** Run `obsidian daily:read` to check whether `## Claude Activity` already exists. Then run `obsidian daily:append content="..."` with your bullets. If the section did not already exist, prepend a `## Claude Activity` line to the content so the first append creates the section. The CLI targets today's daily note resolved from the user's real daily-notes config (date format, folder, template) — `dailyNotePathCli` is where it lands — and the append is atomic.
- **If `cliAvailable` is false:** Use the filesystem path. Read the daily note at `dailyNotePath` first. If `## Claude Activity` exists, append new bullets after the last line in that section (before the next `##` or EOF). If it doesn't exist, add the section at the end. Never duplicate the heading.

## Step 3: Update the Project Session Log

Skip if no project was resolved.

### 3-pre: Find the existing note for this session

Search `sessionsDir` for a file that has the line `claude_session: <session ID>` (see "Session ID"), for example with Grep. If a file matches:

- Use that file. Keep its filename and its slug, even if the focus of the session changed.
- Skip 3a and 3b.
- In 3c, rewrite the whole file so that it covers the full session up to now. Keep the frontmatter.

If no file matches, continue with 3a.

### 3a: Generate a session slug

From your Step 1 analysis, derive a 2-4 word kebab-case slug that captures the primary accomplishment. The slug becomes the filename — it should be scannable in a file list.

Good slugs: `ruby-upgrade`, `handlebars-vuln`, `sso-design-review`, `ci-pipeline-fix`
Bad slugs: `session-2026-03-30`, `various-updates`, `work`, `changes`

Rules:
- Lowercase, words joined by hyphens
- 2-4 words — specific enough to distinguish from other sessions
- Derived from the main thing that happened, not a generic label

Use today's date (from system context) for the `YYYY-MM-DD` portion.

### 3b: Check for filename conflicts

Use Glob to check if `{project_folder}/sessions/YYYY-MM-DD-<slug>*.md` already exists. If a match is found, append a counter: `YYYY-MM-DD-<slug>-2.md`, `YYYY-MM-DD-<slug>-3.md`, etc.

### 3c: Write the session file

Path: `{project_folder}/sessions/YYYY-MM-DD-<slug>.md`

Create the `sessions/` directory if it does not exist (`mkdir -p`).

Write the session entry as a standalone file. The file starts with the `claude_session` frontmatter (see "Session ID"):

```markdown
---
claude_session: <session ID>
---
## YYYY-MM-DD: Short description matching the slug

**What was done:**
- Fixed JWKS token validation edge case for expired certs
- Updated cert rotation to use 90-day window

**Key decisions:**
- Chose to validate against both primary and backup JWKS endpoints

**Related:** [[Projects/devops/Cosmo|Cosmo]] SSO integration depends on this fix
```

- Only include **Key decisions** if decisions were actually made
- Only include **Related** if other projects were referenced

### 3d: Update the session index

Path: `{project_folder}/sessions/sessions.md`

This is the Folder Notes base note for the `sessions/` folder. Create it if it does not exist.

**Prepend** a wikilink entry to the top of the file (new entries go first, reverse chronological):

```markdown
- [[sessions/YYYY-MM-DD-<slug>|YYYY-MM-DD: Short description]]
```

If the file is new, just write the single entry. If it exists, use the Read tool to read it first. Check whether an entry for this session file already exists (avoid duplicates if wrap-up runs twice). If not present, use Write to output the new line followed by the existing content. If it is present but its short description changed, replace that one line with Edit. Do not move it.

## Step 4: Confirm

Display all paths as clickable `obsidian://` URIs so the user can open them directly in Obsidian.

**URI format:** `obsidian://open?vault={vaultName}&file={relative_path}`

Where `{relative_path}` is the file path relative to the vault root (URL-encoded if it contains spaces).

Example:
```
Session wrapped up:
- Daily note: [Daily Notes/2026-03-30.md](obsidian://open?vault=Brain&file=Daily%20Notes%2F2026-03-30.md)
- Session file: [Projects/devops/Houston/sessions/2026-03-30-handlebars-vuln.md](obsidian://open?vault=Brain&file=Projects%2Fdevops%2FHouston%2Fsessions%2F2026-03-30-handlebars-vuln.md)
- Session index: [Projects/devops/Houston/sessions/sessions.md](obsidian://open?vault=Brain&file=Projects%2Fdevops%2FHouston%2Fsessions%2Fsessions.md)
```
