# obsidian-skills

Claude Code and Codex plugin that connects your sessions to an [Obsidian](https://obsidian.md) vault. It auto-loads project notes when a session starts, lets you capture notes and decisions mid-session, writes an end-of-session summary, and turns your daily notes into a Slack standup. This repo ships marketplace metadata for both clients: `.claude-plugin/` for Claude Code, and `.agents/plugins/marketplace.json` plus `plugins/obsidian-skills/.codex-plugin/plugin.json` for Codex. Both clients use the same shared skills, hooks, and Obsidian config.

## What's in the box

| Skill | Trigger | What it does |
|-------|---------|--------------|
| `obsidian-setup` | "set up obsidian", "/obsidian-setup" | Interactively creates the config file (`~/.claude/obsidian.json`) |
| `obsidian-context` | "load context", "what do we know about X" | Loads notes for the current or another project into the session |
| `obsidian-note` | "remember this", "save that", "note this" | Saves a note or decision to the project's vault folder |
| `tech-debt` | "that's tech debt", "clean this up later", "what debt is open" | Tracks deferred work as one note per item under `tech-debt/`, with status and priority |
| `wrap-up` | "wrap up", "done for now", "/wrap-up" | Writes a session summary to the daily note and `sessions/` folder |
| `standup` | "standup", "daily update" | Builds a Slack standup from yesterday's daily note |

A `SessionStart` hook also auto-loads the current project's notes on startup and resume, so context is already in the conversation before you type anything.

## How it works

Notes are organized by project under your vault's `Projects/` root. A project folder is resolved from your working directory: the path after your local `projectsBase` (default `~/Projects`) becomes the project key, which maps to the same path under `projectsRoot` in the vault. For example, with the defaults, `~/Projects/h2ik/obsidian-skills` maps to `Projects/h2ik/obsidian-skills`. Both sides are configurable — `projectsBase` is the local filesystem root your repos are checked out under, and `projectsRoot` is the vault folder they land in. Git worktree segments (`--worktrees/<name>`, `--claude-worktrees/<name>`) are stripped from the key so a worktree resolves to the same folder as its main checkout. To send a project key to a different vault folder, add an entry to `projectMappings` (full key → folder). Each project keeps freeform notes plus a `sessions/` subfolder of dated session logs.

## CLI mode (optional)

If you have the Obsidian app open with CLI mode enabled (**Settings → General → Command Line Interface**), the skills use the [Obsidian CLI](https://help.obsidian.md) for vault-wide content search, daily-note resolution that honors your daily-notes plugin config (date format, folder, template), and graph queries (backlinks, tags). This is entirely optional — when the app is closed or CLI mode is off, the skills fall back to reading and writing your vault files directly, exactly as before.

## Installation

### Claude Code

1. Add the marketplace and install the plugin:

   ```
   /plugin marketplace add h2ik/obsidian-skills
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
   cp plugins/obsidian-skills/obsidian.json.example ~/.claude/obsidian.json
   ```

   | Field | Required | Description |
   |-------|----------|-------------|
   | `vault` | yes | Absolute path to your vault root. `~` is expanded. |
   | `dailyNotes` | no (default `Daily Notes`) | Daily-notes folder, relative to the vault. |
   | `projectsBase` | no (default `~/Projects`) | Local filesystem root your repos are checked out under. `~` is expanded. |
   | `projectsRoot` | no (default `Projects`) | Projects folder in the vault, relative to the vault root. |
   | `projectMappings` | no | Map a project key (path under `projectsBase`, e.g. `namespace/repo`) to a different vault folder. |

3. `jq` must be on your PATH — the hooks and skills use it to read the config.

That's it. Open a session inside a project under your `projectsBase` (default `~/Projects/`) and your notes load automatically.

### Codex

1. Add the Codex marketplace and install the plugin:

   ```bash
   codex plugin marketplace add h2ik/obsidian-skills
   codex plugin add obsidian-skills@obsidian-skills
   ```

   (Or add a local clone: `codex plugin marketplace add /path/to/obsidian-skills`.)

   Codex reads the marketplace entry from `.agents/plugins/marketplace.json` in this repo and the plugin manifest from `plugins/obsidian-skills/.codex-plugin/plugin.json`.

2. Create the Obsidian config by asking Codex:

   ```
   set up obsidian
   ```

   The Codex plugin uses the same `obsidian-setup`, `obsidian-context`, `obsidian-note`, `wrap-up`, and `standup` skills. The current config path is shared with the Claude plugin at `~/.claude/obsidian.json`.

3. `jq` must be on your PATH.

## Vault layout

```
YourVault/
  Daily Notes/YYYY-MM-DD.md          # one per day, ## Claude Activity section
  Projects/
    <namespace>/<project>/
      sessions/
        sessions.md                  # reverse-chrono index
        YYYY-MM-DD-<slug>.md         # individual session logs
      tech-debt/
        tech-debt.md                 # generated index (status, priority, age)
        <action-title>.md            # one note per open debt item
        done/<action-title>.md       # closed items
      *.md                           # design decisions, gotchas, etc.
```

Tech-debt items carry `status` (`todo`/`in-progress`/`done`), `priority` (`high`/`medium`/`low`), `type` (`bug`/`refactor`/`architecture`/`ops`/`security`/`testing`/`docs`), and `created` frontmatter, so Obsidian search and Dataview can query them. The index note is regenerated from that frontmatter by `hooks/obsidian/tech-debt-index.sh` — the SessionStart hook loads the index only, keeping the item bodies out of your context until you ask for one.

## Requirements

- `jq`
- (Optional) The Obsidian CLI with CLI mode enabled, for smarter search and daily-note handling
- A vault that lives on the local filesystem (iCloud Drive paths are fine)
- Repos checked out under your `projectsBase` (default `~/Projects/`) for auto-resolution

## License

Licensed under the Apache License, Version 2.0 — see [LICENSE](LICENSE).
