---
name: obsidian-context
description: Load Obsidian project notes into the current session for cross-project knowledge sharing. The SessionStart hook already loads the current project's notes automatically — this skill is for pulling in notes from OTHER projects, or reloading the current project if context was compacted. Use when the user says "load obsidian context", "what do we know about Houston", "pull up the Cosmo notes", "what have we done on X", or explicitly /obsidian-context. Also trigger when the user references another project and seems to need background on it, or asks to refresh project context.
author: Jon Whitcraft
version: 1.0.0
allowed-tools:
  - Read
  - Bash(ls:*)
  - Bash(jq:*)
  - Bash(find:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
  - Bash(obsidian:*)
  - Glob
  - AskUserQuestion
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
  "today": "YYYY-MM-DD",   // today's date
  "cliAvailable": true,    // whether the Obsidian CLI resolves a vault (app running + CLI mode on)
  "dailyNotePathCli": "..."// CLI-resolved daily note path, empty if cliAvailable is false
}
```

Use these paths directly — no manual config reading or tilde expansion needed.

**If `resolve.sh` returns `{}` (empty object), the config is missing or invalid.** Stop and tell the user to run `/obsidian-setup` (or the `obsidian-setup` skill) to point this plugin at their vault — none of the Obsidian skills work until that exists.

For cross-project loading, pass the target project's path instead of `$PWD`.

See `../../references/obsidian-vault.md` for wikilink format and safety rules.

## Why This Matters

This is the cross-project knowledge bridge. A Claude instance working on Cosmo can pull in Houston's design decisions without the user having to explain everything again. The SessionStart hook handles the current project automatically — this skill fills the gaps.

## Step 1: Determine Which Project to Load

The user may provide:
- **No argument:** Reload context for the current project (resolve cwd)
- **A project name:** e.g., `/obsidian-context Houston` or "what do we know about Cosmo"
- **A path fragment:** e.g., `devops/houston`

Resolution order (stop at first match):
1. Check `projectMappings` values for a case-insensitive match
2. Check `projectMappings` keys for a case-insensitive match
3. Search for a folder name match under `{vault}/{projectsRoot}` (recursive, case-insensitive)
4. **If `cliAvailable` is true and the request reads as a topic, not a folder** (e.g. "what do we know about JWKS"), run `obsidian search query="<topic>" format=json` and present the matching notes. To scope to one project, pass `path="<project-vault-relative-path>"` to limit results server-side (e.g. `obsidian search query="<topic>" path="Projects/devops/Houston" format=json`). This finds notes by *content*, which the folder-name match in step 3 cannot.
5. No match → list available project folders and ask the user to clarify

## Step 2: Read Project Notes

1. Find all `.md` files in the resolved project folder (top-level only — subdirectories may be sub-projects)
2. Read each file using the Read tool
3. Check for a `tech-debt/` subdirectory. If it exists, read **only** `tech-debt/tech-debt.md` (the generated index). The item notes stay unread — the index already carries every title, status, priority, and age, and the bodies are long. Read an individual item only when the user asks about that specific piece of debt.
4. Check for a `sessions/` subdirectory. If it exists:
   - Read `sessions/sessions.md` (the Folder Notes index)
   - Find the 3 most recent `.md` files in `sessions/` by modification time (excluding `sessions.md`). Use `ls -t` on the directory to sort by mtime.
   - Read each of those session files
5. Present top-level notes first, then tech debt, then sessions grouped under their own heading:

```
## Obsidian Context: devops/Houston

### design-decisions.md
[content]

### tech-debt/tech-debt.md (index)
[index content — open items with priority and age, plus closed count]

### Sessions

#### sessions/sessions.md (index)
[index content — wikilinks to all sessions]

#### sessions/2026-03-30-handlebars-vuln.md
[content]

#### sessions/2026-03-19-ruby-upgrade.md
[content]
```

If a top-level `session-log.md` exists (legacy), still include it under the top-level notes. It will naturally age out as new sessions go to `sessions/`.

## Step 3: Summarize

After presenting the raw content, briefly note:
- How many notes were loaded
- Key topics covered
- Cross-project wikilinks found (these signal related projects)

When `cliAvailable` is true, also surface graph context for the resolved project:
- Run `obsidian backlinks path="<project-vault-relative-note>" format=json` for the project's main note(s) to list what links *into* this project.
- Run `obsidian tags format=json` and mention tags relevant to the project.

These are real graph queries — include them only when the CLI is available; otherwise skip silently (the folder-name flow still works).

When displaying file paths in the summary heading or notes listing, format them as clickable `obsidian://` URIs:

**URI format:** `obsidian://open?vault={vaultName}&file={relative_path}`

Where `{relative_path}` is the file path relative to the vault root (URL-encoded if it contains spaces).

Example heading:
```
## Obsidian Context: [devops/Houston](obsidian://open?vault=Brain&file=Projects%2Fdevops%2FHouston)
```

If the project folder doesn't exist:
```
No Obsidian notes found for [project]. The folder will be created when you first use /wrap-up or /obsidian-note in that project.
```
