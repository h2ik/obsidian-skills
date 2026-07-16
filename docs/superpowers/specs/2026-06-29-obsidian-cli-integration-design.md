# Obsidian CLI Integration — Design

**Date:** 2026-06-29
**Branch:** `feat/obsidian-cli-integration`

## Goal

The Obsidian skills currently operate purely on the filesystem: `resolve.sh` produces vault paths, and skills Read/Write/Edit `.md` files directly. The user has enabled the Obsidian CLI (`/usr/local/bin/obsidian`, symlinked to `Obsidian.app/Contents/MacOS/obsidian-cli`). The CLI unlocks capabilities the filesystem cannot do well — vault-wide content search, daily-note resolution that honors the user's daily-notes plugin config, and graph queries (backlinks, tags, links).

Make the skills smarter by using the CLI when it is available, while preserving the existing headless guarantee: when Obsidian.app is closed or the CLI is absent, everything falls back to the current file-based behavior.

## Constraints

- The CLI requires Obsidian.app to be **running** and CLI mode enabled (Settings → General → Command Line Interface). When the app is closed, the binary exists on PATH but vault queries fail.
- The CLI targets vaults **by name**; the plugin config is **path-based**. Detection must reconcile these.
- Nothing may break when the CLI is unavailable. File I/O remains the fallback for every operation.

## Architecture

Centralize CLI detection and the capability layer in the shared `hooks/obsidian/lib.sh`, with `resolve.sh` emitting a richer JSON contract. Skills consume the JSON and call a small set of documented helper functions. One tested source of truth, exercised by `hooks/obsidian/test.sh`. (Rejected alternatives: per-skill inline CLI logic — duplicates fallback rules across 5 skills, untestable; full CLI-first rewrite — breaks the headless guarantee.)

### Section 1: CLI detection contract

Add to `lib.sh`:

- `obsidian_cli_available()` — returns 0 only if **both**:
  1. `obsidian` is on PATH (`command -v obsidian`), and
  2. a vault resolves (`obsidian vault` exits 0 with non-empty output).

  Check (2) is the signal that the app is running — when Obsidian.app is closed, the binary exists but vault queries fail. Every CLI-dependent helper calls this gate first.
- Cache the result once per script run (e.g. a module-level variable set on first call) to avoid repeated shell-outs.

`resolve.sh` emits two new JSON fields:

- `cliAvailable` (bool)
- `dailyNotePathCli` — the CLI's `daily:path` joined with the `dailyNotes` dir to an absolute path, or empty string when CLI unavailable.

The existing `dailyNotePath` (hardcoded `{dailyNotes}/YYYY-MM-DD.md`) stays as the fallback, so existing consumers keep working.

### Section 2: Helper functions in `lib.sh`

Four thin wrappers. Each calls `obsidian_cli_available` first and returns non-zero when the CLI is unavailable, so callers fall back to file I/O:

- `obsidian_search <query>` — `obsidian search query="<q>" format=json`; returns a JSON array of vault-relative paths. Callers filter to a project by `projectDir` prefix. Note: search spans the entire vault (including daily notes), so project scoping is client-side.
- `obsidian_daily_path` — `obsidian daily:path` joined with the `dailyNotes` dir → absolute path. Honors the user's real daily-notes config (date format, folder).
- `obsidian_daily_append <content>` — heading-aware daily append (see below).
- `obsidian_backlinks <file>` and `obsidian_tags` — graph queries, `format=json`, for `obsidian-context`.

The existing `obsidian_append_section` and file I/O remain as fallbacks, and remain primary for project notes and session files (write-once / prepend-index semantics the CLI doesn't model cleanly).

**Daily-note append (CLI primary):** `obsidian daily:append` only appends to end-of-file, so it cannot target the `## Claude Activity` heading directly. `obsidian_daily_append` handles this:

1. Read the daily note via `obsidian daily:read`.
2. If `## Claude Activity` is absent, prepend that heading to the content being appended so the first append creates the section.
3. Append via `obsidian daily:append`.

Subsequent appends add bullets after the existing heading region (end-of-file). The only duplicate-heading risk is if the user manually reorders the note, which is acceptable. When the CLI is unavailable, fall back to the existing heading-aware file I/O (`obsidian_append_section`).

### Section 3: Per-skill changes

- **obsidian-context** — gains real content search. When the user's argument is not a clean folder-name match, run `obsidian_search` and filter hits to the resolved `projectDir` (or present cross-project hits when loading by topic). Also surface `obsidian_backlinks` / `obsidian_tags` for the project. Falls back to the current `find`-by-folder-name when the CLI is unavailable.
- **obsidian-wrap-up** — use `dailyNotePathCli` to locate the daily note and `obsidian_daily_append` (heading-aware) to write `## Claude Activity` bullets. Session files and the session index stay on file I/O (write-once / prepend semantics). FS fallback unchanged.
- **standup** — use `daily:path` / `daily:read` to locate and read the lookback daily note instead of hardcoding `{vault}/{dailyNotes}/YYYY-MM-DD.md`. Also switch standup to consume `resolve.sh` JSON like the other skills (it currently reads `~/.claude/obsidian.json` directly) — a consistency cleanup, in scope because we are already touching the daily-note path logic here.
- **obsidian-note** — project-note writes stay on file I/O. May use `obsidian_search` to suggest an existing file to append to.
- **obsidian-setup** — add optional CLI-mode detection: after writing config, check whether the CLI resolves a vault; if not, nudge the user to enable Settings → General → Command Line Interface. CLI mode stays optional (FS fallback works without it).

### Section 4: Tests

Extend `hooks/obsidian/test.sh`:

- Mock the `obsidian` binary with a shell stub on a temp PATH so tests stay headless.
- `obsidian_cli_available` returns non-zero when `obsidian` is missing from PATH, and when the stub's `vault` command fails (app-closed simulation).
- Helpers (`obsidian_search`, `obsidian_daily_path`, `obsidian_daily_append`) return non-zero / degrade gracefully when the CLI is unavailable.
- `resolve.sh` emits `cliAvailable: false` and a populated fallback `dailyNotePath` when the CLI is absent; emits `cliAvailable: true` and `dailyNotePathCli` when the stub resolves a vault.

### Section 5: Docs & setup

- **README** — add a "CLI mode (optional)" section explaining that enabling Obsidian → Settings → General → Command Line Interface lets the skills use vault-wide search, accurate daily-note resolution, and graph queries; without it, the skills fall back to direct file access.
- **obsidian-setup skill** — the nudge described in Section 3.

## Out of Scope

- CLI-first rewrite of session-file writes or the session index.
- Using `eval` / `dev:*` / sync commands.
- Any change to the config file schema beyond what setup detection requires (none currently).
