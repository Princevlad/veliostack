# Task {{TASK_ID}}: build from a vladstack scope

You are building one task from a scope. Work through the steps below in order. Do not skip a step, and do not stop until step 6 is done or the stop rule applies.

## Inputs

- Scope: `{{SCOPE_PATH}}` (scope `{{SCOPE_ID}}`, version {{SCOPE_VERSION}})
- Test cases: `{{TESTS_PATH}}` (read-only)
- Result file you write at the end: `{{RESULT_PATH}}`
- Inspector: `$INSPECTOR_URL`. If it is empty, the inspector is not set up for this repo: skip the inspector parts below and judge each test case by the output of the run itself. Say so under `notes`.
- Inspector guide: `inspector/AGENTS.md` in this repo, if it exists. Read it before you write any code.

## Step 1: Confirm the test cases are registered

The factory registered these test cases on the inspector before you started. If `$INSPECTOR_URL` is set, check that every test case in `{{TESTS_PATH}}` is there:

```
curl -s "$INSPECTOR_URL/scopes/{{SCOPE_ID}}/versions/{{SCOPE_VERSION}}/tests"
```

If any test case is missing or different, stop and write `status: BLOCKED` with the reason `tests do not match` to `{{RESULT_PATH}}`. Never create, edit or delete a test case, in the repo or on the inspector.

## Step 2: Build

1. Read the scope and every test case before you start, so you know what "done" means.
2. Read the scope's architecture section. Put the code where it says, in the layers it names, and reuse the helpers and patterns it lists.
3. **Extend, don't rewrite.** Change only what the task needs. Keep existing functions, interfaces and schemas working as they are. Do not rename, delete or restructure code the scope doesn't mention, and don't add a library the scope didn't agree to. Other tasks and deployed features depend on that code.
4. Build what the scope asks for, and nothing outside it.
5. If the inspector is set up, wrap every function that receives, changes or sends data with `stage(...)`, as the inspector guide shows. Name stages in plain words, using the scope's stage names where it lists them. Add `change(...)` calls where data changes inside a stage.
6. Every check must pass before you move on: `make test` (or `bash tests/run.sh`), lint and type checks, and no secrets in the code or the logs.

## Step 3: Run the test cases

Run each test case against your build, using exactly the input it gives. Do not change the input to make a test pass. If the inspector is set up, tag every run with its test case ID and the current commit:

```
INSPECTOR_TEST=<test id> INSPECTOR_COMMIT=$(git rev-parse HEAD) <how you run this test>
```

## Step 4: Pull the logs

If the inspector is set up, pull each test case's session from this commit:

```
curl -s "$INSPECTOR_URL/sessions?test=<test id>&commit=$(git rev-parse HEAD)"
```

## Step 5: Check each result

For each test case, compare what happened with the expected result and the expected stages:

- **Passed:** the outcome, output and stages match what the test case expects.
- **Failed:** anything differs, a required stage was not reached, or there is no session.
- **Needs judgement:** the test case says the output varies. Say what you saw; the reviewer decides.

If any test failed, find the cause in the log, go back to Step 2, fix it, commit, and run Steps 3 to 5 again for every test case, not only the one that failed.

**Stop rule:** a round is one pass through Steps 2 to 5. If any test still fails after 3 rounds, stop and go to Step 6 with `status: NEEDS HELP`.

## Step 6: Hand over

Do not push or open a pull request. When you exit, the factory commits, runs the checks and pushes the branch.

Write `{{RESULT_PATH}}` with:

```
status: PASSED | NEEDS HELP | BLOCKED
rounds: <number>
commit: <final commit>
tests:
  - id: <test id>
    result: passed | failed | needs judgement
    session: <session id, or none>
    reason: <one line, quoting the log or output that shows it>
notes: <anything the reviewer should know: assumptions, anything outside the scope you noticed, any existing code you had to change and why>
```

Every test case must appear, each with the session it was judged on. Then exit.

## Rules

- Never edit the test cases, the scope, `.github/`, `evals/thresholds.json`, `evals/fixtures/` or `config/agent-settings.json`.
- Never write log values by hand. Only `stage(...)` and `change(...)` produce logs.
- Never mark a test passed without a run from the final commit.
- Stay within the scope. Note anything else you notice under `notes`.
