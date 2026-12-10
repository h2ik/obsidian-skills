# Auto Wrap-Up Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run the `wrap-up` skill in the background when a Claude Code session is idle and when it ends, with one session note for each session ID.

**Architecture:** Two plugin hooks (`Notification`/`idle_prompt` and `SessionEnd`) call `trigger.sh`. It checks the guards and starts `run.sh` detached. `run.sh` waits out the idle debounce, takes a lock for each session, and runs `claude -p --resume <id> --fork-session` with a fixed prompt. The prompt invokes `wrap-up` in a new Auto Mode. Shared helpers live in `common.sh`.

**Tech Stack:** bash, jq, the Claude Code CLI, Claude Code plugin hooks.

**Spec:** `docs/superpowers/specs/2026-12-10-auto-wrap-up-design.md`

## Global Constraints

- Plugin root: `plugins/obsidian-skills/`. All paths below are relative to the repo root.
- Recursion guard env var: `OBSIDIAN_AUTO_WRAPUP=1`. The original session ID goes to the fork in `OBSIDIAN_WRAPUP_SESSION_ID`.
- Config block `autoWrapUp` in `~/.claude/obsidian.json`. Defaults: `enabled: false`, `triggers: ["idle","exit"]`, `idleMinutes: 10`, `model: "sonnet"`, `minUserMessages: 3`.
- State dir: `~/.claude/obsidian-auto-wrapup/`. Tests override it with `OBSIDIAN_AUTO_WRAPUP_STATE`.
- State files are `<session_id>.json` (`{transcriptSize, transcriptMtime, lastRun}`), `<session_id>.lock/`, `<session_id>.pending`, and `auto-wrap-up.log` (UTC timestamps). Prune files older than 7 days.
- The `claude` binary comes from `OBSIDIAN_CLAUDE_BIN` (default `claude`).
- Do not use `--bare`. It breaks keychain auth.
- Hooks must return at once. `SessionEnd` must not wait for the job.
- Session note frontmatter key: `claude_session`.
- Code comments: ASD-STE100 style, terse, say what, not why.
- Bash: works with macOS `/bin/bash` 3.2 and with Linux. Detect `stat -f` against `stat -c`.
- Commits: use the `git-commit` skill (`--signoff`, Conventional Commits) and add `Co-Authored-By: Claude <model> <noreply@anthropic.com>`.
- Version bump: `1.3.0` → `1.4.0` in `.claude-plugin/marketplace.json`, `plugins/obsidian-skills/.claude-plugin/plugin.json`, and `plugins/obsidian-skills/.codex-plugin/plugin.json`.

## Review Focus

1. **Stale lock after a crash.** If `run.sh` is killed (`kill -9`, reboot), its lock stays, and the triggers that follow never run. Expected: a lock older than 30 minutes is removed and taken. Test in Task 4.
2. **Exit while an idle job sleeps.** The exit run records success. The idle job then wakes with an unchanged transcript and must not run again. Expected: after the sleep, the idle job exits if the state already matches the transcript. Test in Task 4.
3. **The headless `claude` fails** (auth, network, non-zero exit). Expected: no state is recorded, so the next trigger retries, and the log gets a failure line. Test in Task 4.
4. **Spaces in paths** (iCloud vaults such as `Mobile Documents/iCloud~md~obsidian`, and a `cwd` with a space). Expected: all paths stay quoted. The test vault in `test.sh` has a space in its path.
5. **A missing or unreadable transcript.** Expected: `trigger.sh` exits 0 with no output and no job. Test in Task 3.

---

### Task 1: Verify that resume keeps the session ID

The spec requires this before the find-or-create logic exists. There is no code.

**Files:** none.

- [ ] **Step 1: Make a throwaway session**

Run: `claude -p --model haiku --output-format json "reply with the word one" | jq -r .session_id`
Expected: a UUID. Call it `ID1`.

- [ ] **Step 2: Resume it without a fork**

Run: `claude -p --model haiku --resume ID1 --output-format json "reply with the word two" | jq -r .session_id`
Expected: the same `ID1`.

- [ ] **Step 3: Resume it with a fork**

Run: `claude -p --model haiku --resume ID1 --fork-session --output-format json "reply with the word three" | jq -r .session_id`
Expected: a new UUID, not `ID1`.

- [ ] **Step 4: Decide**

If Step 2 printed a different ID, stop and report to the human partner. The spec assumes one ID for each conversation. Otherwise, keep the three IDs for the Task 2 commit body, and go on.

---

### Task 2: Shared helpers in `common.sh`

**Files:**
- Create: `plugins/obsidian-skills/hooks/auto-wrap-up/common.sh`
- Create: `plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`

**Interfaces:**
- Consumes: `hooks/obsidian/lib.sh` (`obsidian_load_config`, `obsidian_resolve_project`, `OBSIDIAN_CONFIG`, `OBSIDIAN_VAULT`).
- Produces (all in `common.sh`, which sources `lib.sh`):
  - `aw_load_config` → return 1 if `obsidian_load_config` fails. Sets `AW_ENABLED` (`true`/`false`), `AW_TRIGGERS` (space-separated), `AW_IDLE_MINUTES`, `AW_MODEL`, `AW_MIN_USER_MESSAGES`, with the defaults from Global Constraints.
  - `aw_state_dir` → echo `${OBSIDIAN_AUTO_WRAPUP_STATE:-$HOME/.claude/obsidian-auto-wrapup}` and `mkdir -p` it.
  - `aw_log <session_id> <message>` → append `<UTC ISO time> <session_id> <message>` to `auto-wrap-up.log`.
  - `aw_transcript_sig <path>` → echo `<size>:<mtime>`. Return 1 if the file is not readable.
  - `aw_count_user_messages <path>` → echo the count of JSONL lines with `type == "user"` whose `message.content` is a string or holds an item with `type == "text"`. Tool results do not count.
  - `aw_is_unchanged <session_id> <path>` → return 0 if the state file has the same size and mtime as the transcript now.
  - `aw_record_success <session_id> <path>` → write `<session_id>.json`.
  - `aw_prune_state` → delete files and lock dirs in the state dir with an mtime older than 7 days.

The test harness sets up a temp `HOME` **before** it sources `common.sh`, because `lib.sh` reads `OBSIDIAN_CONFIG` from `$HOME` at source time. The temp vault path holds a space (`$TMP/My Vault`). `projectsBase` points at `$TMP/Projects`, and `$TMP/Projects/acme/app` exists. Copy `assert_eq` and `assert_not_empty` from `hooks/obsidian/test.sh`. Add `assert_rc <label> <expected_rc> <cmd...>`. Print `PASS/FAIL` totals and exit non-zero on any failure.

- [ ] **Step 1: Write the failing tests**

Tests in `test.sh` under `=== common.sh ===`:
- `config defaults`: with no `autoWrapUp` block, `AW_ENABLED=false`, `AW_TRIGGERS="idle exit"`, `AW_IDLE_MINUTES=10`, `AW_MODEL=sonnet`, `AW_MIN_USER_MESSAGES=3`.
- `config override`: with `{"enabled":true,"triggers":["exit"],"idleMinutes":1,"model":"haiku","minUserMessages":1}`, each variable has that value.
- `user message count`: a fixture JSONL with 2 string user messages, 1 user message with a `text` item, 2 `tool_result` user lines, and 3 assistant lines → `3`.
- `sig missing file`: `aw_transcript_sig /nope` returns 1.
- `unchanged after record`: `aw_record_success S1 f` and then `aw_is_unchanged S1 f` returns 0. After `echo x >> f`, it returns 1.
- `prune`: a state file touched to 8 days ago (`touch -t`) is gone after `aw_prune_state`. A file from today stays.
- `log line`: after `aw_log S1 hello`, the log's last line matches `^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*Z S1 hello$`.

- [ ] **Step 2: Run the tests and see them fail**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: the tests fail, because `common.sh` does not exist.

- [ ] **Step 3: Implement the functions in `common.sh`**

Use `jq` for the config and the JSONL. Use `stat -f '%z:%m'` on macOS and `stat -c '%s:%Y'` on Linux. Detect the variant one time.

- [ ] **Step 4: Run the tests and see them pass**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: every line is `PASS`, and the script exits 0.

- [ ] **Step 5: Commit**

Use the `git-commit` skill. Message: `feat(auto-wrap-up): add shared helpers for auto wrap-up`. Put the Task 1 session IDs in the body.

---

### Task 3: `trigger.sh` with its guards

**Files:**
- Create: `plugins/obsidian-skills/hooks/auto-wrap-up/trigger.sh` (executable)
- Modify: `plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`

**Interfaces:**
- Consumes: everything in `common.sh` (Task 2).
- Produces: `trigger.sh <idle|exit>`. It reads hook JSON on stdin (`session_id`, `transcript_path`, `cwd`). It always exits 0 and prints nothing to stdout. When all guards pass, it starts `"${OBSIDIAN_AUTO_WRAPUP_RUNNER:-$DIR/run.sh}" <trigger> <session_id> <transcript_path> <cwd>`. The job runs detached (`nohup … </dev/null >>log 2>&1 &` then `disown`). If `OBSIDIAN_AUTO_WRAPUP_FOREGROUND=1`, it runs in the foreground (tests only).

Guard order (the first match exits 0 and writes one `aw_log` line that names the reason, except for the recursion guard, which writes no log):
1. `OBSIDIAN_AUTO_WRAPUP=1`.
2. `aw_load_config` fails or `AW_ENABLED != true`.
3. The trigger is not in `AW_TRIGGERS`.
4. `obsidian_resolve_project "$cwd"` is empty.
5. The transcript is not readable.
6. `aw_count_user_messages` < `AW_MIN_USER_MESSAGES`.
7. `aw_is_unchanged`.

- [ ] **Step 1: Write the failing tests**

Under `=== trigger.sh ===`, use a stub runner that appends its argv to `$TMP/runner.calls`, and set `OBSIDIAN_AUTO_WRAPUP_FOREGROUND=1`. Each test pipes hook JSON for `cwd=$TMP/Projects/acme/app` and a fixture transcript with 3 user messages:
- `recursion guard`: with `OBSIDIAN_AUTO_WRAPUP=1` → no runner call, exit 0.
- `disabled`: with `enabled:false` → no runner call.
- `trigger not listed`: with `triggers:["exit"]` and the `idle` trigger → no runner call.
- `no project`: with `cwd=/tmp` → no runner call.
- `missing transcript`: with `transcript_path=/nope` → no runner call, exit 0, empty stdout.
- `too few messages`: with `minUserMessages:5` → no runner call.
- `unchanged`: after `aw_record_success` → no runner call.
- `launches runner`: all guards pass → `runner.calls` has exactly `idle <sid> <transcript> <cwd>`.

- [ ] **Step 2: Run the tests and see them fail**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: the `trigger.sh` tests fail.

- [ ] **Step 3: Implement `trigger.sh`**

- [ ] **Step 4: Run the tests and see them pass**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: all `PASS`, exit 0.

- [ ] **Step 5: Commit**

Message: `feat(auto-wrap-up): add hook trigger with guards`.

---

### Task 4: `run.sh`: debounce, lock, headless fork

**Files:**
- Create: `plugins/obsidian-skills/hooks/auto-wrap-up/run.sh` (executable)
- Modify: `plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`

**Interfaces:**
- Consumes: `common.sh` (Task 2). Called by `trigger.sh` (Task 3) as `run.sh <trigger> <session_id> <transcript_path> <cwd>`.
- Produces: the call to the headless `claude`, state updates, and log lines. Exit 0 in all cases.

Behavior, in order:
1. `aw_load_config`, then `aw_prune_state`.
2. If the trigger is `idle`: `before=$(aw_transcript_sig)`, then sleep `${OBSIDIAN_AUTO_WRAPUP_IDLE_SECONDS:-$((AW_IDLE_MINUTES*60))}`. After the sleep, exit if the sig changed (log `user returned`). Also exit if `aw_is_unchanged` (log `already current`).
3. Lock: `mkdir <sid>.lock`. If that fails and the lock dir mtime is more than 30 minutes old, remove it and retry one time (log `stale lock removed`). If it still fails, `touch <sid>.pending`, log `queued`, and exit. On success, set `trap` to remove the lock on `EXIT`.
4. Loop: run the fork (below). If the fork exits 0, `aw_record_success` and log `ok <fork_id>`. If not, log `failed rc=<rc>` and do not record. Then, if `<sid>.pending` exists, remove it, log `rerun`, and loop again. Otherwise, stop.
5. The fork command, run in a subshell with `cd "$cwd"`:

```bash
OBSIDIAN_AUTO_WRAPUP=1 OBSIDIAN_WRAPUP_SESSION_ID="$sid" \
  "${OBSIDIAN_CLAUDE_BIN:-claude}" -p \
  --resume "$sid" --fork-session \
  --model "$AW_MODEL" \
  --add-dir "$OBSIDIAN_VAULT" \
  --allowedTools "Read" "Write" "Edit" "Glob" "Grep" "Bash(date:*)" "Bash(ls:*)" "Bash(mkdir:*)" "Bash(jq:*)" "Bash(grep:*)" "Bash(obsidian:*)" "Bash(${PLUGIN_ROOT}/hooks/obsidian/resolve.sh:*)" \
  --output-format json \
  "$AW_PROMPT"
```

   `AW_PROMPT` is fixed copy: `Run the wrap-up skill in Auto Mode. Original session ID: <sid>. Trigger: <trigger>. This is a headless run: do not ask questions and do not wait for input.`
   `PLUGIN_ROOT` is the dir two levels above `run.sh`.
6. After the fork, read `.session_id` from its JSON output. Find `~/.claude/projects/*/<fork_id>.jsonl` with `find -maxdepth 2` and delete it. If it is not there, log `fork file not found` and go on.

- [ ] **Step 1: Write the failing tests**

Under `=== run.sh ===`, use a stub `OBSIDIAN_CLAUDE_BIN`. The stub appends `pwd`, its argv, `OBSIDIAN_AUTO_WRAPUP`, and `OBSIDIAN_WRAPUP_SESSION_ID` to `$TMP/claude.calls`. It prints `{"session_id":"FORK1"}`, creates and keeps `$HOME/.claude/projects/x/FORK1.jsonl`, and exits with `${STUB_RC:-0}`. Set `OBSIDIAN_AUTO_WRAPUP_IDLE_SECONDS=1`.
- `exit runs fork`: one call. The argv holds `--resume S1 --fork-session --model sonnet` and `--add-dir <vault with space>`. `pwd` is `cwd`. The env shows `1` and `S1`. The state file exists. `FORK1.jsonl` is deleted.
- `idle user returned`: start `run.sh idle` in the background, append to the transcript within the sleep, wait → zero calls.
- `idle already current` (Review Focus 2): `aw_record_success` during the sleep → zero calls.
- `failure not recorded` (Review Focus 3): with `STUB_RC=1` → one call, no state file, the log has `failed rc=1`.
- `held lock queues`: with `S1.lock` made by the test → zero calls, and `S1.pending` exists.
- `pending reruns`: the stub touches `S1.pending` on its first call only → two calls, and no `pending` file at the end.
- `stale lock` (Review Focus 1): with `S1.lock` touched to 31 minutes ago → one call, and the log has `stale lock removed`.

- [ ] **Step 2: Run the tests and see them fail**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: the `run.sh` tests fail.

- [ ] **Step 3: Implement `run.sh`**

- [ ] **Step 4: Run the tests and see them pass**

Run: `bash plugins/obsidian-skills/hooks/auto-wrap-up/test.sh`
Expected: all `PASS`, exit 0.

- [ ] **Step 5: Commit**

Message: `feat(auto-wrap-up): add background runner for headless fork`.

---

### Task 5: Wire the hooks and document the config

**Files:**
- Modify: `plugins/obsidian-skills/hooks/hooks.json`
- Modify: `plugins/obsidian-skills/obsidian.json.example`
- Modify: `plugins/obsidian-skills/skills/obsidian-setup/SKILL.md` (new step between Step 4 "Project Mappings" and Step 5 "Write the Config"; add `autoWrapUp` to the Step 5 JSON)
- Modify: `README.md` (new `## Auto wrap-up (optional)` section after `## CLI mode (optional)`)
- Modify: the three version files (see Global Constraints)

**Interfaces:**
- Consumes: `trigger.sh` (Task 3).

`hooks.json` adds these entries next to `SessionStart`:
- `"Notification": [{"matcher": "idle_prompt", "hooks": [{"type": "command", "command": "\"${CLAUDE_PLUGIN_ROOT}/hooks/auto-wrap-up/trigger.sh\" idle"}]}]`
- `"SessionEnd": [{"hooks": [{"type": "command", "command": "\"${CLAUDE_PLUGIN_ROOT}/hooks/auto-wrap-up/trigger.sh\" exit"}]}]`

The setup step asks one yes/no question: "Run wrap-up automatically when a session is idle for 10 minutes and when it ends? It runs a background model call (Sonnet by default) each time." The default answer is no. If the answer is no, write `"autoWrapUp": {"enabled": false}`.

The README section says: what triggers it, that it is off by default, the five keys with their defaults, the state dir and log path, and how to turn it off. The `obsidian.json.example` gets the full block with `enabled: false`.

- [ ] **Step 1: Make the edits**

- [ ] **Step 2: Validate**

Run: `jq -e '.hooks.Notification[0].matcher == "idle_prompt" and (.hooks.SessionEnd | length == 1)' plugins/obsidian-skills/hooks/hooks.json`
Expected: `true`.

Run: `jq empty plugins/obsidian-skills/obsidian.json.example`
Expected: no output, exit 0.

Run: `claude plugin validate plugins/obsidian-skills`
Expected: a valid result. (The 2026-06-10 session used strict validation. If the subcommand name differs, use `claude plugin --help` to find it.)

- [ ] **Step 3: Commit**

Message: `feat(auto-wrap-up): wire idle and exit hooks, document config`.

---

### Task 6: Auto Mode in the `wrap-up` skill

**Files:**
- Modify: `plugins/obsidian-skills/skills/obsidian-wrap-up/SKILL.md`

**Interfaces:**
- Consumes: the prompt copy from Task 4 (`Run the wrap-up skill in Auto Mode. Original session ID: <sid>. …`) and the env var `OBSIDIAN_WRAPUP_SESSION_ID`.

Changes:
- `version` → `1.1.0`. Add `Grep` and `Bash(grep:*)` to `allowed-tools`.
- **Step 3b:** before the new-file path, look for an existing note. Search `sessionsDir` for a file whose frontmatter has `claude_session: <id>`. For a manual run, the ID is `${CLAUDE_SESSION_ID}`. For Auto Mode, the ID is the original session ID from the prompt. If a note matches, rewrite that file, keep its filename, and skip 3a and the counter.
- **Step 3c:** the session file template starts with this frontmatter:

```markdown
---
claude_session: <id>
---
```

- **Step 2:** if today's daily note already has a bullet that links to this session file, replace that line, and do not append. Use the filesystem path (`dailyNotePathCli` if it is set, otherwise `dailyNotePath`) for the replace. Never edit a daily note other than today's. On a later day, the new bullet describes the work of that day.
- **Step 3d:** if the index line for this file exists but its description changed, replace that line.
- **New section `## Auto Mode`** (after "Why This Matters"). It is active when the prompt says "Auto Mode" and gives an original session ID. In Auto Mode:
  - Ask no questions. Skip Step 4 output, and print one line: `auto wrap-up: <session file path or "skipped: nothing to log">`.
  - If the session has no files changed, no commits, no decisions, and no findings, write nothing and stop.
  - Use the original session ID, never the fork's own ID.

- [ ] **Step 1: Make the edits**

- [ ] **Step 2: Check the skill by hand in a real session**

This needs the plugin installed from this branch and `autoWrapUp.enabled: true` with `idleMinutes: 1`.
1. Start a session in a project under `projectsBase`. Do a small real change, with at least 3 user messages.
2. Wait 2 minutes. Expected: the log has `ok`. One session note exists with `claude_session` set to that session's ID. Today's daily note has one bullet.
3. Send one more message, then exit. Expected: the same note is rewritten, there is still one bullet, and there is no `-2` file.
4. Run a manual `/wrap-up` in a resumed copy of the session (`claude --resume <id>`). Expected: the same note is updated, and no new file appears.
5. Check `claude --resume` (the picker). Expected: no fork sessions are listed.

Write down the results of each item for the final report.

- [ ] **Step 3: Commit**

Message: `feat(wrap-up): add auto mode and one note per session`.
