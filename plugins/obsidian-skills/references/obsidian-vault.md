# Obsidian Vault Reference

## Config Resolution

Run `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh` to get all resolved paths as JSON. See skill instructions for the output schema.

## CLI Capability Layer

When the Obsidian app is running and CLI mode is enabled (Settings → General → Command Line Interface), `resolve.sh` reports `cliAvailable: true` and a `dailyNotePathCli` resolved from the user's actual daily-notes config. When the app is closed or CLI mode is off, `cliAvailable` is `false`, `dailyNotePathCli` is empty, and skills fall back to filesystem behavior using `dailyNotePath`.

Helper functions in `lib.sh` (each gates on `obsidian_cli_available` and returns non-zero when unavailable, signalling the caller to fall back):

- `obsidian_search <query>` — JSON array of vault-relative paths matching content. Spans the whole vault; filter to a project by `projectDir` prefix.
- `obsidian_daily_path` — absolute path to today's daily note per the user's config.
- `obsidian_daily_append <content>` — heading-aware append to `## Claude Activity` in the daily note.
- `obsidian_backlinks <file>` / `obsidian_tags` — graph queries as JSON.

**Rule:** Prefer the CLI when `cliAvailable` is true; otherwise use the documented filesystem fallback. Never let a skill hard-fail because the CLI is absent.

## Wikilinks

Obsidian wikilinks connect notes in the graph view. Always use the display-name form so notes read naturally:

- Project refs: `[[Projects/devops/Houston|Houston]]`
- Daily notes: `[[Daily Notes/2026-03-19]]`
- In-project: `[[Design Spec]]` (relative within same folder)

## Vault Structure

```
Brain/
  Daily Notes/YYYY-MM-DD.md     # One per day, ## Claude Activity section
  Projects/
    {namespace}/{project}/      # e.g., devops/Houston/
      sessions/                 # Per-session logs (Folder Notes folder)
        sessions.md             # Folder Notes base note - reverse-chrono wikilink index
        YYYY-MM-DD-<slug>.md   # Individual session files
      tech-debt/                # One note per debt item (Folder Notes folder)
        tech-debt.md            # Generated index - status/priority/age, never hand-edited
        <action-title>.md       # Open items
        done/<action-title>.md  # Closed items
      *.md                      # User/Claude notes (design-decisions, gotchas, etc.)
```

## Sessions

Each project stores session logs as individual files in a `sessions/` subdirectory. The folder uses the Folder Notes plugin (naming convention: `{{folder_name}}`) so `sessions/sessions.md` is the base note.

**Session file naming:** `YYYY-MM-DD-<slug>.md` where `<slug>` is a 2-4 word kebab-case summary of the session (e.g., `ruby-upgrade`, `handlebars-vuln`, `sso-design-review`).

**Session index:** `sessions/sessions.md` contains reverse-chronological wikilinks:
```
- [[sessions/2026-03-30-handlebars-vuln|2026-03-30: Handlebars vulnerability fix]]
- [[sessions/2026-03-19-ruby-upgrade|2026-03-19: Ruby 3.4 / Rails 8.1 upgrade]]
```

**Daily note wikilinks** point to the session file, not the project root:
```
- [[Projects/devops/Houston/sessions/2026-03-30-handlebars-vuln|Houston]]: Fixed handlebars vulnerability
```

**Backwards compatibility:** Old `session-log.md` files at the project root still load on startup. New sessions always go to `sessions/`.

## Tech Debt

Each project stores tech debt as one note per item under `tech-debt/`, with `status`/`priority`/`type`/`created` frontmatter. Closed items move to `tech-debt/done/`. The `tech-debt` skill owns this folder; see its SKILL.md for the item format.

`tech-debt/tech-debt.md` is the Folder Notes base note and is **generated** by `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/tech-debt-index.sh <projectDir>` from item frontmatter. Hand edits to it are discarded on the next regeneration - change the items instead.

The SessionStart hook injects this index (and only the index - never item bodies) ahead of the project's root notes, because it is the one file in a project folder that is a live to-do list rather than a record, and the root-note loop can exhaust the char budget before reaching it.

**Older projects** may still keep a single `tech-debt.md` at the project root. That file loads like any other root note; migrate it into the folder rather than adding to both.

## Safety Rules

- **Append-only for daily notes** - read first, then append. Never overwrite.
- **Session files are write-once** - each session gets its own file under `sessions/`. Never modify an existing session file.
- **Session index is prepend-only** - new entries go at the top of `sessions/sessions.md`. Read first, then prepend. Never reorder or remove entries.
- **Use the Read tool** to read existing files before modifying them. Do not use `cat` in Bash.
- **Create directories with `mkdir -p`** before writing to a project folder that may not exist yet.
- **The SessionStart hook auto-loads context** on startup/resume, so the current project's notes are already in context at session start. Skills don't need to re-read them unless cross-loading another project.
