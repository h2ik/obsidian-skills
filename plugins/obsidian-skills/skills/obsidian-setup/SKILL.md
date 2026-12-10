---
name: obsidian-setup
description: Set up or repair the Obsidian config file (~/.claude/obsidian.json) that every other Obsidian skill depends on. Use this whenever the user says "set up obsidian", "configure obsidian", "/obsidian-setup", or has just installed the obsidian-skills plugin and needs to point it at their vault. Critically, also use this whenever the Obsidian integration seems broken — "obsidian isn't working", "my notes aren't loading", "claude isn't picking up my vault", "context didn't load", "no obsidian config", or any sign the vault path is missing or wrong — since a missing or malformed config is the usual cause and these symptoms rarely mention the word "config". Trigger too when another Obsidian skill reports the config is missing or invalid.
author: Jon Whitcraft
version: 1.0.0
allowed-tools:
  - Read
  - Write(~/.claude/obsidian.json)
  - Bash(ls:*)
  - Bash(test:*)
  - Bash(jq:*)
  - Bash(obsidian:*)
  - AskUserQuestion
---

## Why This Matters

Every other Obsidian skill — context loading, note capture, wrap-up, standup — reads `~/.claude/obsidian.json` to find the vault. If that file is missing or points at a path that doesn't exist, those skills fail quietly (the SessionStart hook just exits without loading anything). This skill is the one-time onboarding step that makes the rest work.

## Step 1: Check for an Existing Config

The config lives at `~/.claude/obsidian.json` (NOT inside the plugin — it is per-user and intentionally outside the plugin directory).

Read it if it exists:

- **Exists and valid JSON** → show the current values and ask whether the user wants to reconfigure or leave it. If they want to leave it, stop here. Never silently overwrite a working config.
- **Exists but invalid JSON** → tell the user it's malformed, show what's there, and offer to rewrite it.
- **Missing** → proceed to Step 2.

## Step 2: Get the Vault Path

Ask the user for the absolute path to their Obsidian vault root (the folder Obsidian opens as a vault). Mention that `~` is fine — it will be expanded.

Common locations to suggest:
- iCloud: `~/Library/Mobile Documents/com~apple~CloudDocs/Obsidian/<VaultName>`
- Local: `~/Documents/<VaultName>` or `~/Obsidian/<VaultName>`

**Validate it.** Expand `~` to `$HOME`, then confirm the directory exists:

```bash
test -d "<expanded_vault_path>" && echo "EXISTS" || echo "MISSING"
```

If it's MISSING, do not write the config. Tell the user the path doesn't resolve to a directory and ask again. A bad vault path is the #1 cause of silent failures downstream — catch it here.

A real vault contains a `.obsidian/` directory. If `<vault>/.obsidian` is absent, warn the user it may not be a vault root (but let them proceed if they insist — some setups differ).

## Step 3: Auto-Detect Folder Defaults

Scan the vault to suggest sensible values instead of guessing:

```bash
ls -1 "<expanded_vault_path>"
```

- **`dailyNotes`** — default `Daily Notes`. If a folder like `Daily Notes`, `Daily`, `Journal`, or `Dailies` exists, suggest it. If none exists, keep the default and note the folder will be created on first use.
- **`projectsRoot`** — default `Projects`. If a folder like `Projects`, `Work`, or `Areas` exists, suggest it.

`projectsBase` is the local filesystem root (not in the vault) where the user checks out their repos — default `~/Projects`. Auto-resolution only fires for working directories under this path. Ask whether the user keeps their repos somewhere other than `~/Projects` (e.g. `~/code`, `~/src`, `~/dev`); if so, set `projectsBase` to that path. Most users keep the default.

Present the detected/default values and let the user confirm or override each. Don't force a second round of questions if the defaults are obviously right — show them and ask for a single confirmation.

## Step 4: Project Mappings (Optional)

`projectMappings` translates a project key (the path under `projectsBase`) into a vault folder name when they differ in case or spelling. Example: with the default base, the repo `~/Projects/devops/houston` has the key `devops/houston`, which maps to the vault folder `devops/Houston`.

This is optional and most users start with none. Ask once whether the user wants to add any mappings now; if they decline, write an empty object. They can always add more later by editing the file.

If they do want mappings, collect them as `"working-dir-path": "Vault Folder Name"` pairs, e.g. `"devops/houston": "devops/Houston"`.

## Step 4b: Auto Wrap-Up (Optional)

Ask one yes/no question: "Run wrap-up automatically when a session is idle for 10 minutes and when it ends? It runs a background model call (Sonnet by default) each time."

The default answer is no, because the feature spends tokens in the background.

- **No** → write `"autoWrapUp": {"enabled": false}`.
- **Yes** → write the full block with `"enabled": true`:

```json
"autoWrapUp": {
  "enabled": true,
  "triggers": ["idle", "exit"],
  "idleMinutes": 10,
  "model": "sonnet",
  "minUserMessages": 3
}
```

Tell the user that the log is at `~/.claude/obsidian-auto-wrapup/auto-wrap-up.log`, and that the hooks read the config on each trigger. A restart is not necessary.

## Step 5: Write the Config

Write `~/.claude/obsidian.json`. Store the vault path exactly as the user gave it (keep `~` if they used it — `lib.sh` expands it at runtime). Pretty-print with 2-space indentation:

```json
{
  "vault": "~/Library/Mobile Documents/com~apple~CloudDocs/Obsidian/Brain",
  "dailyNotes": "Daily Notes",
  "projectsBase": "~/Projects",
  "projectsRoot": "Projects",
  "projectMappings": {
    "devops/houston": "devops/Houston"
  },
  "autoWrapUp": {
    "enabled": false
  }
}
```

If `projectMappings` is empty, write `"projectMappings": {}`.

## Step 6: Verify and Confirm

Confirm the file parses and report what was written:

```bash
jq empty ~/.claude/obsidian.json && echo "Config valid"
```

### Optional: CLI mode

The Obsidian CLI makes the skills smarter (vault-wide content search, accurate daily-note resolution, graph queries). It is **optional** — every skill falls back to direct file access without it.

Check whether it's available:

```bash
command -v obsidian >/dev/null 2>&1 && obsidian vault >/dev/null 2>&1 && echo "CLI_OK" || echo "CLI_OFF"
```

- **CLI_OK** → tell the user CLI mode is active; the skills will use it automatically.
- **CLI_OFF** → nudge them (don't block): "For smarter search and daily-note handling, open Obsidian → Settings → General → Command Line Interface and enable it. The skills work without it, but it makes them better."

Then tell the user:
- Where the config was written
- The resolved vault, daily-notes, and projects paths
- That the Obsidian skills (`obsidian-context`, `obsidian-note`, `wrap-up`, `standup`) and the SessionStart auto-loader are now active
- That auto-context-loading takes effect on the next session start (or `/clear`), since the hook reads the config at session start

Keep it brief — they just want to know it worked.
