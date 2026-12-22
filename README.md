# vladstack

A personal coding factory. You write a feature as a scope with an architecture and test cases. A coding agent builds it on your machine, in its own copy of the repo, and checks its own work against your tests. You review the branch before it goes anywhere near staging.

It's a file-based task queue, a guarded agent run, a pre-push gate and an eval harness, all in shell, all tested. Claude Code is the default agent; Codex or Cursor's agent can follow the same prompt.

**Start with [docs/how-it-works.md](docs/how-it-works.md):** the flow, your part, the review checklist, the safety rules and setup.

```
 you                       vladstack, on your Mac                               you
 ─────                     ──────────────────────────────────────────────       ─────
 1 scope + tests  ──git──▶ 2 claim, register   3 build    4 run tests   ──▶     8 review:
   (in Claude,               and lock tests      with logs  5 read logs           test, inspect,
    split into tasks)                            6 all pass? fix, max 3 rounds    read code,
                                                 7 push feature branch            then PR to staging
```

## What's in the repo

| Path | What it is |
|---|---|
| `docs/how-it-works.md` | The guide: flow, your part, the review phase, rules, setup |
| `docs/inspector.md` | Scope for the inspector, the log reader the agent and you debug with (not built yet) |
| `AGENTS.md` | Short rules for agents. Rules belong in code and tests, not prose |
| `prompts/build-task.md` | The one prompt that takes the agent from build to passing tests: build, run tests, read logs, fix (3 rounds at most), write a hand-off file |
| `tasks/` | The queue: `inbox`, `running`, `done`, `failed`. Task files are committed; `git push` is the claim. See `tasks/README.md` |
| `scripts/new-task.sh` | Writes `tasks/inbox/T-NNNN.md`, commits and pushes |
| `scripts/pick-next.sh` | Refuses if `~/factory/STOP` exists (exit 3) or `MAX_PARALLEL` tasks already run (default 2, exit 4), then claims the oldest task. A scoped task that can't start (missing scope or tests, tests not registered) exits 5 and moves to `failed/` |
| `scripts/launch-task.sh` | Worktree on branch `agent/T-NNNN` in `~/factory/work`, tmux session `T-NNNN`. For a scoped task: registers and locks the test cases on the inspector, and builds the prompt from `prompts/build-task.md` |
| `scripts/run-agent.sh` | Keeps the Mac awake, runs Claude Code with time, turn (40) and spend (2.00 USD) caps, its own profile, `config/agent-settings.json`, no GitHub token and no git credential helpers. Then: copies the hand-off to the logs, commits, runs the repo's checks, blocks the push if a protected path, the task's tests or its scope changed, and pushes the branch. No PR unless `OPEN_PR=1` |
| `scripts/guard-hook.sh` | A `PreToolUse` hook that blocks writes to protected paths, the tests and the scope while the agent runs. The pre-push gate still checks the commit |
| `scripts/stop-all.sh` | Kill switch: creates `~/factory/STOP`, ends `T-*` tmux sessions and any agent still running |
| `config/agent-settings.json` | Deny rules (no `~/.ssh`, `~/.config/gh`, `~/Library/Keychains`, no `security`) and the guard hook. A speed bump, not a wall |
| `.claude/agents/` | A read-only reviewer and a tester, so nobody reviews their own work |
| `evals/` | Harness for changes to the factory itself: golden tasks, null/oracle checks, noise floor, a gate with thresholds |
| `.github/workflows/evals.yml` | PR check, no secrets: runs `tests/run.sh`; the eval gate is warning-only until you have real results |
| `tests/run.sh` | Every check. `make test` must exit 0 on a fresh clone |

## Quick start

First make your own private copy: **Use this template** on GitHub (or clone and push to a new private repo). The queue lives in git, so it has to be a repo you can push to. Keep the folder name `vladstack` on your Mac; the scripts expect it.

```bash
brew install coreutils jq tmux gh shellcheck     # coreutils gives gtimeout
mkdir -p ~/factory && git clone git@github.com:<you>/<your-copy>.git ~/factory/vladstack
cd ~/factory/vladstack && make test              # expect ALL TESTS PASSED
```

`make test` is safe on your Mac: it uses a throwaway `FACTORY_HOME`, `HOME` and a private tmux server, and stand-ins for `claude`, `gh`, `curl`, `security`, `caffeinate` and `gtimeout`. No real agent, GitHub call, network call or Keychain read happens.

Then follow **Set up your own** in [docs/how-it-works.md](docs/how-it-works.md#set-up-your-own). Claude Code 2.1.353 or later.

## Where things live on your Mac

```
~/factory/vladstack     this repo (queue and scripts; agents never work here)
~/factory/repos/<repo>  a clone of each target repo
~/factory/work/T-NNNN   one worktree per task
~/factory/logs          per task: prompt, agent output, hand-off, checks log, result.json
~/factory/claude-home   the agent's own Claude Code profile
~/factory/STOP          kill switch
```

Change the root with `FACTORY_HOME`.

## Settings

| Variable | Default | What it does |
|---|---|---|
| `FACTORY_HOME` | `~/factory` | Root for everything above |
| `MAX_PARALLEL` | `2` | Tasks running at once |
| `INSPECTOR_URL` | unset | Inspector server. Unset: tests aren't registered and the agent judges by run output |
| `OPEN_PR` | `0` | `1` opens one draft PR per task after the push |

Keychain items (never in the repo, never in the agent's environment): `gh-factory-token` for pushes, `inspector-register-key` for registering tests.

## Building on it

This is a foundation: fork it, rename it, change the prompt, the caps and the rules to fit how you work. MIT licensed. If you improve something general (a guard, a check, a doc fix), a pull request is welcome.

## Limits

The agent runs as your macOS user, so the deny rules and the guard reduce accidents; they are not a wall. Keep runs short and watched at first, keep your token's repo list short and its expiry at 30 days. A separate macOS user or a dedicated machine gives real separation.

The inspector isn't built yet. Until it is, scoped tasks still run: the agent checks its tests by their output, and you review as usual. `evals/thresholds.json` holds example values; set your own once you have real results.
