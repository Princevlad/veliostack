#!/usr/bin/env bash
# evals/score.sh evals/results/<files>.jsonl ...
jq -s '
  group_by(.cond) | map(
    . as $runs |
    { cond: .[0].cond,
      runs: length,
      pass_rate: ((map(.pass) | add) / length),
      pass_all_k: (($runs | group_by(.task) | map(all(.[]; .pass == 1)) | map(select(.)) | length)
                   / ($runs | group_by(.task) | length)),
      mean_cost_usd: ((map(.cost_usd // 0) | add) / length),
      cost_per_pass_usd: (if (map(.pass) | add) > 0
                          then ((map(.cost_usd // 0) | add) / (map(.pass) | add))
                          else null end),
      median_seconds: (map(.seconds) | sort | .[(length / 2 | floor)]) })' "$@"
