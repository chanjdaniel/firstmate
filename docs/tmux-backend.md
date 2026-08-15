# tmux runtime backend

tmux is Firstmate's verified reference runtime backend and the fully supported baseline for secondmate homes.
[`configuration.md`](configuration.md#runtime-backend-configbackend--fm_backend) owns shared backend selection and metadata semantics.

## Setup

Install tmux with `brew install tmux` or your platform package manager.
The universal harness and toolchain requirements are in [`configuration.md`](configuration.md#toolchain).

tmux is the hard default when no explicit setting or runtime auto-detection selects another backend.
Select it explicitly with local `config/backend` containing `tmux`, with `FM_BACKEND=tmux` for one launch, or by asking Firstmate to use tmux.
An explicit selection is also the opt-out from Herdr or cmux runtime auto-detection.

No provisioning is required before the first task.

## Watching the crew

For the best visible experience, launch the primary harness inside a tmux session:

```sh
tmux new -s firstmate
```

Crew tasks become windows in that session.
`tmux display-message -p '#S'` prints its name.
If the primary harness runs outside tmux, Firstmate creates or reuses a detached session named `firstmate`:

```sh
tmux attach -t firstmate
```

Each task window is named `fm-<id>`.

```sh
tmux list-windows -t <session-name>
tmux select-window -t <session-name>:fm-<id>
```

Typing into an attached task window is authoritative direct intervention.
Routine supervision does not require attachment: `bin/fm-peek.sh <id>` captures a bounded tail and `FM_HOME=<home> bin/fm-send.sh <id> '<text>'` steers the recorded endpoint.

Verify setup by spawning a small task and confirming its `fm-<id>` window appears in the selected session.

## Current behavior and safety

### Agent liveness probe

A target-existence check proves only that the pane exists.
The deeper tmux agent-liveness probe first verifies exact window membership, then reads process names to distinguish a running harness from a bare idle shell.
It classifies recognized Claude, Codex, OpenCode, Pi, pi-signed, Grok, Kimi, Cursor, and Muse process identities as `alive`, common shells as `dead`, an authoritatively absent window as `missing`, unreadable state as `unreadable`, and every other process as `ambiguous`.
Only `dead` and `missing` authorize recovery because a false dead result could launch a duplicate agent.

For positive attribution, the probe combines two independent name sources rather than making either one load-bearing.
`#{pane_current_command}` and the pane tty foreground process group's kernel `comm` values expose different name fields, and which one retains executable identity is platform-dependent.
The foreground probe also reads argv[0] so an exact harness install-path component can carry the verdict when the other fields expose a rewritten process name.
Either source naming a verified harness is enough for `alive`, because a false `dead` is the one verdict that can start a duplicate agent on a live worktree, while a readable foreground process group settles the negative verdicts.

Scoping the second source to the foreground process group rather than to the pane's descendants is deliberate: a harness-named process left running in the background of an otherwise idle pane must not read as an agent.
The same scoping covers multi-process launchers without a special case, so the Pi Launcher path is attributed through its `pi-signed` wrapper and `pi` engine even though its title is the exact foreground command `pi-launcher`.
Direct executable identities `pi`, `pi-signed`, and `Pi` remain accepted exactly, and similar or prefixed process names are not accepted through those exact Pi-family entries.
Muse is likewise anchored to the exact `muse` launcher identity or the installed `muse-bin-<version>` prefix, so unrelated names such as `musescore` and `amuse` remain ambiguous.
Cursor is identified from its exact `cursor-agent` identity or versioned install tree in the foreground process path or structured argv[0]; a bare `node` or unrelated `agent` remains ambiguous.

The CI-enforced portable regression and opt-in real-harness drift guard follow the split owned by `.agents/skills/firstmate-coding-guidelines/SKILL.md`.
Run the real-harness guard after any harness upgrade and before trusting refreshed evidence.

### Composer, busy state, and delivery

Agent liveness and composer safety are separate checks.
The tmux reader is a thin adapter over the fleet-wide classifier in `bin/fm-composer-lib.sh`: it contributes one styled full-pane capture, the `#{cursor_y}` cursor row, and foreground-process identity probes, and the shape containing the cursor - a complete bordered box (titled bottom borders tolerated), a bare agent-glyph row with its wrapped input, opencode's left bar, or Pi's identity-corroborated separator pair - normally decides the verdict.
Real text in an identified shape is pending, while only positively proven emptiness reads empty.
A blank or otherwise unidentified cursor row is `unknown` and every consumer defers, except that a foreground process proven to be Cursor is re-read cursorlessly because Cursor parks its terminal cursor below its footer.
That identity-gated exception preserves the strict container-proof rule for every other pane, so a modal dialog, a dead shell between stale rules, or a mid-redraw pane is never an injection target.
The shared classifier accepts a shell glyph as an empty agent composer only inside a bordered container.
A bare shell prompt is `unknown`, so away-mode escalation is never injected into a dead shell.

Busy state is not read from rendered text on this backend.
A task's busy, idle, unknown, or dead verdict comes from the semantic busy-state contract owned by `bin/fm-busy-lib.sh`; [architecture](architecture.md#busy-state-is-semantic-per-adapter) owns its boundaries.
The one remaining rendered-tail reader is Grok's isolated fallback inside that contract, which can only classify a Grok task.
The submit acknowledgement and away-mode supervisor-pane busy guard below still consult rendered output, but only to decide whether input can be delivered, never to decide recorded task state.
The supervisor guard selects only the detected primary harness's signature rather than a global union of vendor patterns.

`bin/fm-tmux-lib.sh` owns exact type-and-submit mechanics.
It types a message once and retries Enter only until the composer clears.
Only a proven empty composer is a positive delivery acknowledgement.
Text left in established structure remains `pending`, text in ambiguous structure remains unproven, and unreadable or unsafe state remains unknown.
`fm-send.sh` reports every unconfirmed verdict as a failure instead of retyping or assuming delivery.

OpenCode 1.18.4 has one busy-queue exception.
While OpenCode is mid-turn, Enter queues the message but leaves its text visible until the turn completes.
After the normal retry budget, only structurally proven pending text in a provably busy pane is accepted as queued, while an idle pane remains `pending` as a genuine swallowed Enter.
Ambiguous pending text never receives the busy-queue conversion.
A second, baseline-gated conversion covers harnesses whose mid-turn screen the classifier cannot identify (Pi replaces its separated composer while working): when and only when the pane was idle before the text was typed, an idle-to-busy transition across the submit's own Enter confirms delivery, the same turn-started signal Herdr reads natively.
Without that baseline, an `unknown` verdict is preserved untouched, so a busy-looking pane can never convert an unread composer into a confirmation.
`tests/fm-tmux-submit-busy.test.sh` covers busy and idle panes with proven, ambiguous, and cleared composers.

## Limits and regression entry points

- tmux is the reference path and supports secondmate homes.
- The OpenCode busy-queue exception is tmux-specific; Herdr retains its separately documented gap.

```sh
tests/fm-backend-tmux-smoke.test.sh
tests/fm-tmux-agent-liveness.test.sh
tests/fm-harness-liveness-drift-live-e2e.test.sh
tests/fm-composer-ghost.test.sh
tests/fm-kimi-harness.test.sh
tests/fm-cursor-harness.test.sh
tests/fm-muse-harness.test.sh
tests/fm-tmux-submit-busy.test.sh
tests/fm-bootstrap.test.sh
```

An idle pane reports the shell's own name; a live foreground process reports its own name; the pane reverts to the shell's name the moment that process exits - exactly the alive/dead signal the probe needs.

A second case matters for a harness that shells out to subcommands while it runs (git, npm, no-mistakes, ...): does `pane_current_command` report the harness or the subcommand?
Verified the same session: a persisting parent process running a child command (`bash -c 'echo start; sleep 30; echo end'`, where the parent bash stays alive waiting on its own child) reports the PARENT's own name (`bash`) throughout, not the child's (`sleep`) - so a harness that survives while it shells out stays correctly classified as alive.
(A single-simple-command `bash -c "sleep 30"` is a different, unrelated case: bash execs directly into `sleep`, replacing itself, so the reported name changes because the process itself became `sleep` - not because tmux "saw through" to a child.)

The classifier (`fm_backend_tmux_agent_alive`) maps the observed name to `alive`, `dead`, or `unknown`:

- `alive` - the name contains `claude`, `codex`, `opencode`, or `grok`. All four were confirmed to run as their own literal process name (`ps -ef`, 2026-07-07): `claude` and `codex` and `opencode` are each a native compiled binary (`file` reports Mach-O), so their `comm` is their own binary name with no interpreter wrapper to hide behind.
- `dead` - the name is a bare shell (`zsh`, `bash`, `sh`, `dash`, `ash`, `ksh`, `mksh`, `tcsh`, `csh`, `fish`).
- `unknown` - anything else, including an unreadable pane.

### Known gap: `pi` cannot be confidently classified

`pi` is a `#!/usr/bin/env node` script (confirmed via its shebang and installed path, 2026-07-07), so a live `pi` agent's pane reports `node` as its `pane_current_command`, not `pi` - verified by running a long-lived `node -e` script in a pane and confirming its foreground process is a genuine child reachable via `pgrep -P <pane_pid>` with an inspectable `ps -o args=` (the same technique `bin/fm-harness.sh`'s own self-detection uses when walking UP its ancestry), while `pi --version` itself was observed to exit too quickly under the same pane to reliably capture its live foreground state - real `pi` invocations were not available to test.
Since `node` is also the generic name for a plain interpreter session, any future JS-based harness, or someone's unrelated node script, there is no way to attribute a bare `node` foreground process back to `pi` specifically from outside the pane without deeper (and fragile) argument introspection.
The classifier deliberately reports `unknown` for `node`/`python`/`python3` rather than guess - per the secondmate-liveness sweep's correctness bar, a wrong `alive` is harmless but a wrong `dead` spins up a duplicate agent, so an unresolvable case must never be treated as confidently dead.
Practical effect: a dead `pi` secondmate is not auto-healed by the liveness sweep today; it is reported as `skipped: liveness probe inconclusive` instead, which still surfaces it for a human to act on.
Resolving this would need either a `pi`-specific env marker inspectable from outside the process (mirroring `PI_CODING_AGENT=true`, which `bin/fm-harness.sh` already uses for self-detection but which is not readable from a different process without deeper introspection) or accepting the argument-inspection fragility - not attempted here.

## Worktree-path discovery: two races, multiple defenses

tmux is a session provider only, so [treehouse](https://github.com/kunchenguid/treehouse) still owns the worktree: `bin/fm-spawn.sh` runs `treehouse get` inside the new window and then polls that pane's cwd through `fm_backend_tmux_current_path` until it moves off the project clone.

Two independent races can cause the discovery poll to read a bogus path:

### Race 1: a bad `display-message` target falls back to the active window

`tmux display-message -p -t <target> '#{pane_current_path}'` does not fail when `<target>` does not resolve.
It silently falls back to the ACTIVE client's window, prints that pane's path, and exits 0.
For the discovery poll that is a dangerous answer rather than an error - if the target were lost, the poll could accept firstmate's own pane path (the active window, since firstmate is the one driving tmux) as the crewmate's worktree, and the task's `worktree=` meta, turn-end hook, and harness exclude-path lines would all be written into the primary checkout.

### Race 2: a freshly created window reports the tmux server's cwd before its shell settles

`tmux new-window ... -c <project-dir>` creates a window whose shell will `chdir` into `<project-dir>`, but the window's first `#{pane_current_path}` read can report the TMUX SERVER's own cwd (firstmate's repo root) instead, before the shell has entered the `-c` directory.
This path differs from `PROJ_ABS_REAL` (so a naive "has the pane left the project?" poll accepts it immediately), yet the window id is CORRECT the whole time (so race #1's window-id guard does not fire).
Without further defenses the poll locks onto firstmate's own repo as the worktree, with all the same consequences.

### Defenses

Five defenses close both races, and they are independent on purpose:

- **Target verification in the read itself** (race #1 only).
  `fm_backend_tmux_current_path` takes an optional second argument, the expected window id.
  When it is supplied, the adapter reads `'#{window_id} #{pane_current_path}'` in ONE `display-message` call and checks that the window which answered is the window that was asked; a mismatch returns empty and exits non-zero instead of a plausible wrong path.
  Called with one argument it behaves exactly as before, so callers that do not know a window id are unaffected.
  This catches race #1 but not race #2 (the window id is correct in both cases).
- **No target to lose.** `fm_backend_tmux_create_task` and `fm-spawn.sh` both treat an empty window id from `tmux new-window -dP -F '#{window_id}'` as fatal.
  The adapter kills the just-created window first - it exists even when its id was not printed, and would otherwise trip the duplicate-name check when the same task id is retried - then fails.
  The spawn aborts rather than degrading from the stable window id to the rename-fragile `<session>:<window-name>` target form.
- **Repository identity in the poll itself** (race #2, and defense-in-depth for race #1).
  Before accepting a candidate path, the poll loop verifies it is the ROOT of a git worktree belonging to the same repository as the project clone (`git rev-parse --git-common-dir` equality, anchored as below).
  A transient pre-chdir path (the tmux server's cwd) is not a worktree root of the project, so the poll rejects it and keeps waiting.
  There is no early-accept for a path that stays wrong: any such shortcut would need a timing assumption about how long the pre-chdir window lasts, which is exactly the assumption that produced race #2.
  A permanently wrong path therefore just runs the poll budget out (60s by default; `FM_SPAWN_WORKTREE_TIMEOUT` overrides it with a positive integer number of seconds, and tests set it low to keep refusal cases fast), and the timeout error names the last candidate path and why it was rejected so the failure is diagnosable without a live pane.
- **Repository identity is anchored at the working-tree root, on both sides of the comparison** (the condition that makes every identity check sound).
  `git rev-parse` walks UP the tree, so a directory that is not a working-tree root of its own reports the identity of whatever repository ENCLOSES it.
  `git_worktree_common_dir_real` reports an identity only when the directory it is asked about is itself the ROOT of a git working tree, and empty otherwise, which is what distinguishes "a different repository" from "no repository" and "somewhere inside a repository".
  It anchors the check in both directions:
    - The **project** side: projects live at `$FM_HOME/projects/<name>`, inside firstmate's own repo by construction, so a project directory that is not a git repo (an interrupted clone, a hand-made directory) would otherwise be handed firstmate's OWN repository identity, and a pre-chdir read of firstmate's repo root would then match "the project's repository" and sail through both the poll and the backstop.
      Such a project has no identity at all, so nothing can be verified as a worktree of it; `fm-spawn.sh` refuses the spawn as a pre-flight check, before the backend creates the task window, naming the malformed project directory rather than blaming whatever path the pane happened to report.
      Refusing before window creation also keeps the failure retryable: an abort after creation would strand an `fm-<id>` window that collides with the duplicate-name check when the repaired project is retried under the same task id.
    - The **candidate** side: a pane path INSIDE the clone or one of its worktrees (a subdirectory the tmux server's cwd happened to sit in) would otherwise report the project's own repository, be accepted, and lock the poll onto a transient path - turning race #2 into a spurious isolation abort instead of a tangle, and failing every spawn for that project.
      Only a worktree ROOT of the project's repository is accepted; anything below one keeps the loop polling and is named in the timeout diagnostic.
- **Repository identity as the final backstop.** `fm-spawn.sh`'s `validate_spawn_worktree` requires the discovered worktree to belong to the project's own repository.
  A path belonging to a different one - firstmate's own repo or home, or another clone - aborts the spawn loudly instead of being recorded (see [`architecture.md`](architecture.md), "Worktrees, not branches in your checkout").
  This is the safety net that caught race #2 before the poll-level fix; it now serves as defense-in-depth for both races.

`tests/fm-tangle-guard.test.sh` pins the defenses hermetically: the two-field target verification against matching and mismatched window ids, the empty-window-id spawn abort, the refusal of a worktree that resolves into firstmate's own repo while a pooled worktree of the project is still accepted, the poll's rejection of a transient non-worktree path on the first read, and the refusal of a spawn whose non-repo project directory sits inside firstmate's own repo (the identity-inheritance case above, in the production `projects/`-inside-`FM_ROOT` layout).

## Limitations

None specific to tmux for the reference path itself - it is the fully verified reference backend, while Orca and cmux are the backends without secondmate support.
The agent-liveness probe above has one known gap (`pi`'s generic `node` process name, see above).
[`verification/runtime-backends.md`](verification/runtime-backends.md#tmux) records the active foreground-process and submit evidence.
