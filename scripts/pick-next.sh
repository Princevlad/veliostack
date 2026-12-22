#!/usr/bin/env bash
# scripts/pick-next.sh  (runs on the MacBook; no ssh)
set -euo pipefail
FH="${FACTORY_HOME:-$HOME/factory}"
MAX_PARALLEL="${MAX_PARALLEL:-2}"
cd "$FH/vladstack"
[ -f "$FH/STOP" ] && { echo "STOP file found, not claiming"; exit 3; }
running=$(tmux ls -F '#{session_name}' 2>/dev/null | grep -c '^T-' || true)
[ "$running" -ge "$MAX_PARALLEL" ] && { echo "already $running running (max $MAX_PARALLEL), not claiming"; exit 4; }
git pull --rebase --quiet
f=$(ls tasks/inbox/T-*.md 2>/dev/null | sort | head -1 || true)
[ -z "$f" ] && { echo "queue empty"; exit 0; }
id=$(basename "$f" .md)
git mv "$f" "tasks/running/$id.md"
git commit -qm "task: start $id"
git push -q
code=0
FACTORY_HOME="$FH" scripts/launch-task.sh "tasks/running/$id.md" || code=$?
if [ "$code" -eq 5 ]; then
  # a scoped task that cannot start (missing scope or tests, or tests not registered) moves to failed/
  git mv "tasks/running/$id.md" "tasks/failed/$id.md"
  git commit -qm "task: $id could not start"
  git push -q
  echo "$id moved to failed: see $FH/logs/$id.launch.log"
fi
exit "$code"
