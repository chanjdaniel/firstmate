#!/usr/bin/env bash
# Behavior tests for the worktree-tangle guards.
#
# Firstmate is a treehouse-pooled git repo of itself: linked worktrees and
# secondmate homes all sit at a detached HEAD on the default branch, while the
# PRIMARY checkout (FM_ROOT) is a normal checkout on a real branch. The "tangle"
# is a crewmate branching/committing in the primary instead of its own worktree,
# stranding the primary on a feature branch. Two guards cover it:
#   GUARD 1 (prevention) - the brief asserts isolation before its branch step, and
#            fm-spawn refuses to launch unless the resolved worktree is isolated.
#   GUARD 2 (detection)  - fm-guard and fm-bootstrap alarm when the primary is on
#            a feature branch, and stay silent on the default branch or detached.
# These cases pin: the shared lib's branch classification, the fm-guard banner,
# the fm-bootstrap problem line, the brief assertion ordering, and the fm-spawn
# abort - all hermetic over temp git repos and fakebins.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# shellcheck source=/dev/null
. "$ROOT/bin/fm-tangle-lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-tangle-guard)
fm_git_identity fmtest fmtest@example.invalid

# A fresh git repo on `main` with one commit and a local origin. Echoes its path.
make_repo() {
  local dir=$1
  git init -q -b main "$dir"
  git -C "$dir" commit -q --allow-empty -m init
  fm_git_add_origin "$dir" "$dir.origin.git"
  printf '%s\n' "$dir"
}

# --- shared lib: branch classification --------------------------------------

# fm_primary_tangle_branch is the whole scoping decision: a NAMED non-default
# branch is the tangle; the default branch and detached HEAD are healthy.
test_lib_classification() {
  local repo n=0 label state branch expect out
  repo=$(make_repo "$TMP_ROOT/lib-repo")
  while IFS='|' read -r label state branch expect; do
    [ -n "$label" ] || continue
    n=$((n + 1))
    case "$state" in
      default)  git -C "$repo" checkout -q main ;;
      feature)  git -C "$repo" checkout -q -B "$branch" ;;
      detached) git -C "$repo" checkout -q main; git -C "$repo" checkout -q --detach ;;
    esac
    out=$(fm_primary_tangle_branch "$repo" || true)
    [ "$out" = "$expect" ] || fail "$label: expected tangle='$expect', got '$out'"
  done <<'ROWS'
on the default branch is healthy|default||
on a feature branch is the tangle|feature|fm/readme-restructure-d3|fm/readme-restructure-d3
detached HEAD on default is healthy (worktrees, secondmate homes)|detached||
ROWS
  # A non-git directory is not a tangle and must not error.
  out=$(fm_primary_tangle_branch "$TMP_ROOT" || true)
  [ -z "$out" ] || fail "non-git dir wrongly reported a tangle: '$out'"
  pass "fm_primary_tangle_branch: feature branch alarms; default/detached/non-git stay silent"
}

# --- GUARD 2a: fm-guard banner ----------------------------------------------

run_guard() {
  # Scope the guard to a temp repo as the primary checkout; state lives under it.
  FM_ROOT_OVERRIDE="$1" FM_HOME="$1" "$ROOT/bin/fm-guard.sh" 2>&1
}

test_guard_banner() {
  local repo out
  repo=$(make_repo "$TMP_ROOT/guard-repo")

  out=$(run_guard "$repo")
  assert_not_contains "$out" "WORKTREE TANGLE" "guard alarmed while primary was on main"

  git -C "$repo" checkout -q --detach
  out=$(run_guard "$repo")
  assert_not_contains "$out" "WORKTREE TANGLE" "guard alarmed on a detached HEAD (legitimate worktree state)"

  git -C "$repo" checkout -q -B fm/tangle-aa1
  out=$(run_guard "$repo")
  assert_contains "$out" "WORKTREE TANGLE" "guard did not alarm on a feature branch in the primary"
  assert_contains "$out" "fm/tangle-aa1" "guard banner did not name the offending branch"
  assert_contains "$out" "checkout main" "guard banner did not print the restore remediation"
  out=$(FM_GUARD_READ_ONLY=1 run_guard "$repo")
  assert_contains "$out" "WORKTREE TANGLE" "read-only guard did not keep the tangle alarm"
  assert_contains "$out" "read-only session must leave restore work" "read-only guard did not explain restore ownership"
  assert_not_contains "$out" "checkout main" "read-only guard printed a state-changing restore command"
  pass "fm-guard: bordered tangle banner fires only for a feature branch and suppresses repair commands in read-only mode"
}

# --- GUARD 2b: fm-bootstrap problem line ------------------------------------

run_bootstrap() {
  # No projects/ under the home keeps fleet sync inert; grep isolates the line.
  FM_ROOT_OVERRIDE="$1" FM_HOME="$1" "$ROOT/bin/fm-bootstrap.sh" 2>/dev/null
}

test_bootstrap_line() {
  local repo out
  repo=$(make_repo "$TMP_ROOT/bootstrap-repo")

  out=$(run_bootstrap "$repo" | grep '^TANGLE:' || true)
  [ -z "$out" ] || fail "bootstrap emitted a TANGLE line while on main: $out"

  git -C "$repo" checkout -q --detach
  out=$(run_bootstrap "$repo" | grep '^TANGLE:' || true)
  [ -z "$out" ] || fail "bootstrap emitted a TANGLE line on a detached HEAD: $out"

  git -C "$repo" checkout -q -B fm/tangle-bb2
  out=$(run_bootstrap "$repo" | grep '^TANGLE:' || true)
  assert_contains "$out" "fm/tangle-bb2" "bootstrap did not report the tangled branch"
  assert_contains "$out" "checkout main" "bootstrap TANGLE line lacked the restore remediation"
  out=$(FM_ROOT_OVERRIDE="$repo" FM_HOME="$repo" FM_BOOTSTRAP_DETECT_ONLY=1 "$ROOT/bin/fm-bootstrap.sh" 2>/dev/null | grep '^TANGLE:' || true)
  assert_contains "$out" "fm/tangle-bb2" "detect-only bootstrap did not report the tangled branch"
  assert_contains "$out" "read-only session must leave restore work" "detect-only bootstrap did not explain restore ownership"
  assert_not_contains "$out" "checkout main" "detect-only bootstrap printed a state-changing restore command"
  pass "fm-bootstrap: TANGLE problem line fires only for a feature branch and suppresses repair commands in detect-only mode"
}

# --- GUARD 1a: brief isolation assertion ------------------------------------

# The generated ship brief must carry the isolation assertion AHEAD of the
# `git checkout -b` step, so the crewmate verifies its worktree before branching.
test_brief_assertion_precedes_branch() {
  local home brief iso br
  home="$TMP_ROOT/brief-home"
  mkdir -p "$home/data"
  FM_HOME="$home" "$ROOT/bin/fm-brief.sh" tangle-brief-cc3 alpha --mode no-mistakes >/dev/null 2>&1
  brief="$home/data/tangle-brief-cc3/brief.md"
  assert_present "$brief" "brief was not scaffolded"
  assert_grep "blocked: launched in primary checkout, not an isolated worktree" "$brief" \
    "brief is missing the isolation blocked-status contract"
  assert_grep "The path check is authoritative" "$brief" \
    "brief must make the path check authoritative"
  assert_no_grep "A reliable test that you are in a linked worktree" "$brief" \
    "brief must not present git-dir/common-dir as decisive"
  assert_no_grep "they are identical in the primary checkout" "$brief" \
    "brief must not claim the primary checkout has identical git dirs"
  iso=$(grep -n 'launched in primary checkout, not an isolated worktree' "$brief" | head -1 | cut -d: -f1)
  br=$(grep -n 'git checkout -b fm/' "$brief" | head -1 | cut -d: -f1)
  if [ -z "$iso" ] || [ -z "$br" ]; then
    fail "brief missing assertion ($iso) or branch step ($br)"
  fi
  [ "$iso" -lt "$br" ] || fail "isolation assertion (line $iso) must precede the branch step (line $br)"
  pass "fm-brief: ship brief asserts worktree isolation before the branch step"
}

# --- GUARD 1b: fm-spawn isolation abort -------------------------------------

# A fake tmux that reports FM_FAKE_PANE_PATH as the post-`treehouse get` pane cwd
# (so the spawn's worktree-resolution loop resolves to a path we control), names
# the session on '#S', and swallows window ops. Echoes the fakebin dir.
make_spawn_fakebin() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
if [ -n "${FM_FAKE_TMUX_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$FM_FAKE_TMUX_LOG"
fi
case "$*" in
  *"#{window_id} #{pane_current_path}"*)
    printf '@fakewid %s\n' "${FM_FAKE_PANE_PATH:-}"
    exit 0
    ;;
  *"#{pane_current_path}"*)
    printf '%s\n' "${FM_FAKE_PANE_PATH:-}"
    exit 0
    ;;
esac
case "${1:-}" in
  display-message) printf 'firstmate\n'; exit 0 ;;
  new-window) printf '@fakewid\n'; exit 0 ;;
  list-windows) exit 0 ;;
  has-session|new-session|send-keys|set-window-option) exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  fm_fake_exit0 "$fakebin" treehouse
  printf '%s\n' "$fakebin"
}

run_spawn() {
  local home=$1 id=$2 proj=$3 pane=$4 fakebin=$5
  mkdir -p "$home/data/$id"
  printf 'brief\n' > "$home/data/$id/brief.md"
  FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$pane" TMUX="fake,1,0" \
    FM_SPAWN_WORKTREE_TIMEOUT=3 \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" "$id" "$proj" codex --mode no-mistakes --yolo off 2>&1
}

test_spawn_isolation_abort() {
  local home proj fakebin out status
  home="$TMP_ROOT/spawn-home"
  mkdir -p "$home/data"
  proj=$(make_repo "$TMP_ROOT/spawn-proj")
  fakebin=$(make_spawn_fakebin "$TMP_ROOT/spawn-fake")
  # A genuine isolated linked worktree of the project, detached on the default.
  git -C "$proj" worktree add -q --detach "$TMP_ROOT/spawn-wt" >/dev/null 2>&1
  mkdir -p "$TMP_ROOT/spawn-notgit" "$proj/sub"

  # Abort: the pane never reaches a worktree of the project (a plain non-git dir).
  # Unlike a candidate that resolves to a DIFFERENT real repository (the
  # dangerous case tested below, which the poll never early-accepts because
  # accepting it risks tangling with that other repo), a candidate that is not
  # a repository at all carries no such risk, so the poll accepts it once two
  # consecutive reads agree and lets validate_spawn_worktree's backstop name
  # the specific reason - faster and more specific than running the full poll
  # out to a generic timeout.
  out=$(run_spawn "$home" abort-notgit-dd4 "$proj" "$TMP_ROOT/spawn-notgit" "$fakebin"); status=$?
  expect_code 1 "$status" "spawn into a non-worktree dir should abort"
  assert_contains "$out" "did not yield an isolated worktree" "non-worktree spawn lacked the validate_spawn_worktree backstop error"
  assert_contains "$out" "worktree root 'none'" "non-worktree spawn's backstop error did not name the missing worktree root"
  assert_absent "$home/state/abort-notgit-dd4.meta" "aborted spawn must not record meta"

  # Abort: the pane resolves INTO the primary checkout (a subdir of PROJ_ABS).
  # git's lookup walks UP, so this path reports the project's own repository - the
  # poll must still refuse it, because a candidate has to BE a worktree root, not
  # merely sit somewhere inside the project's repository.
  out=$(run_spawn "$home" abort-primary-ee5 "$proj" "$proj/sub" "$fakebin"); status=$?
  expect_code 1 "$status" "spawn landing inside the primary checkout should abort"
  assert_contains "$out" "did not enter a worktree of $proj" "primary-checkout spawn lacked the poll timeout error"
  assert_contains "$out" "last pane path seen: $proj/sub (inside the project repository but not the root of a worktree)" \
    "poll accepted a path inside the project repository that is not a worktree root"
  assert_absent "$home/state/abort-primary-ee5.meta" "aborted spawn must not record meta"

  # Abort: the pane resolves INTO a genuine worktree, but below its root. Same
  # anchoring requirement: only the worktree ROOT is an acceptable candidate.
  mkdir -p "$TMP_ROOT/spawn-wt/sub"
  out=$(run_spawn "$home" abort-wtsub-gg7 "$proj" "$TMP_ROOT/spawn-wt/sub" "$fakebin"); status=$?
  expect_code 1 "$status" "spawn landing below a worktree root should abort"
  assert_contains "$out" "last pane path seen: $TMP_ROOT/spawn-wt/sub (inside the project repository but not the root of a worktree)" \
    "poll accepted a subdirectory of a worktree instead of the worktree root"
  assert_absent "$home/state/abort-wtsub-gg7.meta" "aborted spawn must not record meta"

  # Proceed: the pane resolves to a genuine, isolated worktree.
  out=$(run_spawn "$home" ok-isolated-ff6 "$proj" "$TMP_ROOT/spawn-wt" "$fakebin"); status=$?
  expect_code 0 "$status" "spawn into a genuine isolated worktree should succeed"
  assert_contains "$out" "spawned ok-isolated-ff6" "isolated spawn did not report success"
  assert_not_contains "$out" "did not yield an isolated worktree" "isolated spawn wrongly tripped the guard"
  pass "fm-spawn: aborts unless the resolved worktree is a genuine, isolated worktree"
}

# --- GUARD 1c: fm-spawn tmux window construction ----------------------------

# The prevention guard also depends on fm-spawn building robust tmux commands
# under a non-default tmux config (base-index 1, automatic-rename on). A RECORDING
# fake tmux logs every invocation and returns a sentinel window id, so these
# assertions pin the command construction deterministically, with no live tmux:
#   - window creation targets the session with a trailing colon (append form), so
#     tmux appends at the next free index instead of the active window index, which
#     collides under base-index 1;
#   - the window id is captured (-P -F #{window_id}) and automatic-rename/allow-rename
#     are disabled so the fm-<id> name survives treehouse cd'ing into the worktree;
#   - the treehouse-get send-keys and the worktree wait loop target that stable
#     window id, never the (possibly-renamed) name - a lost name would let
#     display-message fall back to the active client's window and misread firstmate's
#     OWN pane as the worktree, tangling a hook into the primary checkout.
make_spawn_record_fakebin() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
[ -n "${FM_TMUX_REC:-}" ] && printf 'tmux %s\n' "$*" >> "$FM_TMUX_REC"
case "$*" in
  *"#{window_id} #{pane_current_path}"*)
    printf '@spawnwid %s\n' "${FM_FAKE_PANE_PATH:-}"
    exit 0
    ;;
  *"#{pane_current_path}"*)
    printf '%s\n' "${FM_FAKE_PANE_PATH:-}"
    exit 0
    ;;
esac
case "${1:-}" in
  display-message) printf 'firstmate\n'; exit 0 ;;
  new-window) printf '%s\n' "@spawnwid"; exit 0 ;;
  list-windows) exit 0 ;;
  has-session|new-session|send-keys|set-window-option) exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  fm_fake_exit0 "$fakebin" treehouse
  printf '%s\n' "$fakebin"
}

run_spawn_record() {
  local home=$1 id=$2 proj=$3 pane=$4 fakebin=$5 rec=$6
  mkdir -p "$home/data/$id"
  printf 'brief\n' > "$home/data/$id/brief.md"
  FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$pane" TMUX="fake,1,0" \
    FM_TMUX_REC="$rec" \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" "$id" "$proj" codex --mode no-mistakes --yolo off 2>&1
}

test_spawn_tmux_window_construction() {
  local home proj fakebin rec wt out status
  home="$TMP_ROOT/spawn-rec-home"
  mkdir -p "$home/data"
  proj=$(make_repo "$TMP_ROOT/spawn-rec-proj")
  fakebin=$(make_spawn_record_fakebin "$TMP_ROOT/spawn-rec-fake")
  rec="$TMP_ROOT/spawn-rec.log"
  : > "$rec"
  wt="$TMP_ROOT/spawn-rec-wt"
  git -C "$proj" worktree add -q --detach "$wt" >/dev/null 2>&1

  out=$(run_spawn_record "$home" rec-win-gg7 "$proj" "$wt" "$fakebin" "$rec"); status=$?
  expect_code 0 "$status" "spawn into a genuine worktree should succeed"
  assert_contains "$out" "spawned rec-win-gg7" "recording spawn did not report success"

  # Bug 1 fix: append-form window creation (trailing colon on the session target).
  assert_grep "new-window -dP -F #{window_id} -t firstmate: -n fm-rec-win-gg7" "$rec" \
    "new-window must append at the session (trailing colon) and capture the window id"
  assert_no_grep "new-window -dP -F #{window_id} -t firstmate -n" "$rec" \
    "new-window must not target the bare session name (collides under base-index 1)"

  # Bug 2 fix (a): pin the window name against automatic-rename / allow-rename.
  assert_grep "set-window-option -t @spawnwid automatic-rename off" "$rec" \
    "must disable automatic-rename on the spawned window"
  assert_grep "set-window-option -t @spawnwid allow-rename off" "$rec" \
    "must disable allow-rename on the spawned window"

  # Bug 2 fix (b): treehouse-get and the worktree wait loop target the stable id.
  assert_grep "send-keys -t @spawnwid treehouse get Enter" "$rec" \
    "treehouse get must be sent to the stable window id"
  assert_grep "display-message -p -t @spawnwid #{window_id} #{pane_current_path}" "$rec" \
    "the worktree wait loop must query the stable window id (now with window_id verification), not the name"

  pass "fm-spawn: appends windows by session-colon, pins the name, and targets the window id"
}

# --- Fix: tmux path-read target verification ----------------------------------

# The fm_backend_tmux_current_path function now accepts an optional
# expected_window_id. When given, it reads both #{window_id} and
# #{pane_current_path} in one display-message call and verifies the resolved
# window matches. Without the second arg, behavior is unchanged (backward
# compatible). This test runs in a subprocess with a fake tmux on PATH that
# always reports window @0; mismatched expected ids must fail.
test_tmux_path_read_target_verification() {
  local dir fakebin
  dir=$(fm_test_tmproot tmux-target-verify)
  fakebin=$(fm_fakebin "$dir")

  # Fake tmux: always returns @0 /home/user/wt for the two-field form, and
  # /home/user/wt for the single-field (backward-compat) form.
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "$*" in
  *"#{window_id} #{pane_current_path}"*)
    printf '@0 /home/user/wt\n'
    exit 0
    ;;
  *"#{pane_current_path}"*)
    printf '/home/user/wt\n'
    exit 0
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"

  PATH="$fakebin:$PATH" FM_ROOT="$ROOT" FM_BACKEND_LIB_DIR="$ROOT/bin" bash -c '
    . "$1/bin/fm-backend.sh" 2>/dev/null
    fm_backend_source tmux 2>/dev/null || { echo "FAIL: source"; exit 99; }
    out=$(fm_backend_tmux_current_path "@0" || true)
    [ "$out" = "/home/user/wt" ] || { echo "FAIL: no-expected-id returned [$out]"; exit 1; }
    out=$(fm_backend_tmux_current_path "@0" "@0" || true)
    [ "$out" = "/home/user/wt" ] || { echo "FAIL: matching-id returned [$out]"; exit 1; }
    if out=$(fm_backend_tmux_current_path "@9" "@9" 2>/dev/null); then
      echo "FAIL: mismatched-id should fail (resolved @0, expected @9)"; exit 1
    fi
    echo "PASS"
  ' _ "$ROOT" || fail "tmux path read target verification failed in subprocess"

  pass "fm_backend_tmux_current_path: verifies resolved window id matches expected, fails on mismatch"
}

# --- Fix: empty WID aborts spawn ----------------------------------------------

# A fake tmux whose new-window returns empty (simulating a tmux crash or
# edge-case empty output that set -e does not catch) must cause fm-spawn to
# abort with a clear error, never silently degrading WT_TARGET.
make_spawn_emptywid_fakebin() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
[ -n "${FM_TMUX_REC:-}" ] && printf 'tmux %s\n' "$*" >> "$FM_TMUX_REC"
case "$*" in
  *"#{pane_current_path}"*) printf '%s\n' "${FM_FAKE_PANE_PATH:-}"; exit 0 ;;
esac
case "${1:-}" in
  display-message) printf 'firstmate\n'; exit 0 ;;
  new-window) exit 0 ;;   # succeeds but prints nothing (simulates empty WID)
  list-windows) exit 0 ;;
  has-session|new-session|send-keys|set-window-option|kill-window) exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  fm_fake_exit0 "$fakebin" treehouse
  printf '%s\n' "$fakebin"
}

test_spawn_empty_wid_abort() {
  local home proj fakebin out status wt rec
  home="$TMP_ROOT/spawn-ew-home"
  mkdir -p "$home/data/ew-abort-hh8"
  printf 'brief\n' > "$home/data/ew-abort-hh8/brief.md"
  proj=$(make_repo "$TMP_ROOT/spawn-ew-proj")
  fakebin=$(make_spawn_emptywid_fakebin "$TMP_ROOT/spawn-ew-fake")
  wt="$TMP_ROOT/spawn-ew-wt"
  git -C "$proj" worktree add -q --detach "$wt" >/dev/null 2>&1
  rec="$TMP_ROOT/spawn-ew-rec"
  : > "$rec"

  out=$(FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" FM_TMUX_REC="$rec" \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" ew-abort-hh8 "$proj" codex --mode no-mistakes --yolo off 2>&1); status=$?
  expect_code 1 "$status" "spawn with empty WID should abort"
  assert_contains "$out" "tmux did not return a window id" "empty-WID spawn did not report the clear error"
  assert_absent "$home/state/ew-abort-hh8.meta" "aborted empty-WID spawn must not record meta"
  # new-window already created the window, so the abort must not leak it: a
  # retry of the same task id would otherwise trip the duplicate-name check.
  assert_grep "kill-window -t firstmate:fm-ew-abort-hh8" "$rec" \
    "the empty-WID abort must kill the orphan window it created"

  pass "fm-spawn: aborts with clear error and kills the orphan window when tmux returns an empty window id"
}

# --- Fix: validate_spawn_worktree rejects foreign-repository worktrees --------

# The backstop is REPOSITORY identity, not path containment: the discovered
# worktree must share a git common dir with the project clone. That rejects
# firstmate's own repo (FM_ROOT), firstmate's home (FM_HOME, e.g. a secondmate
# home distinct from FM_ROOT), and any other clone, while still accepting a
# legitimate pooled worktree of the project wherever it lives - including a
# repo-relative treehouse pool under the clone itself, which sits INSIDE FM_HOME
# by construction (projects live at $FM_HOME/projects/<name>).
test_spawn_isolation_rejects_firstmate_paths() {
  local home proj fakebin out status fm_root home_repo pooled pooled_wt nongit_proj
  home="$TMP_ROOT/spawn-rej-home"
  proj=$(make_repo "$TMP_ROOT/spawn-rej-proj")
  fakebin=$(make_spawn_fakebin "$TMP_ROOT/spawn-rej-fake")
  git -C "$proj" worktree add -q --detach "$TMP_ROOT/spawn-rej-wt" >/dev/null 2>&1
  fm_root=$(cd "$ROOT" && pwd -P)
  # A foreign clone living inside FM_HOME (FM_HOME != FM_ROOT here, as in a
  # secondmate home): a git toplevel, but not a worktree of the project.
  home_repo=$(make_repo "$home/projects/other-clone")
  # The project's own pool worktree, placed under the clone the way a
  # treehouse.toml with `root = "./"` places it - inside FM_HOME.
  pooled=$(make_repo "$home/projects/pooled-proj")
  pooled_wt="$pooled/.treehouse/1"
  git -C "$pooled" worktree add -q --detach "$pooled_wt" >/dev/null 2>&1

  # Helper: create brief and run spawn for a given id, project, and pane path.
  rej_run() {
    local id=$1 project=$2 pane=$3
    mkdir -p "$home/data/$id"
    printf 'brief\n' > "$home/data/$id/brief.md"
    FM_ROOT_OVERRIDE="$fm_root" FM_HOME="$home" \
      FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
      FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
      FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$pane" TMUX="fake,1,0" \
      FM_SPAWN_WORKTREE_TIMEOUT=3 \
      PATH="$fakebin:$PATH" \
      "$ROOT/bin/fm-spawn.sh" "$id" "$project" codex --mode no-mistakes --yolo off 2>&1
  }

  # Reject: fake pane path resolves to FM_ROOT itself. When the project IS a git
  # repo, the poll's own repo-identity gate refuses the foreign path and never
  # accepts it, so the spawn dies at the poll timeout rather than reaching the
  # backstop; either way it aborts and records no meta.
  out=$(rej_run rej-root-ii9 "$proj" "$fm_root"); status=$?
  expect_code 1 "$status" "spawn into FM_ROOT should abort"
  assert_contains "$out" "did not enter a worktree of $proj" "FM_ROOT spawn was not refused by the poll"
  assert_contains "$out" "last pane path seen: $fm_root (not a worktree of the project repository)" \
    "FM_ROOT poll refusal did not report the last-seen candidate path and its reason"
  assert_absent "$home/state/rej-root-ii9.meta" "refused spawn must not record meta"

  # Reject: fake pane path resolves to another clone inside FM_HOME.
  out=$(rej_run rej-home-jj0 "$proj" "$home_repo"); status=$?
  expect_code 1 "$status" "spawn into a foreign repo inside FM_HOME should abort"
  assert_contains "$out" "did not enter a worktree of $proj" "FM_HOME spawn was not refused by the poll"
  assert_absent "$home/state/rej-home-jj0.meta" "refused spawn must not record meta"

  # A project directory with no repository identity of its own has nothing a
  # worktree could belong to, so no pane path can ever be valid. The spawn is
  # refused before the first pane read, naming the malformed project directory
  # rather than blaming whatever path the pane happened to report.
  nongit_proj="$TMP_ROOT/spawn-rej-nongit-proj"
  mkdir -p "$nongit_proj"

  out=$(rej_run rej-nongit-root-l3 "$nongit_proj" "$fm_root"); status=$?
  expect_code 1 "$status" "spawn from a non-git project directory should abort"
  assert_contains "$out" "project directory '$nongit_proj' is not a git working-tree root" \
    "non-git project rejection did not name the malformed project directory"
  assert_not_contains "$out" "last pane path seen" \
    "non-git project spawn must fail before polling the pane, not after"
  assert_absent "$home/state/rej-nongit-root-l3.meta" "refused spawn must not record meta"

  out=$(rej_run rej-nongit-home-m4 "$nongit_proj" "$home_repo"); status=$?
  expect_code 1 "$status" "spawn from a non-git project directory should abort regardless of the pane path"
  assert_contains "$out" "project directory '$nongit_proj' is not a git working-tree root" \
    "non-git project rejection did not name the malformed project directory"
  assert_absent "$home/state/rej-nongit-home-m4.meta" "refused spawn must not record meta"

  # Accept: genuine isolated worktree (not inside FM_ROOT/FM_HOME).
  out=$(rej_run ok-isolated-j1 "$proj" "$TMP_ROOT/spawn-rej-wt"); status=$?
  expect_code 0 "$status" "spawn into a genuine isolated worktree should succeed"
  assert_not_contains "$out" "not a worktree of the project repository" "isolated spawn wrongly tripped the guard"

  # Accept: repo-relative pool worktree of the project, inside FM_HOME.
  out=$(rej_run ok-pooled-k2 "$pooled" "$pooled_wt"); status=$?
  expect_code 0 "$status" "spawn into the project's own repo-relative pool worktree should succeed"
  assert_not_contains "$out" "not a worktree of the project repository" "repo-relative pool worktree wrongly refused"

  pass "fm-spawn: foreign-repo paths in FM_ROOT/FM_HOME are refused by the poll (and a project directory with no repository identity is refused before it), while pooled worktrees of the project are accepted"
}

# --- Fix: poll loop rejects transient non-worktree paths on first read ---------

# A fake tmux that returns a bogus (non-worktree) path on the first poll read,
# and the real worktree path from the second read onward. The window id is stable
# (always @transientwid) so the PR #4 window-id verification passes - only the
# repo-identity check in the poll loop can reject the bogus first read.
make_spawn_transient_fakebin() {
  local dir=$1 bogus_path=$2 wt=$3 fb="$1/fakebin" counter="$1/poll-count"
  mkdir -p "$fb"
  : > "$counter"
  cat > "$fb/tmux" <<SH
#!/usr/bin/env bash
set -u
case "\${1:-}" in
  display-message)
    for a in "\$@"; do case "\$a" in *"#{window_id} #{pane_current_path}"*)
      printf x >> "$counter"
      if [ "\$(wc -c < "$counter")" -le 1 ]; then
        printf '@transientwid %s\\n' "$bogus_path"
      else
        printf '@transientwid %s\\n' "$wt"
      fi
      exit 0
    ;; *pane_current_path*)
      printf x >> "$counter"
      if [ "\$(wc -c < "$counter")" -le 1 ]; then
        printf '%s\\n' "$bogus_path"
      else
        printf '%s\\n' "$wt"
      fi
      exit 0
    ;; esac; done
    printf 'firstmate\\n'; exit 0 ;;
  new-window) printf '@transientwid\\n'; exit 0 ;;
  list-windows) exit 0 ;;
  has-session|new-session|send-keys|set-window-option) exit 0 ;;
esac
exit 0
SH
  chmod +x "$fb/tmux"
  fm_fake_exit0 "$fb" treehouse
  printf '%s\n' "$fb"
}

run_spawn_transient() {
  local home=$1 id=$2 proj=$3 fakebin=$4
  mkdir -p "$home/data/$id"
  printf 'brief\n' > "$home/data/$id/brief.md"
  FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 TMUX="fake,1,0" \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" "$id" "$proj" codex --mode no-mistakes --yolo off 2>&1
}

test_spawn_poll_rejects_transient_cwd() {
  local home proj wt bogus fakebin out status
  home="$TMP_ROOT/spawn-transient-home"
  mkdir -p "$home/data"
  proj=$(make_repo "$TMP_ROOT/spawn-transient-proj")
  wt="$TMP_ROOT/spawn-transient-wt"
  git -C "$proj" worktree add -q --detach "$wt" >/dev/null 2>&1

  # Case 1: first read is a non-git directory (e.g. a temp dir the shell briefly
  # passed through). The repo-identity check rejects it because git_common_dir_real
  # returns empty for a non-git path. The poll keeps going and accepts the real
  # worktree on the second read.
  bogus="$TMP_ROOT/spawn-transient-bogus1"
  mkdir -p "$bogus"
  fakebin=$(make_spawn_transient_fakebin "$TMP_ROOT/spawn-transient-fake1" "$bogus" "$wt")
  out=$(run_spawn_transient "$home" transient-nongit-mm4 "$proj" "$fakebin"); status=$?
  expect_code 0 "$status" "spawn should succeed when the first poll read is a transient non-git path"$'\n'"$out"
  assert_contains "$out" "spawned transient-nongit-mm4" "spawn did not report success for transient-nongit case"
  assert_contains "$out" "worktree=$wt" "spawn recorded wrong worktree for transient-nongit case (expected $wt)"
  assert_not_contains "$out" "did not yield an isolated worktree" "transient-nongit spawn wrongly tripped the isolation guard"

  # Case 2: first read is firstmate's own repo root - the exact real-world bug.
  # This path IS a git repo, but of a DIFFERENT repository than the project, so
  # git_common_dir_real differs and the poll rejects it. The window id is stable
  # the whole time (PR #4's guard passes), so only the repo-identity check catches
  # this.
  bogus=$(cd "$ROOT" && pwd -P)
  fakebin=$(make_spawn_transient_fakebin "$TMP_ROOT/spawn-transient-fake2" "$bogus" "$wt")
  out=$(run_spawn_transient "$home" transient-fmroot-nn5 "$proj" "$fakebin"); status=$?
  expect_code 0 "$status" "spawn should succeed when the first poll read is firstmate's own repo root"$'\n'"$out"
  assert_contains "$out" "spawned transient-fmroot-nn5" "spawn did not report success for transient-fmroot case"
  assert_contains "$out" "worktree=$wt" "spawn recorded wrong worktree for transient-fmroot case (expected $wt)"
  assert_not_contains "$out" "not a worktree of the project repository" "transient-fmroot spawn wrongly tripped the isolation guard"

  pass "fm-spawn: poll loop rejects a transient pre-chdir path (non-git or foreign-repo) on the first read, keeps polling, and accepts the real worktree"
}

# The identity checks resolve a repository by asking git about a directory, and
# git's lookup walks UP the tree. Projects live at $FM_HOME/projects/<name>,
# INSIDE firstmate's own repo, so a project directory that is not a repo of its
# own (an interrupted clone, a hand-made dir) would inherit firstmate's OWN
# repository identity - and a pre-chdir read of firstmate's repo root would then
# "match the project's repository", passing both the poll gate and the backstop
# and recording firstmate's primary checkout as the crewmate's worktree.
# The identity predicate is anchored at the git working-tree ROOT so a non-repo
# directory has NO identity, which is what makes the refusal hold. This case is
# built in the production shape (project nested inside the FM_ROOT repo), which
# is what test_spawn_isolation_rejects_firstmate_paths' non-git cases - project
# outside every repo - cannot detect.
test_spawn_nongit_project_inside_fm_root() {
  local home fm_root proj fakebin out status tmuxlog
  fm_root=$(make_repo "$TMP_ROOT/spawn-nested-fmroot")
  home="$fm_root"
  # The project directory exists but is not a git repo, and it is nested inside
  # firstmate's own repo exactly as a real projects/<name> clone would be.
  proj="$fm_root/projects/broken-clone"
  mkdir -p "$proj"
  fakebin=$(make_spawn_fakebin "$TMP_ROOT/spawn-nested-fake")
  tmuxlog="$TMP_ROOT/spawn-nested-tmux.log"
  : > "$tmuxlog"

  # The pane reports firstmate's own repo root - the pre-chdir read of race #2.
  mkdir -p "$home/data/nested-nongit-p8"
  printf 'brief\n' > "$home/data/nested-nongit-p8/brief.md"
  out=$(FM_ROOT_OVERRIDE="$fm_root" FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$fm_root" TMUX="fake,1,0" \
    FM_SPAWN_WORKTREE_TIMEOUT=3 FM_FAKE_TMUX_LOG="$tmuxlog" \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" nested-nongit-p8 "$proj" codex --mode no-mistakes --yolo off 2>&1); status=$?

  expect_code 1 "$status" "spawn must abort when a non-repo project nested in FM_ROOT would inherit firstmate's repo identity"$'\n'"$out"
  assert_contains "$out" "project directory '$proj' is not a git working-tree root" \
    "nested non-git project spawn was not refused by the anchored repo-identity check"
  assert_absent "$home/state/nested-nongit-p8.meta" \
    "refused spawn must not record meta (firstmate's own repo root as worktree=)"
  # The refusal is a PRE-FLIGHT check: refusing after the backend created fm-<id>
  # would strand an orphan window that collides with the duplicate-name check when
  # the repaired clone is retried under the same task id.
  assert_not_contains "$(cat "$tmuxlog")" "new-window" \
    "non-repo project was refused only AFTER the task window was created"

  pass "fm-spawn: a non-repo project nested inside FM_ROOT cannot inherit firstmate's repository identity, and is refused before any window is created"
}

# The poll budget is an env knob. A value that is not a positive integer makes
# `seq 1 <bad>` empty, which would silently collapse the loop to zero iterations:
# the poll would never read the pane at all and the spawn would die reporting an
# unreadable pane, pointing the operator at tmux rather than at their env value.
# A bad value must warn and fall back to the default budget instead. Driving it
# with a pane that already sits in the real worktree keeps the case fast: a live
# loop breaks on its first read, a collapsed one never runs.
test_spawn_poll_timeout_knob_validation() {
  local home proj wt fakebin out status bad id n
  home="$TMP_ROOT/spawn-knob-home"
  mkdir -p "$home/data"
  proj=$(make_repo "$TMP_ROOT/spawn-knob-proj")
  wt="$TMP_ROOT/spawn-knob-wt"
  git -C "$proj" worktree add -q --detach "$wt" >/dev/null 2>&1
  fakebin=$(make_spawn_fakebin "$TMP_ROOT/spawn-knob-fake")

  n=0
  for bad in 0 abc 12s; do
    n=$((n + 1))
    id="knob-bad$n-q2"
    mkdir -p "$home/data/$id"
    printf 'brief\n' > "$home/data/$id/brief.md"
    out=$(FM_ROOT_OVERRIDE='' FM_HOME="$home" \
      FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
      FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
      FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" \
      FM_SPAWN_WORKTREE_TIMEOUT="$bad" \
      PATH="$fakebin:$PATH" \
      "$ROOT/bin/fm-spawn.sh" "$id" "$proj" codex --mode no-mistakes --yolo off 2>&1); status=$?

    expect_code 0 "$status" "FM_SPAWN_WORKTREE_TIMEOUT='$bad' must fall back to the default budget, not collapse the poll loop"$'\n'"$out"
    assert_contains "$out" "ignoring FM_SPAWN_WORKTREE_TIMEOUT='$bad'" \
      "invalid poll-timeout value '$bad' was not reported to the operator"
    assert_contains "$out" "worktree=$wt" "poll did not run with an invalid FM_SPAWN_WORKTREE_TIMEOUT='$bad'"
    assert_not_contains "$out" "no pane path could be read" \
      "FM_SPAWN_WORKTREE_TIMEOUT='$bad' misreported the failure as an unreadable pane"
  done

  # A valid value is honored silently.
  mkdir -p "$home/data/knob-ok-r3"
  printf 'brief\n' > "$home/data/knob-ok-r3/brief.md"
  out=$(FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" \
    FM_SPAWN_WORKTREE_TIMEOUT=3 \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" knob-ok-r3 "$proj" codex --mode no-mistakes --yolo off 2>&1); status=$?
  expect_code 0 "$status" "a valid FM_SPAWN_WORKTREE_TIMEOUT should spawn cleanly"$'\n'"$out"
  assert_not_contains "$out" "ignoring FM_SPAWN_WORKTREE_TIMEOUT" \
    "a valid FM_SPAWN_WORKTREE_TIMEOUT was wrongly rejected"

  pass "fm-spawn: an invalid FM_SPAWN_WORKTREE_TIMEOUT warns and falls back to the default poll budget"
}

test_lib_classification
test_guard_banner
test_bootstrap_line
test_brief_assertion_precedes_branch
test_spawn_isolation_abort
test_spawn_tmux_window_construction
test_tmux_path_read_target_verification
test_spawn_empty_wid_abort
test_spawn_isolation_rejects_firstmate_paths
test_spawn_poll_rejects_transient_cwd
test_spawn_nongit_project_inside_fm_root
test_spawn_poll_timeout_knob_validation
