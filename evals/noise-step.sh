#!/usr/bin/env bash
# evals/noise-step.sh: rerun gap of the last two golden/repo batches, for the run summary
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
last_two=$(ls -1 evals/results/*-golden-repo.jsonl 2>/dev/null | sort | tail -2)
if [ "$(printf '%s\n' "$last_two" | grep -c .)" -eq 2 ]; then
  first=$(printf '%s\n' "$last_two" | sed -n '1p')
  second=$(printf '%s\n' "$last_two" | sed -n '2p')
  line=$(evals/noise.sh "$first" "$second")
  echo "$line"; echo "Noise floor (golden/repo, last two batches): $line" >> "$summary"
else
  echo "noise: fewer than two golden-repo batches, skipped"
fi
