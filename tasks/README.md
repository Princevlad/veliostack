# Task queue

One task is one plain-text file, fields one per line, prompt last:

```
id: T-0001
repo: <owner>/vladstack
base: main
max_minutes: 30
prompt: |
  Add a one-line description of the project to the top of README.md.
  Assumptions: README.md exists at the repo root and has no description line yet.
```

Write an Assumptions line in every task. It is part of the prompt, so it also lands in the draft PR body, where you can check it in review (trial; Blazity's postmortem advice, opinion: https://www.blazity.com/blog/incident-postmortem-agent-written-change). `new-task.sh` takes one prompt line, so either put the assumptions in that line or edit the file before you claim it.

Flow:

1. `scripts/new-task.sh <owner>/<repo> "prompt"` writes `inbox/T-NNNN.md`, commits and pushes.
2. `scripts/pick-next.sh` moves the oldest task to `running/`, commits and pushes (the push is the claim), then launches it.
3. After you review the branch and raise (or drop) the PR, `git mv` it to `done/` (or `failed/`), commit and push.

See `example-task.md` and `example-scoped-task.md` for complete files.

## How to write a task

You, or an assistant such as Claude, can add a task by writing one file into `tasks/inbox/`. Keep that direct commit limited to `tasks/inbox/`. Do not edit the other queue folders, scripts, or protected paths in the same commit.

The file name is `tasks/inbox/T-NNNN.md`. Fields, one per line, prompt last:

```
id: T-0002
repo: <owner>/vladstack
base: main
max_minutes: 30
prompt: |
  Add a one-line description of the project to the top of README.md.
  Assumptions: README.md exists at the repo root and has no description line yet.
```

- `id` matches the file name.
- `repo` is `<owner>/<repo>`, the project the agent works on.
- `base` is `main`.
- `max_minutes` is `30`.
- `prompt: |` is a block. Every prompt line is indented by two spaces, and one of those lines starts with `Assumptions:`.

Next number: count every `T-*.md` in `tasks/inbox`, `tasks/running`, `tasks/done`, and `tasks/failed`, then add 1. Write that number as four digits (`T-0007` after six files). If `tasks/inbox/T-NNNN.md`, or the same name in `running`, `done`, or `failed`, already exists, stop and do not overwrite it.

```bash
n=$(find tasks/inbox tasks/running tasks/done tasks/failed -name 'T-*.md' | wc -l | tr -d ' ')
id=$(printf 'T-%04d' $((n + 1)))
test ! -e "tasks/inbox/$id.md" && test ! -e "tasks/running/$id.md" && test ! -e "tasks/done/$id.md" && test ! -e "tasks/failed/$id.md"
```


## Scoped tasks

A task built from a scope adds four fields before `prompt:`. The scope and its tests live in the project repo, on the task's `base` branch:

```
scope: scopes/login/scope.md        # the scope, with Architecture, Stages and Test cases sections
scope_id: login                     # defaults to the scope file's name
scope_version: 2                    # defaults to 1; a changed test file needs a new version
tests: scopes/login/tests.yaml      # the test cases (format in docs/how-it-works.md)
```

With `scope:` set, `scripts/launch-task.sh`:

1. Checks both files exist on the base branch. If not, it exits 5 and `pick-next.sh` moves the task to `failed/`.
2. Registers the tests on the inspector when `INSPECTOR_URL` is set, with the key from Keychain (`inspector-register-key`). A failed registration also exits 5.
3. Builds the agent's prompt from `prompts/build-task.md`, with the task's own prompt added as notes.

The agent writes its hand-off to `.vladstack/result.md` in its worktree (never committed). `run-agent.sh` copies it to `~/factory/logs/T-NNNN.handoff.md` and records its status in `result.json`. A change to the tests or scope file blocks the push.
