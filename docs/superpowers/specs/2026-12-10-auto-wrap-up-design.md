# Auto Wrap-Up on Idle and Exit — Design

Date: 2026-12-10

## Intent

The `wrap-up` skill runs only when the user remembers to ask for it. Sessions
that end without `/wrap-up` leave no session note and no daily-note bullet.
Future sessions then load stale context. This change runs the wrap-up
automatically when a session goes idle and when it ends.

## Goals

- Run a wrap-up in the background after the session is idle for a set time.
- Run a wrap-up in the background when the session ends.
- Keep one session note for each Claude session ID. Each trigger rewrites that
  note in place. The daily-note bullet for that session is replaced, not added
  again.
- Reuse the existing `wrap-up` skill as the one source of truth for what a
  wrap-up writes.

## Non-goals

- Codex support. Codex has no equivalent hook events. The Codex plugin is not
  changed.
- Changing the format of the session note or the daily-note bullet. The one
  exception is the `claude_session` frontmatter (see Design, item 5).

## Anti-goals (failure even if it "works")

- A wrap-up that starts another wrap-up (hook recursion).
- `-2`, `-3`, `-4` session files for one session.
- Duplicate daily-note bullets for one session.
- A slow exit. The `SessionEnd` hook must return at once.
- Background spend the user did not opt into.
- Notes for sessions with no real work (a quick question, an empty session).

## Constraints (from Claude Code)

- `Notification` with matcher `idle_prompt` fires after the prompt waits about
  60 seconds. Its output does not go back to Claude. It cannot make the live
  session act.
- `SessionEnd` fires after the session closes. It has a short timeout. It
  cannot make the live session act.
- Both hooks receive `session_id`, `transcript_path`, and `cwd` on stdin.
  `SessionEnd` also receives `reason`.
- `claude -p --resume <id> --fork-session` runs headless with the full
  conversation and gets a new session ID. The original session stays clean.
- `--bare` skips hooks, but it also skips keychain reads, so auth can break.
  Do not use `--bare` as the recursion guard.

## Approaches

| Approach | Trade-off | Result |
|---|---|---|
| **A. Fork the session headless** — `claude -p --resume <id> --fork-session` runs the `wrap-up` skill in an "auto mode" | Full context and the same quality as a manual run. Each run re-reads the full transcript, so long sessions cost more. | **Picked** |
| B. Parse `transcript_path` with `jq`, trim it, pipe it to `claude -p --model haiku` with a summary prompt | Costs less, and the input size is controlled. The fork loses tool-call history and needs extra parsing for commits. The wrap-up logic exists in two places. | Rejected |
| C. Shell-only note from `git log`, no model | No cost. It cannot write "Key decisions", which is the main value of the note. | Dropped |

The user picked A. The user also picked "one note for each session ID,
rewritten on each trigger" over "exit only".

## Design

### Components

1. **`hooks/hooks.json`** — add two entries:
   - `Notification`, matcher `idle_prompt`, runs `auto-wrap-up/trigger.sh idle`.
   - `SessionEnd`, no matcher, runs `auto-wrap-up/trigger.sh exit`.
   Both use `async: true` or return at once. Each hook only starts the
   background job.

2. **`hooks/auto-wrap-up/trigger.sh <idle|exit>`** — reads hook stdin. It exits
   0 with no output in these cases:
   - `OBSIDIAN_AUTO_WRAPUP=1` is set (recursion guard: this process is the
     headless wrap-up itself).
   - Config is missing, or `autoWrapUp.enabled` is not `true`.
   - The trigger is not in `autoWrapUp.triggers`.
   - `cwd` does not resolve to a project (the same rule as the SessionStart
     hook).
   - The transcript has fewer than `autoWrapUp.minUserMessages` user messages.
   - The transcript did not change since the last successful wrap-up for this
     session (compare its size and mtime with the state file).
   Otherwise it starts `run.sh` fully detached (`nohup`, stdin from
   `/dev/null`, output to the log, `disown`) and exits.

3. **`hooks/auto-wrap-up/run.sh`** — the background job:
   - **Idle debounce:** for `idle`, sleep `autoWrapUp.idleMinutes`. After the
     sleep, if the transcript mtime changed, exit (the user came back). An
     `exit` trigger does not sleep.
   - **Lock:** `mkdir` lock for each session (the same pattern as `lib.sh`). If
     the lock is held, write a `pending` flag and exit. When the lock holder
     finishes, it checks the flag. If the flag is set, the holder clears it and
     runs once more. An `exit` trigger that finds the lock set the flag, so the
     final state always includes the end of the session.
   - **Run:** `OBSIDIAN_AUTO_WRAPUP=1 OBSIDIAN_WRAPUP_SESSION_ID=<id> claude -p
     --resume <id> --fork-session --model <autoWrapUp.model>` with a fixed
     prompt that invokes the `wrap-up` skill in auto mode and passes the
     original session ID. The tools are restricted to the skill's
     `allowed-tools`, and the vault is added with `--add-dir`.
   - **State:** after success, record the transcript size and mtime and the
     time of the run. Remove the fork session file after the run, so it does
     not fill `claude --resume`. (If removal is not possible, record that and
     leave it. That decision is left to the builder.)
   - The `claude` binary path comes from `OBSIDIAN_CLAUDE_BIN` (default
     `claude`), so tests can stub it.

4. **State directory** — `~/.claude/obsidian-auto-wrapup/`:
   - `<session_id>.json`: `{ transcriptSize, transcriptMtime, lastRun }`
   - `<session_id>.lock/`, `<session_id>.pending`
   - `auto-wrap-up.log`: one line for each trigger and each result, in UTC.
   - On each run, `run.sh` deletes state files older than 7 days.

5. **`wrap-up` SKILL.md — new "Auto Mode" section.** Auto mode is active when
   the prompt says so and gives a session ID. In auto mode:
   - **No questions, no confirmation output.** It is headless.
   - **Nothing to log:** if the session has no real work (no files changed, no
     commits, no decisions, no findings), write nothing and stop.
   - **Find or create the note:** session files get frontmatter
     `claude_session: <id>`. Grep `sessionsDir` for that ID. If a file matches,
     rewrite that file and keep its filename and slug. If none matches, create
     it with Steps 3a to 3c.
   - **Daily note:** search **today's** daily note only. Find the bullet that
     links to this session file. If it exists, replace that line. If not,
     append it (Step 2). Use the filesystem path for the replace, because
     `obsidian daily:append` cannot replace. Use `dailyNotePathCli` when it is
     set, otherwise `dailyNotePath`.
   - **Session that runs past midnight (user decision):** the session note
     keeps its first-day filename. Each day that the session is active gets
     its own bullet in that day's daily note, and all of these bullets link to
     the same session note. Bullets in past daily notes are never edited or
     removed. Thus `/standup` shows the work on each day that it happened. The
     bullet text on a later day must describe the work of that day, not
     the full session.
   - **Index:** Step 3d already skips duplicates. If the short description
     changed, update the existing index line.
   - **Manual runs:** a manual `/wrap-up` also writes the `claude_session`
     frontmatter (from `${CLAUDE_SESSION_ID}`) and uses the same find-or-create
     rule. Thus a manual run and an auto run in one session update the same
     note.

6. **Config (`~/.claude/obsidian.json`)** — new optional block:

   ```json
   "autoWrapUp": {
     "enabled": false,
     "triggers": ["idle", "exit"],
     "idleMinutes": 10,
     "model": "sonnet",
     "minUserMessages": 3
   }
   ```

   It is off by default, because the job spends tokens in the background.
   `obsidian-setup` asks whether to turn it on. `obsidian.json.example` and the
   README document it.

7. **Tests (`hooks/obsidian/test.sh` or a new `hooks/auto-wrap-up/test.sh`)**
   with a stub `OBSIDIAN_CLAUDE_BIN` that records its arguments:
   - The recursion guard stops the job.
   - Disabled config stops the job.
   - An unchanged transcript stops the job.
   - The idle debounce exits when the transcript changes during the sleep.
   - A held lock writes `pending`, and the holder runs again.
   - The stub receives `--resume <id> --fork-session --model <model>`.
   - The skill text in auto mode is checked by hand with one real session
     (an idle trigger, then exit, then a resume on the next day). The shell
     tests cannot cover the model behavior.

### Decided by the user

- Approach A (fork the session headless).
- One note for each session ID, rewritten on each trigger. The daily-note
  bullet is replaced.
- A session that runs past midnight gets one bullet on each day that it was
  active. Past daily notes are never edited.

### My calls (correct me if they are wrong)

- Off by default. `obsidian-setup` asks.
- `idleMinutes` default 10. A 60-second idle happens each time the user reads
  a long reply, so a wrap-up at 60 seconds is too frequent.
- `model` default `sonnet`.
- Do not wrap up when `cwd` does not resolve to a project. The daily-note-only
  bullet stays manual.
- The slug is fixed on the first run, even if the focus of the session changes
  later.
- The state lives in `~/.claude/obsidian-auto-wrapup/`, next to the config.
- **Resume keeps the session ID.** `claude --resume` and `--continue` append
  to the same session and keep its ID. Only `--fork-session` makes a new ID.
  Thus "one note for each session ID" is also one note for each
  conversation. The builder must verify this with a real resume before the
  find-or-create logic is written. If the ID changes, stop and report.
- **`claude_session` frontmatter is an intentional format change.** It is the
  only change to the note format. The context loader does not strip it. It
  adds a few lines to the context. No migration is done. Notes written before
  this change have no ID. An auto run in a session that is still open during
  the upgrade can make a second note one time. That risk is accepted.

### Left to the builder

- The exact `--allowedTools` list and `--permission-mode` that let the headless
  run write to the vault without prompts.
- How to remove the fork session file, or whether it is possible.
- Log format details.
- Whether the tests go in the existing `test.sh` or a new file.
- The version bump for the plugin manifests (minor: `1.2.0` or the next
  minor).
