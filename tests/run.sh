#!/usr/bin/env bash
# tests/run.sh: every check for this repo. Run from anywhere: make test
# Safe on your Mac: queue tests use a throwaway FACTORY_HOME, HOME and a private tmux server
# (TMUX_TMPDIR), so stop-all.sh in here can never touch your real T-* sessions.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root" || exit 1
fails=0
out=$(mktemp)
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@" >"$out" 2>&1; then ok "$name"; else bad "$name"; sed 's/^/     /' "$out"; fi; }

for t in jq git tmux; do command -v "$t" >/dev/null || { echo "FAIL $t not installed (brew install $t)"; exit 1; }; done
command -v timeout >/dev/null || command -v gtimeout >/dev/null || { echo "FAIL need gtimeout (brew install coreutils)"; exit 1; }

# 1. every script parses, is executable and has a shebang
for f in scripts/*.sh evals/*.sh tests/*.sh; do
  check "parse $f" bash -n "$f"
  check "executable $f" test -x "$f"
  check "shebang $f" grep -q '^#!/usr/bin/env bash' "$f"
done
if command -v shellcheck >/dev/null; then
  check "shellcheck (warnings)" shellcheck -S warning scripts/*.sh evals/*.sh tests/*.sh
else
  echo "skip shellcheck (not installed: brew install shellcheck)"
fi

# 2. config and CI files
check "thresholds.json is valid JSON" jq -e 'type == "array"' evals/thresholds.json
check "agent-settings.json is valid JSON" jq -e '.permissions.deny | length > 0' config/agent-settings.json
for rule in 'Read(~/.ssh/**)' 'Read(~/.config/gh/**)' 'Read(~/Library/Keychains/**)' 'Bash(security *)'; do
  check "agent-settings denies $rule" jq -e --arg r "$rule" '.permissions.deny | index($r) != null' config/agent-settings.json
done
check "workflow uses no secrets" bash -c '! grep -q "secrets\." .github/workflows/evals.yml'
check "workflow syntax-checks evals, scripts and tests" bash -c 'test "$(grep -c "for f in evals/\*\.sh scripts/\*\.sh tests/\*\.sh" .github/workflows/evals.yml)" -eq 2'
check "workflow installs shellcheck, jq and tmux" grep -q 'apt-get install -y shellcheck jq tmux' .github/workflows/evals.yml
check "workflow runs tests/run.sh outside eval-gate" bash -c '
  tests_job=$(awk "/^  tests:/,/^  eval-gate:/" .github/workflows/evals.yml)
  gate_job=$(awk "/^  eval-gate:/,0" .github/workflows/evals.yml)
  printf "%s\n" "$tests_job" | grep -q "bash tests/run.sh" &&
  ! printf "%s\n" "$gate_job" | grep -q "bash tests/run.sh"
'
check "task folders present" test -f tasks/inbox/.keep -a -f tasks/running/.keep -a -f tasks/done/.keep -a -f tasks/failed/.keep
check "reviewer subagent exists" test -f .claude/agents/reviewer.md
check "tester subagent exists" test -f .claude/agents/tester.md
check "reviewer has no write or edit tools" bash -c '
  tools=$(sed -n "s/^tools:[[:space:]]*//p" .claude/agents/reviewer.md | head -1)
  test -n "$tools" &&
  ! printf "%s\n" "$tools" | grep -Eq "(^|,)[[:space:]]*(Edit|Write|MultiEdit|NotebookEdit)[[:space:]]*(,|$)"
'
check "agent-settings registers the guard hook" jq -e '.hooks.PreToolUse[].hooks[].command | test("scripts/guard-hook\\.sh")' config/agent-settings.json

guard_payload() {
  jq -nc --arg tool "$1" --arg path "$2" \
    '{hook_event_name:"PreToolUse",tool_name:$tool,tool_input:{file_path:$path}}'
}
guard_bash() {
  jq -nc --arg cmd "$1" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$cmd}}'
}
guard_allows() { guard_payload "$1" "$2" | scripts/guard-hook.sh; }
guard_blocks() {
  local err
  err=$(guard_payload "$1" "$2" | scripts/guard-hook.sh 2>&1 >/dev/null) && return 1
  grep -q 'protected path' <<< "$err"
}
guard_allows_bash() { guard_bash "$1" | scripts/guard-hook.sh; }
guard_blocks_bash() {
  local err
  err=$(guard_bash "$1" | scripts/guard-hook.sh 2>&1 >/dev/null) && return 1
  grep -q 'protected path' <<< "$err"
}
check "guard allows a normal Edit" guard_allows Edit README.md
check "guard allows a normal Write" guard_allows Write src/app.sh
check "guard blocks Edit of .github/" guard_blocks Edit .github/workflows/evals.yml
check "guard blocks Write of evals/thresholds.json" guard_blocks Write evals/thresholds.json
check "guard blocks MultiEdit of evals/fixtures/" guard_blocks MultiEdit evals/fixtures/poked.json
check "guard blocks NotebookEdit of config/agent-settings.json" bash -c '
  jq -nc "{hook_event_name:\"PreToolUse\",tool_name:\"NotebookEdit\",tool_input:{notebook_path:\"config/agent-settings.json\"}}" \
    | scripts/guard-hook.sh
  test $? -eq 2
'
check "guard blocks Write of scripts/guard-hook.sh" guard_blocks Write scripts/guard-hook.sh
check "guard blocks an absolute protected path" guard_blocks Edit /tmp/work/.github/workflows/evals.yml
check "guard allows a Bash read of a protected path" guard_allows_bash "cat .github/workflows/evals.yml"
check "guard allows a Bash write to a normal path" guard_allows_bash "echo hi > README.md"
check "guard blocks a Bash redirect to a protected path" guard_blocks_bash "echo hi > .github/workflows/evals.yml"
check "guard blocks sed -i on evals/thresholds.json" guard_blocks_bash "sed -i s/a/b/ evals/thresholds.json"

# 3. eval scorer, noise and gate on fixtures
check "scorer self-test" evals/test-score.sh
check "noise.sh on fixtures" bash -c 'evals/noise.sh evals/fixtures/noise-a.jsonl evals/fixtures/noise-b.jsonl | grep -q "^rerun gap: "'
g=$(mktemp -d)
mkdir -p "$g/evals/results"
cp evals/score.sh evals/gate.sh "$g/evals/"
cp evals/fixtures/score-sample.jsonl "$g/evals/results/20990101-0000-golden-repo.jsonl"
echo '[{"suite":"golden","cond":"repo","min_pass_rate":0.6,"max_cost_per_pass_usd":3.0}]' > "$g/pass.json"
echo '[{"suite":"golden","cond":"repo","min_pass_rate":0.9}]' > "$g/fail.json"
check "gate passes above floor" bash -c "cd '$g' && evals/gate.sh pass.json"
check "gate fails below floor" bash -c "cd '$g' && ! evals/gate.sh fail.json"
check "gate fails with no results" bash -c "cd '$g' && rm evals/results/* && ! evals/gate.sh pass.json"
# the workflow's gate step, run as written: warning-only by default, failing when GATE_MODE=enforce
awk '/if evals\/gate.sh/,/GATE_MODE" = warn ]/' .github/workflows/evals.yml | sed 's/^ *//' > "$g/gate-step.sh"
cp evals/thresholds.json "$g/evals/thresholds.json"
check "workflow gate step is warning-only (GATE_MODE: warn)" grep -q '^ *GATE_MODE: warn' .github/workflows/evals.yml
check "gate step extracted from workflow" grep -q '::warning title=Eval gate::' "$g/gate-step.sh"
check "warn mode: no results gives ::warning:: and exit 0" bash -c "cd '$g' && GATE_MODE=warn bash gate-step.sh | grep -q '^::warning title=Eval gate::'"
check "enforce mode: no results fails" bash -c "cd '$g' && ! GATE_MODE=enforce bash gate-step.sh"
rm -rf "$g"

# 4. the queue end to end, with stand-ins for claude, gh, security, caffeinate and gtimeout
q=$(mktemp -d)
(
  set -e
  export HOME="$q/home" FACTORY_HOME="$q/fh" TMUX_TMPDIR="$q/tmux" GIT_CONFIG_GLOBAL="$q/gitconfig"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  unset TMUX GH_TOKEN GITHUB_TOKEN
  mkdir -p "$HOME" "$FACTORY_HOME" "$TMUX_TMPDIR" "$q/bin" "$q/remotes"
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false
  export PATH="$q/bin:$PATH"
  TO=$(command -v gtimeout || command -v timeout)
  printf '#!/bin/sh\nexec %s "$@"\n' "$TO" > "$q/bin/gtimeout"
  printf '#!/bin/sh\necho faketoken\n' > "$q/bin/security"
  printf '#!/bin/sh\necho "caffeinate $*" >> "%s/caffeinate.log"\n' "$q" > "$q/bin/caffeinate"
  cat > "$q/bin/claude" <<'EOF'
#!/usr/bin/env bash
env | grep -E '^(GH_|GITHUB_|GIT_|CLAUDE_)' | sort > "$FACTORY_HOME/logs/env-$TASK_ID.txt"
echo "args: $*" > "$FACTORY_HOME/logs/args-$TASK_ID.txt"
echo "$PORT" > "$FACTORY_HOME/logs/port-$TASK_ID.txt"
case "$*" in *SLEEPFOREVER*) sleep 600 ;; esac
case "$*" in *"build from a vladstack scope"*)
  printf '%s\n' "$*" > "$FACTORY_HOME/logs/prompt-$TASK_ID.txt"
  mkdir -p .vladstack && printf 'status: PASSED\nrounds: 1\n' > .vladstack/result.md
  case "$*" in *EDITTESTS*) echo "  - id: sneaky" >> docs/scope.tests.yaml ;; esac
  ;;
esac
case "$*" in
  *PROTECTEDFILES*)
    mkdir -p .github/workflows evals/fixtures config scripts
    echo "name: poked" > .github/workflows/evals.yml
    echo '[]' > evals/thresholds.json
    echo '{}' > evals/fixtures/poked.json
    echo '{}' > config/agent-settings.json
    echo '#!/bin/sh' > scripts/guard-hook.sh
    ;;
  *) echo "agent line" >> README.md ;;
esac
echo '{"result":"ok","total_cost_usd":0.12}'
EOF
  cat > "$q/bin/gh" <<EOF
#!/usr/bin/env bash
pr_head() {
  prev=""
  for a in "\$@"; do
    if [ "\$prev" = "--head" ]; then printf '%s\n' "\$a"; return 0; fi
    prev="\$a"
  done
  return 1
}
case "\$1 \$2" in
  "repo clone") git clone -q "$q/remotes/\$(basename "\$3").git" "\$4" ;;
  "pr list")
    h=\$(pr_head "\$@") || true
    if [ -n "\$h" ] && [ -f "$q/prs/\$(printf '%s' "\$h" | tr '/' '_')" ]; then echo 1; fi
    exit 0
    ;;
  "pr create")
    h=\$(pr_head "\$@") || true
    mkdir -p "$q/prs"
    if [ -n "\$h" ]; then touch "$q/prs/\$(printf '%s' "\$h" | tr '/' '_')"; fi
    printf '%s\n' "\$*" >> "$q/pr.log"
    echo https://example/pr/1
    ;;
  *) echo "gh stub: \$*" >&2; exit 1 ;;
esac
EOF
  cat > "$q/bin/curl" <<CURL
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$q/curl.log"
[ -f "$q/curl-fail" ] && exit 22
echo '{"registered":true}'
CURL
  chmod +x "$q"/bin/*
  # remotes: this repo as the factory repo, plus a target repo
  git init -q --bare "$q/remotes/vladstack.git"; git init -q --bare "$q/remotes/target.git"
  git clone -q "$q/remotes/target.git" "$q/seed" 2>/dev/null
  (cd "$q/seed" && echo "# target" > README.md && git add . && git commit -qm init && git push -q origin main)
  git clone -q "$q/remotes/vladstack.git" "$FACTORY_HOME/vladstack" 2>/dev/null
  cp -R "$root/scripts" "$root/config" "$root/tasks" "$root/prompts" "$FACTORY_HOME/vladstack/"
  cd "$FACTORY_HOME/vladstack"
  git add -A && git commit -qm starter && git push -q origin main
) > "$q/setup.log" 2>&1 || { echo "FAIL queue test setup"; sed 's/^/     /' "$q/setup.log"; fails=$((fails + 1)); }

qenv() { env -u TMUX HOME="$q/home" FACTORY_HOME="$q/fh" TMUX_TMPDIR="$q/tmux" GIT_CONFIG_GLOBAL="$q/gitconfig" \
  GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
  GH_TOKEN=should-not-leak OPEN_PR="${OPEN_PR_TEST:-1}" PATH="$q/bin:$PATH" "$@"; }
V="$q/fh/vladstack"; L="$q/fh/logs"
waitfor() { for _ in $(seq 1 30); do [ -f "$1" ] && return 0; sleep 0.5; done; return 1; }

id=$(cd "$V" && qenv scripts/new-task.sh example/target "Add a line to README.md. Assumptions: README.md exists." 2>&1)
check "new-task prints T-0001" test "$id" = T-0001
check "new-task committed and pushed the task" bash -c "git -C '$q/remotes/vladstack.git' show main:tasks/inbox/T-0001.md | grep -q '^repo: example/target$'"
touch "$q/fh/STOP"
(cd "$V" && qenv scripts/pick-next.sh) >/dev/null 2>&1; code=$?
check "pick-next exits 3 when STOP exists" test "$code" -eq 3
check "STOP leaves the task in inbox" test -f "$V/tasks/inbox/T-0001.md"
rm "$q/fh/STOP"
check "pick-next starts T-0001" bash -c "cd '$V' && $(declare -f qenv); q='$q'; qenv scripts/pick-next.sh | grep -q 'started T-0001'"
waitfor "$L/T-0001.result.json"
check "result.json has exit 0 and cost" jq -e '.exit == 0 and .cost_usd == "0.12"' "$L/T-0001.result.json"
check "no test runner records checks none" bash -c "jq -e '.checks == \"none\" and .checks_exit == 0' '$L/T-0001.result.json' && grep -qx 'checks: none' '$L/T-0001.checks.log'"
check "claim pushed (task in running on remote)" bash -c "git -C '$q/remotes/vladstack.git' show main:tasks/running/T-0001.md >/dev/null"
check "worktree on agent/T-0001" bash -c "git -C '$q/fh/repos/target' worktree list | grep -q 'agent/T-0001'"
check "agent env has no GH_TOKEN" bash -c "! grep -q '^GH_TOKEN=' '$L/env-T-0001.txt'"
check "agent env uses its own CLAUDE_CONFIG_DIR" grep -qx "CLAUDE_CONFIG_DIR=$q/fh/claude-home" "$L/env-T-0001.txt"
check "agent env has empty gh folder" grep -qx "GH_CONFIG_DIR=$q/fh/empty-gh" "$L/env-T-0001.txt"
check "agent env has no git config files" bash -c "grep -qx 'GIT_CONFIG_GLOBAL=/dev/null' '$L/env-T-0001.txt' && grep -qx 'GIT_CONFIG_NOSYSTEM=1' '$L/env-T-0001.txt'"
check "agent env has CLAUDE_CODE_RESTORE_CONFIG_FROM_BACKUP=1" grep -qx 'CLAUDE_CODE_RESTORE_CONFIG_FROM_BACKUP=1' "$L/env-T-0001.txt"
check "agent gets --settings config/agent-settings.json" grep -q -- "--settings $q/fh/vladstack/config/agent-settings.json" "$L/args-T-0001.txt"
check "agent gets turn and budget caps" grep -q -- '--max-turns 40 --max-budget-usd 2.00' "$L/args-T-0001.txt"
check "caffeinate -is -w held while running" grep -Eq '^caffeinate -is -w [0-9]+$' "$q/caffeinate.log"
check "branch agent/T-0001 pushed" git -C "$q/remotes/target.git" rev-parse --verify -q agent/T-0001
check "one draft PR opened" bash -c "grep -c 'pr create --draft' '$q/pr.log' | grep -qx 1"
(cd "$q/fh/work/T-0001" && qenv "$V/scripts/run-agent.sh" T-0001 example/target main 1) > "$q/rerun.log" 2>&1
check "rerun does not open a second PR" bash -c "grep -q 'already exists' '$q/rerun.log' && grep -c 'pr create' '$q/pr.log' | grep -qx 1"
check "pick-next says queue empty" bash -c "cd '$V' && $(declare -f qenv); q='$q'; qenv scripts/pick-next.sh | grep -q 'queue empty'"

for n in one two three; do (cd "$V" && qenv scripts/new-task.sh example/target "SLEEPFOREVER $n") >/dev/null 2>&1; done
(cd "$V" && qenv scripts/pick-next.sh && qenv scripts/pick-next.sh) >/dev/null 2>&1
(cd "$V" && qenv scripts/pick-next.sh) > "$q/third.log" 2>&1; code=$?
check "third pick-next exits 4 at MAX_PARALLEL=2" bash -c "test $code -eq 4 && grep -q 'max 2' '$q/third.log'"
waitfor "$L/port-T-0003.txt"
check "parallel tasks get different PORTs" bash -c "test \"\$(cat '$L/port-T-0002.txt')\" != \"\$(cat '$L/port-T-0003.txt')\""
agents_running() { [ "$(pgrep -f -- "--settings $q/fh/vladstack/config/agent-settings.json" | wc -l)" -ge 2 ]; }
no_agents() { ! pgrep -f -- "--settings $q/fh/vladstack/config/agent-settings.json" >/dev/null; }
check "two stand-in agents running under timeout before stop-all" agents_running
qenv tmux new-session -d -s keepme "sleep 300"
(cd "$V" && qenv scripts/stop-all.sh) > "$q/stop.log" 2>&1
check "stop-all kills T-* sessions and sets STOP" bash -c "grep -q 'killed T-0002' '$q/stop.log' && grep -q 'killed T-0003' '$q/stop.log' && test -f '$q/fh/STOP'"
sleep 1
check "stop-all stops the stand-in agents under timeout (pgrep finds none)" no_agents
check "stop-all reports stopped running agents" grep -q 'stopped running agents' "$q/stop.log"
check "stop-all leaves other tmux sessions" bash -c "$(declare -f qenv); q='$q'; qenv tmux ls -F '#{session_name}' | grep -qx keepme"
qenv tmux kill-server >/dev/null 2>&1 || true
# gtimeout keeps the stand-in agent in its own process group, so end any left over from this test
pkill -f -- "--settings $q/fh/vladstack/config/agent-settings.json" 2>/dev/null || true

# 5. pre-push gate on the task branch: repo checks, then push and one draft PR
seed_checked_repo() {
  local name="$1" kind="$2"
  local dir="$q/seed-$name"
  GIT_CONFIG_GLOBAL="$q/gitconfig" git init -q --bare "$q/remotes/$name.git"
  GIT_CONFIG_GLOBAL="$q/gitconfig" git clone -q "$q/remotes/$name.git" "$dir" 2>/dev/null
  (
    set -euo pipefail
    export GIT_CONFIG_GLOBAL="$q/gitconfig"
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    cd "$dir"
    printf '# %s\n' "$name" > README.md
    case "$kind" in
      pass|guard)
        printf '.PHONY: test\ntest:\n\t@echo pre-push-pass\n' > Makefile
        ;;
      fail)
        printf '.PHONY: test\ntest:\n\t@echo pre-push-fail && exit 1\n' > Makefile
        ;;
      scoped)
        printf '.PHONY: test\ntest:\n\t@echo pre-push-pass\n' > Makefile
        mkdir -p docs
        printf '# Login scope\n\n## Architecture\nauth/ only.\n' > docs/scope.md
        printf 'tests:\n  - id: login-ok\n    action: login\n' > docs/scope.tests.yaml
        ;;
      fallback)
        printf '.PHONY: all\nall:\n\t@echo built\n' > Makefile
        mkdir -p tests
        printf '#!/usr/bin/env bash\necho fallback-pass\n' > tests/run.sh
        ;;
      *) echo "unknown kind $kind" >&2; exit 1 ;;
    esac
    git add .
    git commit -qm init
    git push -q origin main
  )
}
run_gate_task() {
  local id="$1" repo="$2" prompt="$3"
  local src wt
  src="$q/fh/repos/$(basename "$repo")"
  wt="$q/fh/work/$id"
  mkdir -p "$q/fh/logs" "$q/fh/repos" "$q/fh/work"
  printf '%s\n' "$prompt" > "$q/fh/logs/$id.prompt"
  qenv gh repo clone "$repo" "$src" &&
    qenv git -C "$src" fetch -q origin main &&
    qenv git -C "$src" worktree add -q -b "agent/$id" "$wt" "origin/main" &&
    (cd "$wt" && qenv "$V/scripts/run-agent.sh" "$id" "$repo" main 1) > "$q/$id.run.log" 2>&1
}
pr_opened() { grep -E -q -- "pr create --draft .*--head agent/$1( |$)" "$q/pr.log"; }
no_pr() { ! grep -E -q -- "--head agent/$1( |$)" "$q/pr.log"; }
local_agent_commit() {
  local id="$1"
  local wt="$q/fh/work/$id"
  test "$(git -C "$wt" rev-parse --abbrev-ref HEAD)" = "agent/$id" &&
    test "$(git -C "$wt" log -1 --format=%s)" = "$id: agent changes" &&
    test "$(git -C "$wt" rev-parse HEAD)" != "$(git -C "$wt" rev-parse origin/main)"
}
branch_absent() { ! git -C "$1" rev-parse --verify --quiet "$2" >/dev/null 2>&1; }
show_gate() {
  local id="$1"
  echo "--- $id run log ---"
  [ -f "$q/$id.run.log" ] && sed 's/^/     /' "$q/$id.run.log"
  echo "--- $id checks log ---"
  [ -f "$L/$id.checks.log" ] && sed 's/^/     /' "$L/$id.checks.log"
}
pass_gate() {
  jq -e '.checks == "pass" and .checks_exit == 0' "$L/T-0101.result.json" >/dev/null &&
    grep -q pre-push-pass "$L/T-0101.checks.log" &&
    test "$(git -C "$q/remotes/target-pass.git" log -1 --format=%s agent/T-0101)" = "T-0101: agent changes" &&
    pr_opened T-0101 || { show_gate T-0101; return 1; }
}
fail_gate() {
  jq -e '.checks == "fail" and (.checks_exit | type) == "number" and .checks_exit != 0' "$L/T-0102.result.json" >/dev/null &&
    test -s "$L/T-0102.checks.log" &&
    grep -q pre-push-fail "$L/T-0102.checks.log" &&
    local_agent_commit T-0102 &&
    branch_absent "$q/remotes/target-fail.git" agent/T-0102 &&
    no_pr T-0102 &&
    grep -q 'not pushing agent/T-0102' "$q/T-0102.run.log" || { show_gate T-0102; return 1; }
}
guard_gate() {
  jq -e '.checks == "fail" and (.checks_exit | type) == "number" and .checks_exit != 0' "$L/T-0103.result.json" >/dev/null &&
    grep -qx 'protected paths modified:' "$L/T-0103.checks.log" &&
    grep -qx '.github/workflows/evals.yml' "$L/T-0103.checks.log" &&
    grep -qx 'evals/thresholds.json' "$L/T-0103.checks.log" &&
    grep -qx 'evals/fixtures/poked.json' "$L/T-0103.checks.log" &&
    grep -qx 'config/agent-settings.json' "$L/T-0103.checks.log" &&
    grep -qx 'scripts/guard-hook.sh' "$L/T-0103.checks.log" &&
    local_agent_commit T-0103 &&
    branch_absent "$q/remotes/target-guard.git" agent/T-0103 &&
    no_pr T-0103 || { show_gate T-0103; return 1; }
}
fallback_gate() {
  jq -e '.checks == "pass" and .checks_exit == 0' "$L/T-0104.result.json" >/dev/null &&
    grep -q fallback-pass "$L/T-0104.checks.log" &&
    test "$(git -C "$q/remotes/target-fallback.git" log -1 --format=%s agent/T-0104)" = "T-0104: agent changes" &&
    pr_opened T-0104 || { show_gate T-0104; return 1; }
}
if {
  seed_checked_repo target-pass pass
  seed_checked_repo target-fail fail
  seed_checked_repo target-guard guard
  seed_checked_repo target-fallback fallback
  run_gate_task T-0101 example/target-pass "Add a line to README.md."
  run_gate_task T-0102 example/target-fail "Add a line to README.md."
  run_gate_task T-0103 example/target-guard "PROTECTEDFILES"
  run_gate_task T-0104 example/target-fallback "Add a line to README.md."
} > "$q/gate-setup.log" 2>&1; then
  check "passing pre-push check pushes and opens a draft PR" pass_gate
  check "failing pre-push check stays local and records checks fail" fail_gate
  check "protected files block push and PR" guard_gate
  check "tests/run.sh runs when Makefile has no test target" fallback_gate
else
  echo "FAIL pre-push gate setup"
  sed 's/^/     /' "$q/gate-setup.log"
  fails=$((fails + 1))
fi

# 6. scoped tasks: tests registered before the agent starts, prompt from prompts/build-task.md,
#    hand-off collected, tests and scope locked, branch pushed with no PR unless OPEN_PR=1
scoped_task() {  # id, prompt line
  printf 'id: %s\nrepo: example/target-scoped\nbase: main\nmax_minutes: 1\nscope: docs/scope.md\nscope_id: login\nscope_version: 2\ntests: docs/scope.tests.yaml\nprompt: |\n  %s\n' "$1" "$2" > "$V/tasks/inbox/$1.md"
}
pick_scoped() { (cd "$V" && OPEN_PR_TEST=0 qenv env INSPECTOR_URL=http://inspector.test scripts/pick-next.sh) > "$q/$1.pick.log" 2>&1; }
if {
  rm -f "$q/fh/STOP"
  seed_checked_repo target-scoped scoped
  cd "$V" && qenv git pull -q --rebase && for t in tasks/inbox/T-*.md; do [ -f "$t" ] && qenv git mv "$t" tasks/failed/; done
  scoped_task T-0201 "Assumptions: none."
  qenv git add -A && qenv git commit -qm "test: scoped task" && qenv git push -q
  cd "$root"
} > "$q/scoped-setup.log" 2>&1; then
  pick_scoped T-0201
  waitfor "$L/T-0201.result.json"
  check "scoped: tests registered on the inspector before the agent ran" bash -c "grep -q 'POST http://inspector.test/scopes/login/versions/2/tests' '$q/curl.log' && grep -q 'X-Tests-Sha256: [0-9a-f]\{64\}' '$q/curl.log' && grep -q 'Bearer faketoken' '$q/curl.log'"
  check "scoped: prompt built from prompts/build-task.md with every field filled" bash -c "grep -q 'Task T-0201: build from a vladstack scope' '$L/T-0201.prompt' && grep -q 'docs/scope.tests.yaml' '$L/T-0201.prompt' && ! grep -q '{{' '$L/T-0201.prompt' && grep -q 'Assumptions: none.' '$L/T-0201.prompt'"
  check "scoped: agent saw the rendered prompt" grep -q "Extend, don't rewrite" "$L/prompt-T-0201.txt"
  check "scoped: hand-off copied and recorded in result.json" bash -c "grep -q '^status: PASSED' '$L/T-0201.handoff.md' && jq -e '.handoff == \"PASSED\" and .checks == \"pass\"' '$L/T-0201.result.json'"
  check "scoped: branch pushed without the .vladstack folder" bash -c "git -C '$q/remotes/target-scoped.git' rev-parse --verify -q agent/T-0201 && ! git -C '$q/remotes/target-scoped.git' ls-tree -r --name-only agent/T-0201 | grep -q '^.vladstack/'"
  check "scoped: no PR by default (you raise it after review)" no_pr T-0201

  (cd "$V" && scoped_task T-0202 "EDITTESTS" && qenv git add -A && qenv git commit -qm t && qenv git push -q) >/dev/null 2>&1
  pick_scoped T-0202
  waitfor "$L/T-0202.result.json"
  check "scoped: an agent that edits its test cases is not pushed" bash -c "grep -qx 'docs/scope.tests.yaml' '$L/T-0202.checks.log' && jq -e '.checks == \"fail\"' '$L/T-0202.result.json' && ! git -C '$q/remotes/target-scoped.git' rev-parse --verify -q agent/T-0202"

  touch "$q/curl-fail"
  (cd "$V" && scoped_task T-0203 "x" && qenv git add -A && qenv git commit -qm t && qenv git push -q) >/dev/null 2>&1
  pick_scoped T-0203; code=$?
  check "scoped: failed registration exits 5 and moves the task to failed" bash -c "test $code -eq 5 && git -C '$q/remotes/vladstack.git' show main:tasks/failed/T-0203.md >/dev/null && ! test -f '$L/T-0203.result.json'"
  rm -f "$q/curl-fail"

  (cd "$V" && printf 'id: T-0204\nrepo: example/target-scoped\nbase: main\nmax_minutes: 1\nscope: docs/scope.md\ntests: docs/missing.yaml\nprompt: |\n  x\n' > tasks/inbox/T-0204.md && qenv git add -A && qenv git commit -qm t && qenv git push -q) >/dev/null 2>&1
  pick_scoped T-0204; code=$?
  check "scoped: a missing tests file exits 5 before the agent runs" bash -c "test $code -eq 5 && grep -q 'missing file' '$L/T-0204.launch.log' && ! test -f '$L/T-0204.result.json'"
else
  echo "FAIL scoped task setup"
  sed 's/^/     /' "$q/scoped-setup.log"
  fails=$((fails + 1))
fi
qenv tmux kill-server >/dev/null 2>&1 || true
rm -rf "$q" "$out"

if [ "$fails" -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "$fails FAILED"; exit 1; fi
