# obsidian-skills

Claude Code plugin that connects your sessions to an [Obsidian](https://obsidian.md) vault. It auto-loads project notes when a session starts, lets you capture notes and decisions mid-session, writes an end-of-session summary, and turns your daily notes into a Slack standup.

## What's in the box

| Skill | Trigger | What it does |
|-------|---------|--------------|
| `obsidian-setup` | "set up obsidian", "/obsidian-setup" | Interactively creates the config file (`~/.claude/obsidian.json`) |
| `obsidian-context` | "load context", "what do we know about X" | Loads notes for the current or another project into the session |
| `obsidian-note` | "remember this", "save that", "note this" | Saves a note or decision to the project's vault folder |
| `wrap-up` | "wrap up", "done for now", "/wrap-up" | Writes a session summary to the daily note and `sessions/` folder |
| `standup` | "standup", "daily update" | Builds a Slack standup from yesterday's daily note |

A `SessionStart` hook also auto-loads the current project's notes on startup and resume, so context is already in the conversation before you type anything.

## How it works

Notes are organized by project under your vault's `Projects/` root. A project folder is resolved from your working directory: anything under `~/Projects/<namespace>/<repo>` maps to `<projectsRoot>/<namespace>/<repo>` in the vault (with optional name overrides via `projectMappings`). Each project keeps freeform notes plus a `sessions/` subfolder of dated session logs.

## Installation

1. Add the marketplace and install the plugin:

   ```
   /plugin marketplace add jonwhitcraft/obsidian-skills
   /plugin install obsidian-skills
   ```

   (Or add a local clone: `/plugin marketplace add /path/to/obsidian-skills`.)

2. Create the config file at `~/.claude/obsidian.json`. The easy way — just ask Claude:

   ```
   set up obsidian
   ```

   The `obsidian-setup` skill walks you through it: it asks for your vault path, validates that it exists, auto-detects your daily-notes and projects folders, and writes the config for you.

   Prefer to do it by hand? Copy the example and edit it:

   ```bash
   cp obsidian.json.example ~/.claude/obsidian.json
   ```

   | Field | Required | Description |
   |-------|----------|-------------|
   | `vault` | yes | Absolute path to your vault root. `~` is expanded. |
   | `dailyNotes` | no (default `Daily Notes`) | Daily-notes folder, relative to the vault. |
   | `projectsRoot` | no (default `Projects`) | Projects folder, relative to the vault. |
   | `projectMappings` | no | Map a working-dir path (`namespace/repo`) to a vault folder name when they differ. |

3. `jq` must be on your PATH — the hooks and skills use it to read the config.

That's it. Open a session inside a project under `~/Projects/` and your notes load automatically.

## Vault layout

```
YourVault/
  Daily Notes/YYYY-MM-DD.md          # one per day, ## Claude Activity section
  Projects/
    <namespace>/<project>/
      sessions/
        sessions.md                  # reverse-chrono index
        YYYY-MM-DD-<slug>.md         # individual session logs
      *.md                           # design decisions, gotchas, etc.
```

## Requirements

- `jq`
- A vault that lives on the local filesystem (iCloud Drive paths are fine)
- Projects checked out under `~/Projects/` for auto-resolution

## License

Licensed under the Apache License, Version 2.0 — see [LICENSE](LICENSE).
