# AGENTS.md

Rules live in code, types, lints and tests. If you need a new rule, add a check to `tests/`, not a line here.

- Run `make test` before you finish. It must exit 0.
- Do not edit `.github/`, `evals/thresholds.json`, `evals/fixtures/`, `config/agent-settings.json`, or `scripts/guard-hook.sh` to make a check pass.
- No secrets in the repo. Tokens stay in the macOS keychain.
- Nobody reviews their own work. After a change, `.claude/agents/reviewer.md` reviews the diff and `.claude/agents/tester.md` runs and strengthens the tests.
