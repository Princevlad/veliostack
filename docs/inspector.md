# Inspector: scope

> **Status: scoped, not built yet.** The factory side (test registration, the build prompt, the hand-off) is in this repo and works without an inspector. This is the plan for the inspector itself.

The inspector is a log reader for apps while they are being built. It records the data going into and coming out of each step of the code, so a coding agent can check its own work against your test cases, and you and the team can debug local and staging builds without reading the code. It's built as part of vladstack. It runs online with no login, and it is removed from production builds.

## The build loop

1. **You write the scope and its test cases** in Claude, and Claude pushes them to git as tasks.
2. **pick-next registers the test cases** on the inspector before the agent starts, and locks them.
3. **The agent builds** the task and wraps each function with the inspector package. Every vladstack check must pass.
4. **The agent runs** every test case. Each run becomes a session.
5. **The agent pulls the logs** and compares each session with what its test case expects.
6. **If any test fails,** the agent fixes the cause and runs every test again. After 3 failed rounds it stops and hands over as “needs help”.
7. **When all tests pass,** the factory pushes the feature branch, listing each test case with the session it passed on.
8. **You test it yourself,** locally from the feature branch, then raise the PR to the company’s staging branch.

One prompt, `prompts/build-task.md`, takes the agent through steps 3 to 7.

**The agent checks itself, and you are the real check.** Its tests tell it when the work is done, not whether to ship. Three rules keep that honest:

- **Tests are locked.** The agent cannot create, edit or delete a test case.
- **Every pass names its session,** from the final commit. When something fails for you, that session shows whether the agent misread the log.
- **Track how often its passes fail your testing.** If that climbs, add an independent grader: a separate agent session that reads each session and its test case and marks it passed or failed.

**Feedback is a rescope.** You tell Claude what didn’t work or what was missing. Claude updates the scope as a new version, turns each point into test cases and tasks, and you check them. The agent runs them like any other task, against every earlier test too, so nothing that already worked breaks.

## What we build, in order

The core is small, and existing tracing tools such as Sentry and Logfire don’t fit: they have no idea of a session’s outcome, a locked test case or a data change. We borrow one standard, the W3C `traceparent` header, for passing the session ID.

| # | Part | What it does |
| --- | --- | --- |
| 1 | Server and database | Receives logs, stores sessions and test cases, and serves both over HTTPS |
| 2 | TypeScript package | `stage()` and `change()` for Node backends and web apps |
| 3 | Pull command | `inspector pull` returns a session as JSON or TXT |
| 4 | Test registration | The factory registers a scope’s test cases and locks them (client side done) |
| 5 | Agent guide and prompt | `inspector/AGENTS.md`, and `prompts/build-task.md` (done) |
| 6 | Flutter package | The same as the TypeScript package, for Flutter apps |
| 7 | Screen | Session, stages and log, for the team |
| 8 | Production removal | Strips the package and every call from production builds |

Parts 1 to 5 make the loop work on a backend project.

## Sessions

A session is one run of one action, such as Login, from its first stage until it succeeds or fails.

- **Input and output:** the data that started it and the data that ended it, such as a success message or an error.
- **Outcome:** succeeded, failed, or incomplete if it stopped without either.
- **Tags:** project, branch, commit, environment, and the test case it ran, or “manual”.

```
Flutter app        you tap Sign up; the package creates run r-104 and logs the app's calls
   │ request + run ID (traceparent header)
API backend        the package reads r-104 from the request and logs the backend's calls
   │ query
Database, services no package; the backend logs what it sent and what came back
   │
Inspector server   saves every log marked r-104 as one session, shows it as stages,
                   exports it as JSON or TXT
```

The first stage creates the session ID. The package adds it to every request the app sends, and the backend’s package picks it up, so one tap shows the app’s and the backend’s stages together. Queued work carries the ID too, and two sessions running at once never mix.

## Stages

A stage is a named step the data passes through. A method is an umbrella stage, and the functions it calls are its children. The agent names every stage in plain words.

```text
Login                          (session)
├ Validate input               umbrella stage
│ ├ Check email format
│ └ Check password given
├ Authenticate                 umbrella stage
│ ├ Find user
│ └ Compare password
└ Create session
```

An AI agent’s run might have Triage as an umbrella stage, with Matching and Model call under it. Each stage records its name, parent, order, where it ran, input, output or error, status and time.

**Names** are short actions in plain words, such as “Find user” rather than `getUsrById`. They come from the scope where it lists stages, and stay the same between builds so test cases can refer to them.

## Log levels

|  | Light | Deep |
| --- | --- | --- |
| What it logs | Each stage’s input and output | Light, plus every change the agent marks inside a stage |
| Example | `Compare password` got the user ID and returned `false` | Also: `failedAttempts` went from 2 to 3 |
| Use it for | Running tests and everyday debugging | Finding a bug inside one function |

The agent writes both kinds of call. `INSPECTOR_LEVEL=light` or `deep` decides which are sent, so switching needs no code change.

## The packages

The package runs the real function, so what it logs is what actually came back.

```ts
const result = await stage("Authenticate", { email }, async () => {
  const user = await stage("Find user", { email }, () => db.findUser(email));
  user.failedAttempts += 1;
  change("failedAttempts", user.failedAttempts); // deep only
  return stage("Compare password", { userId: user.id }, () => compare(user, password));
});
```

```dart
final result = await stage("Authenticate", {"email": email}, () async {
  final user = await stage("Find user", {"email": email}, () => api.findUser(email));
  return stage("Compare password", {"userId": user.id}, () => compare(user, password));
});
```

Each package also:

- **Tracks the current session across async code,** with AsyncLocalStorage in Node and Zones in Dart.
- **Sends in batches and retries,** so a dropped connection does not leave gaps that look like a bug.
- **Masks passwords and tokens** before anything is sent.
- **Never breaks the app.** If the server cannot be reached, the function still runs.
- **Reads two settings:** `INSPECTOR_URL`, and whether it is on. It is on for local and staging, and off for production.

## Server

- **Online,** on any small host (a cloud sandbox such as Daytona with auto-stop off, or a spare machine behind a tunnel), so a phone, a staging backend and the agent’s machine all reach it. Check that the address stays the same after a restart.
- **No login.** Anyone with the address can send and read logs. Keep the address unlisted, or put it on Tailscale so only the team’s devices can reach it.
- **One key, for test cases only.** Registering test cases needs a key that only the factory's launch step holds, in Keychain as `inspector-register-key`, so the agent cannot change them.
- **Calls:** `POST /logs`, `GET /sessions/{id}` as JSON or TXT, `GET /sessions?test=...&commit=...`, and `POST /scopes/{id}/versions/{v}/tests` for pick-next.
- **Database:** SQLite, with scopes, test cases, sessions, stages and entries.
- **Limits:** a value over 64 KB is cut short and marked. Sessions are kept 30 days. Test cases also live in git, so losing the database loses only logs.

## Test cases

Test cases sit with the scope in the project repo, for example `scopes/login/tests.yaml`, and the task file points at both. Each names its input, the expected result and the stages that must or must not happen.

```yaml
id: login-wrong-password
action: Login
input: { email: "ada@example.com", password: "wrong" }
expect:
  outcome: failed
  output: { error: "Wrong password" }
  stages:
    - name: Compare password
      output: false
    - name: Create session
      reached: false
```

- **Locked on registration.** Before the agent starts, `scripts/launch-task.sh` reads the tests file from the task's base commit and sends it with its SHA-256 to `POST /scopes/{id}/versions/{v}/tests`. The server stores the first copy for that scope version and refuses a different one later; a change needs a new scope version. The factory also blocks the agent from editing the file, during the run and at the push.
- **Results that can vary,** such as AI text, are marked “needs your judgement”, so you look at them closely when you test.
- **Bugs become tests.** Every bug found in your testing becomes a test case in the next scope version.

## Pulling logs

`inspector pull` returns a session as JSON for the agent, or TXT for reading and pasting.

```text
Login  failed  412 ms
Input   { "email": "ada@example.com" }
Output  { "error": "Wrong password" }

Validate input            passed    3 ms
  Check email format      in { "email": "ada@example.com" }  out true
  Check password given    in { "password": "****" }  out true
Authenticate              failed  402 ms
  Find user               in { "email": "ada@example.com" }  out { "id": "u_12" }
  Compare password        in { "userId": "u_12" }  out false
Create session            not reached
```

## Agent guide and prompt

`inspector/AGENTS.md` covers installing the package, starting sessions, naming and nesting stages, and marking changes for deep logs. Each project’s `AGENTS.md` points to it, so any coding agent can follow it: Claude Code, Codex, Cursor or others.

`prompts/build-task.md` is the one prompt for each task:

1. Confirm the test cases are registered, and stop if they don’t match.
2. Build the task with `stage()` calls, extending the existing code rather than rewriting it, and pass every check: `make test`, lint and no secrets.
3. Run every test case, tagged with its test ID and the commit.
4. Pull each session.
5. Compare it with the test case; fix and rerun everything until all pass, for at most 3 rounds.
6. Write the result file, with each test’s result, session and the log line that proves it, then exit. The factory script pushes the branch.

## Screen

![The inspector screen design](inspector-screen.png)

The screen is a visualiser for developers testing their own builds, on local and staging. It shows no test cases or pass/fail: many runs, such as a chat message, have no test case at all. The agent reads JSON, so the screen comes after the loop works.

- **Top bar:** project, branch, environment (all, local, staging) and a live indicator.
- **Sessions:** search across actions, stages, values and IDs, and filter by date, time range, developer and outcome. Each card shows the action, outcome, developer, environment, time, duration and session ID.
- **Session:** its data in and data out, and a table of stages with where each ran, status (OK, error, not reached), time and a timeline bar.
- **Stage:** the selected stage’s input, output and changes as readable JSON, with Raw JSON, Download TXT and Copy link.

## Taking it out for production

The `stage()` and `change()` calls stay in the source code. The production build removes them and the package, so users get no inspector code. Tests run on the stripped version, and a production build with inspector code left in it is blocked.

## Failures

| What happens | What happens next |
| --- | --- |
| A stage throws an error | The stage and each umbrella stage that passed it on show the error; the test fails |
| A required stage never runs | Shown as not reached; the test fails |
| The output differs from the expected result | The agent fixes and reruns every test |
| A test still fails after 3 rounds | The agent stops and hands over as “needs help”, with the failing session |
| The registered tests don’t match the task | The agent stops as blocked |
| Logs arrive late or twice | The server orders them by time and drops duplicates |
| The server cannot be reached | The app carries on; with no session, the test counts as failed |
