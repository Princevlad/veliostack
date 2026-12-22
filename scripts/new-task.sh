#!/usr/bin/env bash
# Usage: scripts/new-task.sh <owner>/<repo> "one-line prompt"
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git pull --rebase --quiet
n=$(find tasks -name 'T-*.md' | wc -l | tr -d ' ')
id=$(printf 'T-%04d' $((n + 1)))
printf 'id: %s\nrepo: %s\nbase: main\nmax_minutes: 30\nprompt: |\n  %s\n' \
  "$id" "$1" "$2" > "tasks/inbox/$id.md"
git add "tasks/inbox/$id.md"
git commit -qm "task: add $id"
git push -q
echo "$id"
