# Golden tasks

Empty on purpose: no golden tasks exist yet. Each task is a folder taken from real git history (a commit that fixed something, plus the commit before it):

```
evals/golden/G-001/
  prompt.md   # what you would have asked an agent, no hints about the fix
  task.env    # ID=G-001  BASE=<sha before fix>  FIX=<sha of fix>
              # TEST_PATHS="tests/x_test.sh"  CHECK="bash tests/x_test.sh"  MAX_MIN=20
```

Prove the harness before paying for agent runs:

Set `REPO_DIR=~/factory/repos/vladstack` first (run.sh's default is a placeholder).

- `evals/run.sh golden null 1` should score 0 (nothing changed, hidden tests fail).
- `evals/run.sh golden oracle 1` should score 1 (the real fix, hidden tests pass).

Then run `repo` at least twice (k ≥ 3 each) and compare with `evals/noise.sh A.jsonl B.jsonl`: the rerun gap is the noise floor any AGENTS.md or harness change has to beat.
