---
name: obsidian-note
description: Save a note to the Obsidian vault for the current project. Captures decisions, gotchas, architecture notes, or anything the user wants to persist across sessions. Use when the user says "remember this", "save this to obsidian", "note this", "save that", "write that down", "don't forget", "that's important", or explicitly /obsidian-note. Also trigger when the user shares a key decision or discovery and wants it captured, even if they don't say "obsidian" explicitly — the intent to persist knowledge is the signal.
author: Jon Whitcraft
version: 1.0.0
allowed-tools:
  - Read
  - Write
  - Edit
  - Bash(date:*)
  - Bash(ls:*)
  - Bash(mkdir:*)
  - Bash(jq:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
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
  "today": "YYYY-MM-DD"   // today's date
}
```

Use these paths directly — no manual config reading or tilde expansion needed.

**If `resolve.sh` returns `{}` (empty object), the config is missing or invalid.** Stop and tell the user to run `/obsidian-setup` (or the `obsidian-setup` skill) to point this plugin at their vault — none of the Obsidian skills work until that exists.

See `../../references/obsidian-vault.md` for wikilink format and safety rules.

## Why This Matters

Notes saved here are loaded into future Claude sessions automatically via the SessionStart hook. A decision captured now saves 10 minutes of re-discovery later. Write for the future reader — a Claude instance with zero context about this conversation.

## Step 1: Determine What to Save

Extract from the user's message or conversation context:
- The content to save
- Any specific file name or topic the user mentioned

If the user said something like "remember that we chose X over Y because Z", capture both the decision and the reasoning. Context ages poorly — be specific.

## Step 2: Determine Where to Save

Resolve the project folder from cwd. Then decide on the file:

1. **User specified a filename** → use it
2. **Project folder exists with .md files** → list them. If the content fits naturally into an existing file (e.g., a decision belongs in `design-decisions.md`), suggest appending
3. **Ambiguous** → ask the user ONE question:
   - "Save as a new note, or append to an existing file?" with the options listed
   - Suggest a descriptive filename if creating new (e.g., `design-decisions.md`, `gotchas.md`, `architecture.md`)
4. **No project (cwd not under `~/Projects/`)** → list available project folders under `{vault}/{projectsRoot}` and ask which one

Don't over-ask. If the intent is clear, just do it.

**Deferred work belongs to the `tech-debt` skill, not here.** If the content is a known-imperfect thing left unfixed on purpose — a shortcut taken, a cleanup punted, a "we should really fix this eventually" — stop and use `tech-debt` instead. It writes one note per item under `tech-debt/` with status and priority so the item can be tracked and closed, which appending prose to a general note cannot do.

## Step 3: Write the Note

- Create the project folder if it doesn't exist (`mkdir -p`)
- Read the target file first if it exists, then append
- Use wikilinks for cross-project references: `[[Projects/devops/Houston|Houston]]`
- Write concise, factual prose. The reader is a future Claude or the user scanning notes in Obsidian.

## Step 4: Confirm

Display the saved file as a clickable `obsidian://` URI so the user can open it directly in Obsidian.

**URI format:** `obsidian://open?vault={vaultName}&file={relative_path}`

Where `{relative_path}` is the file path relative to the vault root (URL-encoded if it contains spaces).

Example:
```
Saved to: [Projects/devops/Houston/design-decisions.md](obsidian://open?vault=Brain&file=Projects%2Fdevops%2FHouston%2Fdesign-decisions.md)
```
