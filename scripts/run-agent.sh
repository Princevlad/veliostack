#!/usr/bin/env bash
# scripts/run-agent.sh T-0001 <owner>/<repo> main 30   (started by launch-task.sh, inside tmux)
set -uo pipefail
id="$1"; repo="$2"; base="$3"; max="$4"
FH="${FACTORY_HOME:-$HOME/factory}"
log="$FH/logs/$id"
export CLAUDE_CODE_RESTORE_CONFIG_FROM_BACKUP=1   # 2.1.353+: claude -p restores a damaged ~/.claude.json instead of exiting
export TASK_ID="$id" PORT=$((4000 + (10#${id#T-} % 100) * 10))
# keep the MacBook awake while this script runs; caffeinate exits when this script does
if command -v caffeinate >/dev/null; then caffeinate -is -w $$ >/dev/null 2>&1 & fi
mkdir -p "$FH/empty-gh" "$FH/claude-home"
start=$(date +%s)
# the agent gets no GitHub token, an empty gh config folder, no git credential helpers,
# and its own Claude Code profile folder instead of your personal ~/.claude
env -u GH_TOKEN -u GITHUB_TOKEN \
  CLAUDE_CONFIG_DIR="$FH/claude-home" GH_CONFIG_DIR="$FH/empty-gh" GIT_TERMINAL_PROMPT=0 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  gtimeout "${max}m" claude -p "$(cat "$log.prompt")" \
  --settings "$FH/vladstack/config/agent-settings.json" \
  --allowedTools "Read,Edit,Bash" --max-turns 40 --max-budget-usd 2.00 \
  --output-format json > "$log.json" 2> "$log.err"
code=$?
secs=$(( $(date +%s) - start ))
cost=$(jq -r '.total_cost_usd // "n/a"' "$log.json" 2>/dev/null || echo n/a)
# the agent's hand-off (scoped tasks): copy it to the logs; .vladstack/ is excluded from commits
handoff="none"
if [ -f .vladstack/result.md ]; then
  cp .vladstack/result.md "$log.handoff.md"
  handoff=$(sed -n 's/^status:[[:space:]]*//p' .vladstack/result.md | head -1 | tr -cd 'A-Za-z _-')
  handoff="${handoff:-unknown}"
fi
# commit on agent/$id before the gate; a failed check leaves this commit local
[ -n "$(git status --porcelain)" ] && git add -A && git commit -qm "$id: agent changes"

checks=""
checks_exit=0
# "$@" is the repo check. Its output lands in the checks log; checks is pass or fail.
run_repo_checks() {
  "$@" > "$log.checks.log" 2>&1
  checks_exit=$?
  if [ "$checks_exit" -eq 0 ]; then checks="pass"; else checks="fail"; fi
}

# pre-push gate: only after a clean agent exit that produced commits ahead of the base ref
if [ "$code" -eq 0 ] && [ "$(git rev-list --count "origin/$base..HEAD")" -gt 0 ]; then
  # three-dot diff: paths this branch changed since it diverged from origin/$base.
  # fail closed if that diff cannot be read
  if ! names=$(git diff --name-only "origin/$base...HEAD"); then
    printf 'could not diff against origin/%s\n' "$base" > "$log.checks.log"
    checks="fail"
    checks_exit=1
  else
    # protected paths from AGENTS.md, plus the guard hook and the settings that register it
    protected=$(printf '%s\n' "$names" | grep -E '^(\.github($|/)|evals/fixtures($|/)|evals/thresholds\.json$|config/agent-settings\.json$|scripts/guard-hook\.sh$)' || true)
    # a scoped task's test cases and scope are locked too
    for locked in "${VLADSTACK_TESTS_PATH:-}" "${VLADSTACK_SCOPE_PATH:-}"; do
      [ -n "$locked" ] && grep -qxF -- "$locked" <<< "$names" && protected=$(printf '%s\n%s' "$protected" "$locked" | sed '/^$/d')
    done
    if [ -n "$protected" ]; then
      {
        echo "protected paths modified:"
        printf '%s\n' "$protected"
      } > "$log.checks.log"
      checks="fail"
      checks_exit=1
    elif command -v make >/dev/null 2>&1 && [ -f Makefile ] && grep -qE '^test[[:space:]]*:($|[[:space:]:])' Makefile; then
      run_repo_checks make test
    elif [ -f tests/run.sh ]; then
      run_repo_checks bash tests/run.sh
    else
      printf 'checks: none\n' > "$log.checks.log"
      checks="none"
      checks_exit=0
    fi
  fi
  printf '{"id":"%s","exit":%s,"seconds":%s,"cost_usd":"%s","checks":"%s","checks_exit":%s,"handoff":"%s"}\n' \
    "$id" "$code" "$secs" "$cost" "$checks" "$checks_exit" "$handoff" > "$log.result.json"
  # push the branch only when the gate passed or the repo has no checks
  if [ "$checks" = "pass" ] || [ "$checks" = "none" ]; then
    GH_TOKEN="$(security find-generic-password -a factory -s gh-factory-token -w)"
    export GH_TOKEN
    git -c credential.helper= -c credential.helper='!gh auth git-credential' push -q -u origin "agent/$id"
    echo "pushed agent/$id (hand-off: $handoff)"
    # vladstack's job ends at the branch: you test it and raise the PR to staging yourself.
    # OPEN_PR=1 brings back one draft PR per task.
    if [ "${OPEN_PR:-0}" = 1 ]; then
      body="$log.prompt"; [ -f "$log.handoff.md" ] && body="$log.handoff.md"
      if [ -z "$(gh pr list --repo "$repo" --head "agent/$id" --state all --json number --jq '.[].number')" ]; then
        gh pr create --draft --repo "$repo" --base "$base" --head "agent/$id" \
          --title "$id" --body-file "$body"
      else echo "PR for agent/$id already exists, not opening another"; fi
    fi
  else
    echo "checks $checks (exit $checks_exit), not pushing agent/$id"
  fi
else
  printf '{"id":"%s","exit":%s,"seconds":%s,"cost_usd":"%s","handoff":"%s"}\n' \
    "$id" "$code" "$secs" "$cost" "$handoff" > "$log.result.json"
fi
echo "done: $(cat "$log.result.json")"
