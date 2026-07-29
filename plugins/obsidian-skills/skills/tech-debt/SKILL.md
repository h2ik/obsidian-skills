---
name: tech-debt
description: Track technical debt for the current project as individual notes in the Obsidian vault's tech-debt/ folder. Use whenever the user flags work that is known-imperfect but deliberately deferred — "that's tech debt", "we should clean this up later", "log this for later", "add this to the debt list", "TODO after the release", "we're punting on this for now", "this needs a refactor eventually" — or explicitly /tech-debt. Also use to change an item's state ("mark that debt item done", "that one's in progress now", "bump that to high priority") and to review what's outstanding ("what's our tech debt", "what debt is open on this project", "any high-priority cleanup left"). Trigger on the intent to defer-but-record, even when the user never says the words "tech debt" — a shipped-anyway compromise that nobody wrote down is the thing this skill exists to prevent.
author: Jon Whitcraft
version: 1.0.0
allowed-tools:
  - Read
  - Write
  - Edit
  - Glob
  - Grep
  - AskUserQuestion
  - Bash(date:*)
  - Bash(ls:*)
  - Bash(mkdir:*)
  - Bash(mv:*)
  - Bash(jq:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/tech-debt-index.sh:*)
---

## Config Resolution

Run `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh "<absolute cwd>"`, passing your current working directory as the argument — the shell's `$PWD` can drift away from the project root, and then the resolver returns an empty `projectDir`. It returns all resolved paths as JSON:

```json
{
  "vault": "...",          // expanded vault root
  "vaultName": "...",     // vault folder name (e.g., "Brain") — used in obsidian:// URIs
  "projectsRoot": "...",  // projects root directory
  "projectDir": "...",    // resolved project folder (empty if not under projectsBase)
  "projectDisplay": "...",// display name (e.g., "devops/Houston")
  "today": "YYYY-MM-DD",  // today's date
  "remoteUrl": "..."      // HTTPS URL of git remote origin (empty if no remote)
}
```

**If `resolve.sh` returns `{}` (empty object), the config is missing or invalid.** Stop and tell the user to run `/obsidian-setup` (or the `obsidian-setup` skill) to point this plugin at their vault — none of the Obsidian skills work until that exists.

If `projectDir` is empty, the cwd is not under the configured `projectsBase`. List the folders under `{projectsRoot}` and ask which project the item belongs to rather than guessing.

See `../../references/obsidian-vault.md` for wikilink format and vault safety rules.

## Why This Matters

Debt that lives only in someone's head gets rediscovered the hard way — usually at 2am by whoever is on call. Debt in one giant note gets skimmed and forgotten. One note per item makes each piece of debt individually linkable from a session log or a code review, individually closeable, and individually queryable by status and priority in Obsidian.

The generated index is loaded into every future session by the SessionStart hook, so anything captured here shows up as context automatically. Write for a future reader with zero memory of this conversation: what is wrong, why it was left alone, and what fixing it involves.

## Folder Layout

```
{projectDir}/tech-debt/
  tech-debt.md            # generated index — never hand-edit
  <action-title>.md       # open items (status: todo | in-progress)
  done/
    <action-title>.md     # closed items (status: done)
```

## Item Format

Every item note starts with this frontmatter:

```yaml
---
status: todo          # todo | in-progress | done
priority: high        # high | medium | low
type: refactor        # bug | refactor | architecture | ops | security | testing | docs
created: 2026-07-28   # the date the debt was discovered, not the date you wrote the note
closed: 2026-07-29    # done items only; omit otherwise
---
```

Then the body:

```markdown
# Short Action Title

What is wrong, in enough detail that someone can find it in the code. Name the
files, functions, and line numbers. Explain why it matters — what breaks, or
what it costs, if nobody touches it.

**Why it wasn't fixed:** the constraint that made deferring the right call.
Skip this line if the answer is just "no time".

**Fix:** what to do, concretely. If you know the approach, sketch it. If a
naive fix would be wrong, say why — that warning is the most valuable part of
the note.

**Discovered:** 2026-07-28 during [#223](https://github.com/org/repo/pull/223) review
```

### Field Guidance

**priority** — `high` means it is actively costing something now (paging someone, blocking work, a live security gap). `medium` means it will bite on a predictable horizon. `low` means it is a papercut or a cleanliness issue. When the user has not signalled urgency and the item is not obviously severe, `medium` is the honest default; don't inflate.

**type** — pick the discipline that would fix it, not the symptom: `bug` (wrong behavior, known and shipped anyway), `refactor` (right behavior, bad shape), `architecture` (boundary or contract problem), `ops` (deploys, secrets, rotation, runbooks), `security` (auth, credentials, injection), `testing` (coverage gaps, flaky or brittle suites), `docs` (missing or stale documentation). If two fit, pick the one whose owner would be paged.

**created** — the date the debt was *discovered*. If the conversation traces it to an older review or incident, use that date; the age of an item is a signal, and resetting it to today erases it.

### Filename Rule

The filename is a short, clear **action** title in kebab-case — what fixing it would do, not what is broken. Aim for three to six words. Strip everything Obsidian or the shell would choke on: no backticks, slashes, colons, question marks, or pipes.

| What you're told | Filename |
|---|---|
| "the `--json` flag is ignored by the `get` subcommand" | `honor-json-flag-in-get.md` |
| "the WebSocket handler authenticates twice" | `remove-websocket-double-auth.md` |
| "the events endpoint returns the whole history every call" | `add-cursor-to-events-endpoint.md` |

Priority never appears in the filename or the H1 — it lives in frontmatter, where it can be changed without renaming a file and breaking every link to it.

### External Reference Linking

Every external reference in the body renders as a clickable markdown link — bare text is not acceptable in a note someone will read months later:

- **Issue and PR/MR refs** — expand using `remoteUrl` when it is non-empty: `[#123]({remoteUrl}/pull/123)` for GitHub, `[!123]({remoteUrl}/-/merge_requests/123)` for GitLab, choosing the form from whether `remoteUrl` contains `github` or `gitlab`
- **Issue-tracker keys** (`ABC-1234`) → link them if the user's tracker URL is known from the conversation; otherwise leave the key as plain text rather than inventing a host
- **Bare URLs** → wrap with a short descriptive label

Scan for these patterns before writing, every time.

## Operation: Add an Item

1. Resolve config. Create `{projectDir}/tech-debt/` with `mkdir -p` if absent.
2. Derive the action title and filename from the conversation. Check for an existing item on the same subject first (`ls {projectDir}/tech-debt/` plus `grep` if the folder is large) — if one exists, update it instead of creating a near-duplicate.
3. Infer `priority` and `type` from what the user said. Ask **one** `AskUserQuestion` only when the choice genuinely changes how the item reads and the conversation gives you nothing to go on. Guessing `medium`/`refactor` silently is worse than asking, but asking about something the user already told you is worse than both.
4. `Write` the item note. Never `Edit` an existing file into a different item.
5. Regenerate the index: `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/tech-debt-index.sh {projectDir}`.
6. Confirm with the `obsidian://` URI (see Confirming below).

## Operation: Update an Item

1. Resolve config and list `{projectDir}/tech-debt/` (and `done/`) to find the item. Match on the user's description of it — filenames are short, so read the H1s if a name is ambiguous. If two plausibly match, ask which.
2. `Edit` the frontmatter for the new `status` or `priority`.
3. When the new status is `done`: add `closed: {today}`, then `mv` the file into `{projectDir}/tech-debt/done/` (`mkdir -p` first). Record what closed it in the body — the branch, PR, or commit — because a done item's whole remaining value is telling the next person how it was solved.
4. When a done item reopens: drop the `closed:` line and `mv` it back up out of `done/`.
5. Regenerate the index.

Partial completion is common: an item where one bullet shipped and the rest didn't is still `todo`. Strike through the shipped part (`~~like this~~`) with a note of what closed it and leave the item open. Do not mark the whole thing done because progress happened.

## Operation: List Items

Read `{projectDir}/tech-debt/tech-debt.md` — it is already grouped by status and sorted by priority, so no scanning of item files is needed. Report open items grouped by priority with their age, and mention the done count without enumerating it unless asked. Give `obsidian://` links so items can be opened directly.

If the index does not exist but the folder does, regenerate it first — that is a sign someone added a file by hand.

## The Index Is Generated

`tech-debt.md` is rebuilt from item frontmatter by `tech-debt-index.sh` and carries a comment saying so. Never hand-edit it, and never append to it — the next regeneration silently discards the edit. If the index looks wrong, the fix belongs in an item's frontmatter or in the script.

Run the generator after every add, update, or move. It prints the index path and is safe to run repeatedly.

## Confirming

Display the file you touched as a clickable `obsidian://` URI:

```
obsidian://open?vault={vaultName}&file={path_relative_to_vault_root}
```

URL-encode the path (`/` → `%2F`, spaces → `%20`). Example:

```
Logged: [Projects/acme/api/tech-debt/honor-json-flag-in-get.md](obsidian://open?vault=Brain&file=Projects%2Facme%2Fapi%2Ftech-debt%2Fhonor-json-flag-in-get.md)
```
