#!/usr/bin/env bash
# evals/noise.sh A.jsonl B.jsonl  (two batches of the SAME condition)
set -euo pipefail
jq -n -r --slurpfile a "$1" --slurpfile b "$2" '
  def rate: (map(.pass) | add) / length;
  def maj: group_by(.task) | map({key: .[0].task, value: ((map(.pass) | add) * 2 > length)}) | from_entries;
  ($a | maj) as $ma | ($b | maj) as $mb |
  ([$ma, $mb] | map(keys) | add | unique) as $ks |
  [$ks[] | select($ma[.] != $mb[.])] as $flip |
  "rerun gap: \((($a | rate) - ($b | rate)) | fabs * 100 | round) points; tasks flipped: \($flip | length) of \($ks | length) \($flip)"'
