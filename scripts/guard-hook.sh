#!/usr/bin/env bash
# scripts/guard-hook.sh — Claude Code PreToolUse hook. Exit 2 blocks the tool call.
# Seat belt during the run; scripts/run-agent.sh still checks the commit before push.
set -uo pipefail

deny() {
  printf 'guard-hook: %s\n' "$1" >&2
  exit 2
}

command -v jq >/dev/null 2>&1 || deny "jq is required"

payload=$(cat) || deny "could not read PreToolUse payload"
[ -n "$payload" ] || deny "empty PreToolUse payload"

tool=$(printf '%s' "$payload" | jq -r '.tool_name // empty') || deny "invalid PreToolUse JSON"
[ -n "$tool" ] || deny "PreToolUse payload has no tool_name"

# Match a repo-relative path or the same path at the end of an absolute path.
is_protected() {
  local path="$1"
  path="${path#./}"
  path="${path%\"}"
  path="${path#\"}"
  path="${path%\'}"
  path="${path#\'}"
  grep -Eq '(^|/)(\.github(/.*)?|evals/fixtures(/.*)?|evals/thresholds\.json|config/agent-settings\.json|scripts/guard-hook\.sh)$' <<< "$path" && return 0
  # a scoped task's test cases and scope, set by launch-task.sh
  local locked
  for locked in "${VLADSTACK_TESTS_PATH:-}" "${VLADSTACK_SCOPE_PATH:-}"; do
    [ -n "$locked" ] || continue
    case "$path" in "$locked"|*/"$locked") return 0 ;; esac
  done
  return 1
}

check_path() {
  local path="$1"
  [ -n "$path" ] || return 0
  if is_protected "$path"; then
    deny "blocked $tool of protected path $path"
  fi
}

bash_writes_protected() {
  local cmd="$1" target seg cmdname last
  local -a words
  # redirection targets: > file, >> file, >| file
  while IFS= read -r target; do
    [ -n "$target" ] || continue
    is_protected "$target" && return 0
  done < <(printf '%s\n' "$cmd" | grep -oE '>>?\|?[[:space:]]*[^[:space:];|&<>]+' | sed -E 's/^>>?\|?[[:space:]]*//')

  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    # shellcheck disable=SC2206 # intentional word split of one command segment
    words=($seg)
    [ "${#words[@]}" -gt 0 ] || continue
    cmdname="${words[0]##*/}"
    case "$cmdname" in
      rm|mv|touch|mkdir|rmdir|chmod|chown|truncate|tee|unlink|shred)
        for target in "${words[@]:1}"; do
          is_protected "$target" && return 0
        done
        ;;
      cp|install|ln)
        last="${words[${#words[@]}-1]}"
        is_protected "$last" && return 0
        ;;
      sed|perl)
        case " ${words[*]} " in
          *" -i "*|*" -i"*|*" -pi "*|*" -pi"*)
            for target in "${words[@]:1}"; do
              is_protected "$target" && return 0
            done
            ;;
        esac
        ;;
      git)
        case " ${words[*]} " in
          *" checkout "*|*" restore "*|*" rm "*|*" mv "*|*" apply "*)
            for target in "${words[@]:1}"; do
              is_protected "$target" && return 0
            done
            ;;
        esac
        ;;
    esac
  done < <(printf '%s\n' "$cmd" | sed -E 's/(\&\&|\|\||[;|])/\n/g')
  return 1
}

case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    paths=$(printf '%s' "$payload" | jq -r '
      .tool_input // {}
      | [ .file_path, .path, .notebook_path ]
      | map(select(type == "string" and . != ""))
      | .[]
    ') || deny "invalid tool_input"
    [ -n "$paths" ] || deny "blocked $tool with no file path"
    while IFS= read -r path; do
      check_path "$path"
    done <<< "$paths"
    ;;
  Bash)
    cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty') || deny "invalid Bash tool_input"
    if [ -n "$cmd" ] && bash_writes_protected "$cmd"; then
      deny "blocked Bash write to a protected path"
    fi
    ;;
esac

exit 0
