#!/usr/bin/env bash
# scripts/launch-task.sh tasks/running/T-0001.md
# A task with a `scope:` field is a scoped build: its test cases are registered on the inspector
# (when INSPECTOR_URL is set) and the agent's prompt is prompts/build-task.md with the task's fields filled in.
# Exit 5: a scoped task whose scope or tests file is missing, or whose tests could not be registered.
set -euo pipefail
FH="${FACTORY_HOME:-$HOME/factory}"
f="$1"
field() { sed -n "s/^$1: //p" "$f" | head -1; }
id=$(field id); repo=$(field repo); base=$(field base); max=$(field max_minutes)
scope=$(field scope); tests=$(field tests); scope_id=$(field scope_id); scope_version=$(field scope_version)
src="$FH/repos/$(basename "$repo")"
wt="$FH/work/$id"
log="$FH/logs/$id"
result_path=".vladstack/result.md"
mkdir -p "$FH/repos" "$FH/work" "$FH/logs"
sed -n '/^prompt: |/,$p' "$f" | tail -n +2 | sed 's/^  //' > "$log.task-prompt"
[ -d "$src" ] || gh repo clone "$repo" "$src"
git -C "$src" fetch -q origin "$base"
git -C "$src" worktree add -q -b "agent/$id" "$wt" "origin/$base"
# the agent's result file never lands in a commit
exclude="$(cd "$src" && cd "$(git rev-parse --git-common-dir)" && pwd)/info/exclude"
mkdir -p "$(dirname "$exclude")"
grep -qx '/.vladstack/' "$exclude" 2>/dev/null || echo '/.vladstack/' >> "$exclude"

if [ -n "$scope" ]; then
  : "${scope_id:=$(basename "$scope" .md)}"
  : "${scope_version:=1}"
  for p in "$scope" "$tests"; do
    if [ -z "$p" ] || [ ! -f "$wt/$p" ]; then
      echo "scoped task $id: missing file '${p:-tests:}' on $base, not starting" | tee "$log.launch.log"
      exit 5
    fi
  done
  # register and lock the test cases before the agent starts; only this script holds the key
  if [ -n "${INSPECTOR_URL:-}" ]; then
    sha=$( { shasum -a 256 "$wt/$tests" 2>/dev/null || sha256sum "$wt/$tests"; } | cut -d' ' -f1)
    key=$(security find-generic-password -a factory -s inspector-register-key -w)
    if ! curl -fsS -X POST "$INSPECTOR_URL/scopes/$scope_id/versions/$scope_version/tests" \
        -H "Authorization: Bearer $key" -H "X-Tests-Sha256: $sha" -H "X-Commit: $(git -C "$wt" rev-parse HEAD)" \
        -H "Content-Type: text/plain" --data-binary "@$wt/$tests" > "$log.register.log" 2>&1; then
      echo "scoped task $id: could not register tests on $INSPECTOR_URL, not starting" | tee -a "$log.launch.log"
      exit 5
    fi
    echo "registered $tests ($sha) as $scope_id v$scope_version"
  else
    echo "INSPECTOR_URL not set: tests not registered, the agent judges by run output" | tee "$log.launch.log"
  fi
  sed -e "s|{{TASK_ID}}|$id|g" -e "s|{{SCOPE_PATH}}|$scope|g" -e "s|{{TESTS_PATH}}|$tests|g" \
      -e "s|{{SCOPE_ID}}|$scope_id|g" -e "s|{{SCOPE_VERSION}}|$scope_version|g" -e "s|{{RESULT_PATH}}|$result_path|g" \
      "$FH/vladstack/prompts/build-task.md" > "$log.prompt"
  if [ -s "$log.task-prompt" ]; then
    printf '\n## Notes from the task\n\n' >> "$log.prompt"
    cat "$log.task-prompt" >> "$log.prompt"
  fi
else
  cp "$log.task-prompt" "$log.prompt"
fi

tmux new-session -d -s "$id" -c "$wt" \
  "FACTORY_HOME='$FH' OPEN_PR='${OPEN_PR:-0}' INSPECTOR_URL='${INSPECTOR_URL:-}' VLADSTACK_TESTS_PATH='$tests' VLADSTACK_SCOPE_PATH='$scope' '$FH/vladstack/scripts/run-agent.sh' $id $repo $base $max"
echo "started $id: tmux attach -t $id"
