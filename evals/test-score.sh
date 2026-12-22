#!/usr/bin/env bash
# evals/test-score.sh: the scorer must give known numbers on a fixed sample
set -euo pipefail
got=$(evals/score.sh evals/fixtures/score-sample.jsonl | jq -c '.[0] | {runs, pass_rate, pass_all_k, mean_cost_usd, cost_per_pass_usd, median_seconds}')
want='{"runs":4,"pass_rate":0.75,"pass_all_k":0.5,"mean_cost_usd":1.5,"cost_per_pass_usd":2,"median_seconds":30}'
if [ "$got" = "$want" ]; then echo "score.sh OK"; else echo "score.sh FAIL: got $got"; exit 1; fi
