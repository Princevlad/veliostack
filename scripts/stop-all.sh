#!/usr/bin/env bash
# scripts/stop-all.sh : block new claims, end every task session (only sessions named T-*) and stop running agents
FH="${FACTORY_HOME:-$HOME/factory}"
mkdir -p "$FH" && touch "$FH/STOP"
for s in $(tmux ls -F '#{session_name}' 2>/dev/null | grep '^T-' || true); do
  tmux kill-session -t "$s" && echo "killed $s"
done
# gtimeout runs the agent in its own process group, so killing the tmux session does not reach it
pkill -TERM -f -- "--settings $FH/vladstack/config/agent-settings.json" && echo "stopped running agents"
echo "STOP set. Remove $FH/STOP to resume."
