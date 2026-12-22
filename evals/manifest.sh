#!/usr/bin/env bash
# evals/manifest.sh <worktree> <prompt-file> <out.json>
# Records what one run was given: CLI version, pinned model, settings and instruction-file hashes.
set -uo pipefail
wt="$1"; prompt="$2"; out="$3"
h() { { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1"; } | cut -c1-16; }
files=$( { cd "$wt" && find . -path ./.git -prune -o \( -name AGENTS.md -o -name CLAUDE.md -o -name CLAUDE.local.md -o -path './.claude/rules/*' \) -type f -print | sort; } )
repo_json=$(for f in $files; do printf '{"path":"%s","sha":"%s"}\n' "$f" "$(h "$wt/$f")"; done | jq -s .)
home_json=$(for f in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$HOME/.claude/settings.json"; do
  [ -f "$f" ] && printf '{"path":"%s","sha":"%s"}\n' "$f" "$(h "$f")"; done | jq -s .)
jq -n --arg cli "$(claude --version 2>/dev/null | head -1)" --arg model "${EVAL_MODEL:-unpinned}" \
  --arg prompt_sha "$(h "$prompt")" --arg mem "${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-0}" \
  --argjson repo "$repo_json" --argjson home "$home_json" --arg date "$(date -u +%FT%TZ)" \
  '{date:$date, cli:$cli, model:$model, auto_memory_disabled:($mem=="1"), prompt_sha:$prompt_sha, repo_instruction_files:$repo, home_files:$home}' > "$out"
