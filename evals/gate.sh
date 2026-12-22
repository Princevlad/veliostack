#!/usr/bin/env bash
# evals/gate.sh [thresholds.json]: newest results file per suite and condition must meet its floor
set -uo pipefail
th="${1:-evals/thresholds.json}"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
checked=0; failed=0
printf '| suite | cond | file | pass_rate | min | cost_per_pass | max | result |\n|---|---|---|---|---|---|---|---|\n' >> "$summary"
while read -r row; do
  suite=$(jq -r .suite <<<"$row"); cond=$(jq -r .cond <<<"$row")
  min=$(jq -r .min_pass_rate <<<"$row"); max=$(jq -r '.max_cost_per_pass_usd // "null"' <<<"$row")
  f=$(ls -1 evals/results/*-"$suite"-"${cond//[:\/]/_}".jsonl 2>/dev/null | sort | tail -1)
  if [ -z "$f" ]; then
    echo "FAIL $suite/$cond: no results file"; failed=$((failed+1)); continue
  fi
  checked=$((checked+1))
  s=$(evals/score.sh "$f" | jq -c --arg c "$cond" '.[] | select(.cond == $c)')
  pr=$(jq -r .pass_rate <<<"$s"); cpp=$(jq -r '.cost_per_pass_usd // "null"' <<<"$s")
  ok=$(jq -n --argjson pr "$pr" --argjson min "$min" --argjson cpp "$cpp" --argjson max "$max" \
    '$pr >= $min and ($max == null or ($cpp != null and $cpp <= $max))')
  if [ "$ok" = true ]; then res=pass; else res=FAIL; failed=$((failed+1)); fi
  echo "$res $suite/$cond: pass_rate $pr (min $min), cost_per_pass $cpp (max $max), $f"
  echo "| $suite | $cond | $(basename "$f") | $pr | $min | $cpp | $max | $res |" >> "$summary"
done < <(jq -c '.[]' "$th")
echo "gate: checked $checked results files, $failed failed"
echo "gate: checked $checked results files, $failed failed" >> "$summary"
[ "$checked" -gt 0 ] && [ "$failed" -eq 0 ]
