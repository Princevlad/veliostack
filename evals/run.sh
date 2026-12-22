#!/usr/bin/env bash
# evals/run.sh <suite> <condition> <k>
# conditions: null | oracle | repo | none | variant:<file in evals/variants>
set -uo pipefail
suite="$1"; cond="$2"; k="${3:-3}"
repo_dir="${REPO_DIR:-$HOME/factory/repos/<eval-repo>}"
factory="${FACTORY_DIR:-$HOME/factory/vladstack}"
work="${WORK_DIR:-$HOME/factory/evalwork}"
results="${RESULTS_DIR:-$factory/evals/results}"
TO=$(command -v gtimeout || command -v timeout)   # gtimeout on macOS, timeout on Linux
mkdir -p "$results"
out="$results/$(date +%Y%m%d-%H%M)-$suite-${cond//[:\/]/_}.jsonl"
export CLAUDE_CODE_DISABLE_AUTO_MEMORY=1   # no memory carried between runs
export CLAUDE_CONFIG_DIR="${FACTORY_HOME:-$HOME/factory}/claude-home"   # the agent's own profile, so your personal ~/.claude never loads
if command -v caffeinate >/dev/null; then caffeinate -is -w $$ >/dev/null 2>&1 & fi   # keep the Mac awake until this script exits
agent=$(claude --version 2>/dev/null | head -1)

strip_instructions() {
  find . -path ./.git -prune -o \( -name AGENTS.md -o -name CLAUDE.md -o -name CLAUDE.local.md \) -type f -print0 | xargs -0 rm -f
  rm -rf .claude/rules   # rules files load alongside AGENTS.md, so they leak into none and variant runs
}

for t in "$factory/evals/$suite"/*/; do
  ID=; BASE=; FIX=; TEST_PATHS=; CHECK=; MAX_MIN=20
  source "$t/task.env"
  for r in $(seq 1 "$k"); do
    [ -f ~/factory/STOP ] && { echo "STOP file found, stopping"; exit 3; }
    wt="$work/$ID-${cond//[:\/]/_}-$r"
    rm -rf "$wt" && mkdir -p "$wt"
    git -C "$repo_dir" archive "$BASE" | tar -x -C "$wt"
    cd "$wt" || exit 1
    git init -q && git add -A && git -c user.email=eval@local -c user.name=eval commit -qm base
    case "$cond" in
      repo) ;;                                   # instruction files as committed
      none) strip_instructions ;;
      variant:*) strip_instructions; cp "$factory/evals/variants/${cond#variant:}" AGENTS.md ;;
    esac
    start=$(date +%s); code=0; cost=null
    if [ "$cond" = oracle ]; then
      git -C "$repo_dir" archive "$FIX" | tar -x -C "$wt"
    elif [ "$cond" != null ]; then
      "$TO" "${MAX_MIN}m" claude -p "$(cat "$t/prompt.md")" \
        --allowedTools "Read,Edit,Bash" --max-turns 40 --max-budget-usd 2.00 \
        --output-format json > "$wt.json" 2> "$wt.err"
      code=$?
      cost=$(jq -r '.total_cost_usd // "null"' "$wt.json" 2>/dev/null || echo null)
    fi
    secs=$(( $(date +%s) - start ))
    git -C "$repo_dir" archive "$FIX" $TEST_PATHS | tar -x -C "$wt"   # hidden tests
    if bash -c "$CHECK" > "$wt.check.log" 2>&1; then pass=1; else pass=0; fi
    printf '{"suite":"%s","task":"%s","cond":"%s","run":%s,"pass":%s,"exit":%s,"seconds":%s,"cost_usd":%s,"agent":"%s","date":"%s"}\n' \
      "$suite" "$ID" "$cond" "$r" "$pass" "$code" "$secs" "$cost" "$agent" "$(date -u +%FT%TZ)" >> "$out"
    cd "$factory" && rm -rf "$wt"
  done
done
echo "results: $out"
