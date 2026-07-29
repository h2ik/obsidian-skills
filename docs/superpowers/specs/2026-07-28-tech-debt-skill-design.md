# Tech Debt Skill — Design

**Date:** 2026-07-28
**Status:** Implemented

## Goal

Track a project's technical debt as one Obsidian note per item under `tech-debt/`, instead of one growing `tech-debt.md` at the project root. Each item carries `status`/`priority`/`type`/`created` frontmatter so it can be closed, re-prioritised, and queried individually, and so a generated index can summarise the whole backlog in a few hundred bytes.

## Motivation

The single-note approach fails in a specific, measurable way. The SessionStart hook injects a project's root `*.md` files newest-first under a `MAX_CHARS=10000` budget. One real project's `tech-debt.md` had reached 32,912 bytes — larger than the entire budget — so the first loop iteration set `TRUNCATED=true` and broke. Every block below that point is gated on `TRUNCATED`, so that project received **no** Obsidian context at all: no design notes, no session history, and not even the tech debt that caused the overflow.

Splitting into one note per item is not just organisational. It moves the per-session cost from "the full text of every debt item" to "one line per item", which is what a to-do list actually needs at session start.

## Constraints

- The index must not be hand-maintained. Two sources of truth (frontmatter and a hand-written list) diverge silently.
- The item bodies must stay out of session context. Detail is one wikilink away when someone asks for it.
- Splitting must not regress what the hook loads. A `tech-debt/` subfolder is invisible to a `-maxdepth 1` `find`, so the hook needs explicit support or the debt disappears from every future session.
- The plugin is public and Apache-2.0. No personal issue-tracker hosts or forge conventions in the shipped skill.

## Architecture

### Section 1: Folder layout

```
{projectDir}/tech-debt/
  tech-debt.md            # generated index (Folder Notes base note)
  <action-title>.md       # open items
  done/<action-title>.md  # closed items
```

Filenames are short kebab-case *action* titles — what fixing the item would do. Priority never appears in the filename or the H1, so re-prioritising an item never renames a file and breaks links to it.

Closed items move to `done/` rather than staying in place. The open list is what people scan; keeping years of closed work in the same directory listing defeats that. The notes are preserved rather than deleted because a closed item's remaining value is explaining how it was solved.

### Section 2: Item contract

```yaml
---
status: todo          # todo | in-progress | done
priority: high        # high | medium | low
type: refactor        # bug | refactor | architecture | ops | security | testing | docs
created: 2026-07-28   # the date the debt was discovered
closed: 2026-07-29    # done items only
---
```

`type` covers seven disciplines rather than the obvious three (`bug`/`refactor`/`architecture`), because real backlogs contain ops work (secret rotation), security items (credential handling), verification checklists (`testing`), and documentation gaps. Forcing those into three values produces labels nobody trusts.

`created` is the discovery date, not the note-writing date. Item age is a signal, and resetting it on migration erases the only evidence that something has been ignored for a year.

### Section 3: Generated index

`hooks/obsidian/tech-debt-index.sh <projectDir>` scans item frontmatter and rewrites `tech-debt/tech-debt.md`. It:

- derives each item's display label from its `# H1`, so a title lives in one place, and strips `| [ ] # ^` from the alias (a literal `|` truncates a wikilink alias)
- emits `## In Progress`, `## Open`, and `## Done` sections
- sorts open items by priority, then oldest-created first, so long-ignored high-priority debt surfaces at the top
- caps the Done list at `TECH_DEBT_DONE_LIMIT` (default 10) with an overflow count, keeping the index bounded as closed work accumulates
- carries a generated-file comment, because the next regeneration discards hand edits

### Section 4: Hook change

`hooks/obsidian-context-load/obsidian-context-load.sh` injects the index **before** the root-note loop, under its own 4,000-char cap, and includes `tech-debt/tech-debt.md` in the early-exit test so a project with only a tech-debt folder still loads.

Ordering is load-bearing, not cosmetic. Two long design docs are enough to exhaust `MAX_CHARS`, and every block after that point is skipped — an index placed after the loop (or after the sessions block) would be silently dropped on exactly the projects that need it most.

Only the index is injected. The item bodies would cost roughly 30x more for detail that is rarely needed up front.

### Section 5: Skill operations

One skill owns the folder, with three operations:

- **add** — infer title, priority, and type from the conversation; check for an existing item on the subject before creating a near-duplicate; write the note; regenerate the index
- **update** — flip `status`/`priority`; on `done`, add `closed:` and move the file into `done/`; on reopen, move it back and drop `closed:`; regenerate
- **list** — read the index (already grouped and sorted) rather than scanning item files

Partial completion stays `todo` with the shipped part struck through. Marking a whole item done because progress happened is how a backlog quietly loses work.

### Section 6: Routing

`obsidian-note` gained an explicit hand-off: deferred work goes to `tech-debt`. Without it, `obsidian-note`'s "append to an existing file if it fits" step will keep dropping debt items into general notes, where nothing can track or close them.

### Section 7: Tests

`hooks/obsidian/test.sh` covers the generator: index path output, the generated-file warning, all three sections rendering, alias sanitisation, oldest-first sorting within a priority, `done/` link prefixes, the Done cap and its overflow count, and failure on a project with no tech-debt folder.

One test is a regression guard worth naming: tab is an IFS *whitespace* character, so `read` collapses runs of tabs. An item with no `closed:` value produced two adjacent tabs, which shifted every later field left and blanked the alias. The generator now emits `-` for empty fields and the caller maps it back.

## Out of Scope

- Migrating existing root-level `tech-debt.md` files automatically. The hook still loads them like any other root note; migration is a manual, per-project decision.
- Dataview queries or dashboards over the frontmatter. The fields are there for it; the skill does not ship views.
- Syncing items to an external issue tracker. Debt notes and tickets serve different audiences.
