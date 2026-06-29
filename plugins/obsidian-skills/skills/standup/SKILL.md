---
name: standup
description: Generate a Slack standup message from Obsidian daily notes. Reads yesterday's daily note (or Friday's if today is Monday) to build the "Yesterday" section, asks for today's agenda and blockers, and formats everything as a copy-pasteable Slack message. Use when the user says "standup", "slack standup", "daily update", "generate my standup", or explicitly /standup. Also trigger if the user mentions needing to post their standup or update the team on what they did.
author: Jon Whitcraft
version: 1.0.0
allowed-tools:
  - Read
  - Bash(date:*)
  - Bash(jq:*)
  - Bash(ls:*)
  - Glob
  - AskUserQuestion
  - Bash(obsidian:*)
  - Bash(${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)
---

## Why This Matters

Standup messages are a chore — you already logged what you did in Obsidian daily notes, so why write it again? This skill reads what actually happened and turns it into a Slack-ready message, so the user can just paste and go.

## Step 1: Load Obsidian Config

Run `${CLAUDE_PLUGIN_ROOT}/hooks/obsidian/resolve.sh` to get resolved paths as JSON (same contract as the other Obsidian skills). The fields you need here:

- `vault`, `dailyNotes` — vault root and daily-notes folder
- `cliAvailable` — whether the Obsidian CLI can be used
- `today` — today's date

**If `resolve.sh` returns `{}` (empty object), stop** and tell the user to run `/obsidian-setup` — this skill can't find the vault without it.

The daily notes path is `{vault}/{dailyNotes}/YYYY-MM-DD.md` for the filesystem fallback.

## Step 2: Determine the "Yesterday" Date

The previous business day:
- **Monday** → look back to **Friday** (3 days ago)
- **Sunday** → look back to **Friday** (2 days ago)
- **Saturday** → look back to **Friday** (1 day ago)
- **All other days** → the calendar day before today (1 day ago)

Use this exact approach to determine today and the lookback date on macOS:

```bash
# Get day of week as a word (unambiguous, no numeric confusion)
day_name=$(date +%A)
```

Then compute the lookback date:

```bash
# Monday → Friday (3 days back), weekend → Friday, otherwise → 1 day back
case "$day_name" in
  Monday)    lookback_date=$(date -v-3d +%Y-%m-%d) ;;
  Sunday)    lookback_date=$(date -v-2d +%Y-%m-%d) ;;
  Saturday)  lookback_date=$(date -v-1d +%Y-%m-%d) ;;
  *)         lookback_date=$(date -v-1d +%Y-%m-%d) ;;
esac
```

**CRITICAL**: Do NOT use numeric day-of-week formats (`%u`, `%w`) — they cause off-by-one bugs. Always use `%A` (full day name) for the comparison.

## Step 3: Read Yesterday's Daily Note

Read the daily note for the lookback date.

- **If `cliAvailable` is true:** the CLI cannot read an arbitrary past date directly, so read the file at `{vault}/{dailyNotes}/{lookback_date}.md` with the Read tool. (The CLI's `daily:*` commands target today's note; for a specific past date, the filesystem path is correct and the folder/format already came from the user's config via `dailyNotes`.)
- **Otherwise:** read the same path with the Read tool.

Pull content from the **entire file** — all sections, all bullets. This is the raw material for the Yesterday section.

If the file doesn't exist or is empty, note that and let the user know: "No daily note found for YYYY-MM-DD. What did you work on yesterday?"

### Summarizing for Slack

Daily notes often contain detailed, wikilinked, technical content meant for personal reference. Slack standup needs to be concise and readable by the team. Transform the content:

- Strip Obsidian wikilinks — extract just the display text (e.g., `[[Projects/devops/Houston|Houston]]` becomes `Houston`)
- Collapse detailed sub-bullets into their parent item
- Keep each bullet to one line — a short summary of what was accomplished
- Drop internal-only context (session file paths, MR numbers are fine to keep)
- Aim for 3-7 bullets. If there were more than 7 distinct items, group related work

## Step 4: Check Today's Daily Note

Check if today's daily note exists and has any content. If it does, present it to the user as context — they may have already started logging today's work.

## Step 5: Ask for Today's Agenda and Blockers

Ask the user two things in a single prompt:

1. **Today's agenda** — what they're planning to work on. If today's daily note had content, offer it as a starting point.
2. **Blockers** — anything blocking progress. If none, the skill uses `:nopebeaker:` as the blocker line.

## Step 6: Format the Slack Message

Produce the final message using Slack markdown formatting:

```
*Yesterday:*
- Bullet from daily note
- Another bullet

*Today:*
- First agenda item
- Second agenda item

*Blockers:*
:nopebeaker:
```

Formatting rules:
- Use `*bold*` for section headers (Slack bold, not Obsidian bold)
- Use `- ` for bullet points
- No trailing whitespace, no extra blank lines between sections
- One blank line between each section
- If blockers exist, list them as bullets. If none, just `:nopebeaker:` on its own line
- **Links**: Any links must be formatted as `[text](url)` — e.g., `[!32](https://gitlab.com/group/project/-/merge_requests/32)`. If a raw URL appears without link text, wrap it as `[link](url)`. Preserve existing markdown links as-is.

## Step 7: Present for Copy-Paste

Output the formatted message inside a single code block so the user can copy it cleanly. Then say something brief like "Ready to paste into Slack" — don't over-explain.
