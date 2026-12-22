# vladstack: how it works and how to set up your own

vladstack is a personal coding factory. You write a feature as a scope with an architecture and test cases, a coding agent builds it on your machine and checks its own work against your tests, and you review the result before it goes to staging. Anyone can run their own.

## What it is, in short

- **You stay the engineer.** You decide what gets built, write the test cases, test the result and decide what reaches staging. The agent does the typing between those points.
- **The agent finishes its own loop.** It builds, runs your test cases, reads what the code actually did, fixes what’s wrong and only hands over when every test passes.
- **It works with any coding agent.** Claude Code is the default, but Codex or Cursor’s agent can follow the same instructions.
- **It stops at the branch.** vladstack delivers a feature branch. Deploys, staging and production stay with your normal pipeline and code review.

**Why bother:** most time with coding agents goes on checking their work and explaining what went wrong. vladstack moves that checking into the loop, so what reaches you has already passed your own tests, and every result comes with a log showing exactly what the code did.

## What changes about your job

This is not vibe coding. It moves you up a level: from writing every line to deciding what gets built, how it should be built, and whether what came back is good enough. You become two things at once.

**A product engineer.** You understand the customer’s need, the product goal and the implementation strategy, and you turn them into a scope precise enough that someone else can build from it.

**The engineering manager of your agents.** Your agents are your team. You give them clear work, review what they deliver, test it, and make sure they followed your architecture. You don’t accept work you haven’t checked.

**Where your hours go.** Less time typing syntax. More time on what makes the scope and architecture good:

- research papers and how other teams solved the same problem
- the tools and libraries available, and their trade-offs
- how users actually behave, and how the product behaves in the real world
- the best practices other engineering teams use, especially with agents

**The agent’s code reflects your thinking.** Messy output usually means an unclear scope, a missing architecture or weak test cases. Fix the input, not only the output. Every correction you make more than once should become a rule, a lint or a test, so the agent gets it right next time.

The goal is not to read every line of code. It is to make sure your agents follow best practice. You work faster, but you are not less involved or less sharp: the thinking is the job.

## How a feature flows

```
1. Scope and tests     you write them, split into tasks
2. Queue and claim     tests registered and locked
3. Build with logs     agent, in its own copy of the repo
4. Run test cases      each run is logged in the inspector
5. Read the logs       compare with what each test expects
6. All passed?         no: fix and rerun every test, 3 rounds at most, then "needs help"
7. Branch pushed       the hand-off links each test to its log
8. You review          test, inspect, read code, then decide
```

You own steps 1 and 8, and step 8 is a real review, not a quick click-through. Everything between runs on your machine without you, and a feature usually becomes several tasks, each going through steps 2 to 7. If your own testing finds a problem, or something was missing from the scope, you update the scope and send it again: the fixes become new test cases and tasks, and the agent reruns every earlier test too.

## The parts

| Part | What it does | Where it lives |
| --- | --- | --- |
| Task queue | Each task is a small text file. The folder it sits in is its state: inbox, running, done or failed | `tasks/` in git |
| pick-next | Claims the next task, registers its test cases and starts a run. Refuses if the kill switch is on or two tasks are already running | `scripts/pick-next.sh` |
| Worktree and session | Each task gets its own copy of the repo on branch `agent/T-0042` and its own tmux session you can watch | `~/factory/work` |
| Guarded agent | Runs with its own profile, no GitHub token, deny rules on secrets, and caps on time, turns and spend | `scripts/run-agent.sh` |
| Build prompt | One prompt that takes the agent from build to passing tests | `prompts/build-task.md` |
| Inspector | Records the data in and out of each step of the code, so the agent and you can see what actually happened. Not built yet: see `docs/inspector.md` | Package in your project, server online |
| Hand-off | The agent writes a result file; after it exits, a script runs the checks and pushes the branch | `scripts/run-agent.sh` |
| Kill switch | Stops every running agent and blocks new ones | `scripts/stop-all.sh` |
| Factory evals | Golden tasks that check whether a change to the factory itself (a new model, tool or instruction) helps or hurts | `evals/` |

The factory’s own rules live in code and tests, not long instruction files: `AGENTS.md` is a few lines.

## Your part

The agent stops when your tests pass, so the quality of what comes back depends on the scope and tests you write.

**1. Write the scope.** Whatever layout you like for the goal and behaviour, plus three sections:

- **Architecture:** where the work goes and how. Which modules and layers it touches, the patterns and existing helpers it must reuse, and what it must not touch. This is what you review against later.
- **Stages:** the main steps the data passes through, in order, such as “Validate input, Authenticate, Create session”. Not every function, only the steps you want to see.
- **Test cases:** real inputs and what should happen.

**2. Write test cases** in this shape:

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

Cover the normal path, the obvious failures and the cases you would check by hand. Where the right answer varies, such as AI text, mark it “needs your judgement” and check it yourself.

**3. Send it.** Commit the scope and its tests to the project repo, then ask Claude (or write by hand) one task file per task, in build order, and push them to your vladstack repo. A scoped task file looks like this:

```
id: T-0042
repo: <you>/<project>
base: main
max_minutes: 30
scope: scopes/login/scope.md
scope_id: login
scope_version: 2
tests: scopes/login/tests.yaml
prompt: |
  Build the "Authenticate" stage only. Assumptions: the users table exists.
```

Your machine picks the tasks up from git with `scripts/pick-next.sh`. See `tasks/README.md` for every field.

**4. Review the branch.** When the tasks are done, review the work properly. The next section is the checklist.

**5. Feed back by rescoping.** Tell Claude what didn’t work, what doesn’t match the scope or architecture, or what was missing. It updates the scope as a new version, turns each point into test cases and tasks, and the agent runs them. Every bug you find becomes a test, so it can’t come back.

**6. Ship as normal.** Raise the PR from the feature branch to staging, and it goes through your team's usual review and deploy.

## The review phase

Passing tests means the agent did what the tests asked. The review is where you decide whether the work is right: that it works, matches the scope, follows your architecture, and extended the codebase rather than rewriting it. Plan real time for it.

1. **Read the hand-off.** Check `~/factory/logs/T-0042.handoff.md`: how many rounds it took, any test marked “needs your judgement”, and the agent’s notes and assumptions. Several rounds or a long notes list tells you where to look first.
2. **Look at the size and shape of the change.** Run `git diff --stat staging...agent/T-0042`. Does it touch only the files the architecture said it would? A small task with a large diff is the first warning sign.
3. **Test it end to end, yourself.** Pull the branch, run it locally, and use the feature the way a customer would, including the cases the tests didn’t cover.
4. **Debug with the inspector.** Open the sessions from your own testing. Check that the stages match the scope’s stages, that the data going in and out of each makes sense, and that nothing unexpected runs, such as an extra database call, a slow stage or a call to a service it shouldn’t touch.
5. **Read the code where it matters.** You don’t need to read every line, but always read: entry points, data model and schema changes, anything touching money, security or user data, and anything the inspector or diff flagged.
6. **Check the architecture.** Is the code where the scope said it would be, in the right layer, following your patterns and reusing your existing helpers? Two ways of doing the same thing is a failed review, even if it works.
7. **Check it extended, not rewrote.** Existing functions and interfaces should keep working as before. Look for renamed or deleted functions, changed public APIs, new dependencies, and edits outside the task’s area that could break other tasks or features already deployed.
8. **Run everything.** The full test suite, not only this feature’s tests, and a quick check of the deployed features that share code with this one.
9. **Decide.** Everything holds: raise the PR to staging. Anything doesn’t: rescope with specific feedback.

**Red flags that always mean another round:**

- a rewrite of existing code when the task asked for an addition
- a new helper that duplicates one you already have
- a new library nobody agreed to
- a changed public interface or schema that the scope didn’t mention
- changes in files unrelated to the task
- stages in the inspector that don’t match the scope’s stages

**Good feedback teaches, not just fixes.** Point to the exact session, file or line, say what you expected, and explain the principle behind it, for example “reuse `formatPhone` from `utils/phone`, there's one phone formatter”. If you give the same feedback twice, turn it into a rule in `AGENTS.md`, a lint or a test, so you never give it a third time.

## Rules that keep it safe

1. **The agent never holds a GitHub token.** The token sits in your Keychain and is read by a script only after the agent has exited.
2. **Tokens are narrow.** A fine-grained token for your vladstack repo and the one project repo you’re working on, Contents and Pull requests only, no Workflows permission, 30-day expiry.
3. **The agent can’t change its tests.** Test cases are registered and locked before it starts. If they don’t match, it stops. An edit to the tests or the scope is blocked while it runs and blocks the push after.
4. **Every pass names its log.** The hand-off lists each test with the session it passed on, from the final commit.
5. **Loops are capped.** 3 rounds of fixing, plus limits on time, 40 turns and 2.00 USD per task. After that it stops and hands over as “needs help”.
6. **Extend, don’t rewrite.** The build prompt tells the agent to change only what the task needs and keep existing interfaces working, and your review checks it.
7. **Nothing merges itself.** vladstack only pushes feature branches. You raise the PR to staging, and your normal review applies.
8. **The kill switch works at any time.** `scripts/stop-all.sh` stops every run; `rm ~/factory/STOP` resumes.

**An honest limit:** the agent runs as your macOS user, so its deny rules reduce accidents rather than form a wall. Keep runs short and watched at first. A separate macOS user, or a dedicated machine, gives real separation.

## Set up your own

About an hour on a Mac. Stop at the first check that doesn’t match.

1. **Get your own copy.** On [github.com/Princevlad/veliostack](https://github.com/Princevlad/veliostack), click **Use this template** and make a private repo, named whatever you like, for example `<you>/vladstack`. The queue lives in git, so it needs to be a repo you can push to.
2. **Install Claude Code and the small tools.** Claude Code 2.1.353 or later (`claude --version`), then:

   ```bash
   brew install coreutils jq tmux gh shellcheck
   ```

   Check: `gtimeout 2 sleep 5; echo $?` prints `124`, and `jq --version` and `tmux -V` print versions.
3. **Give the agent its own folder and profile.**

   ```bash
   mkdir -p ~/factory/repos ~/factory/work ~/factory/logs ~/factory/claude-home
   CLAUDE_CONFIG_DIR=$HOME/factory/claude-home claude
   ```

   Run `/login` once inside it. This keeps the agent’s settings and history apart from your own Claude Code.
4. **Clone your copy and run its tests.**

   ```bash
   git clone git@github.com:<you>/vladstack.git ~/factory/vladstack
   cd ~/factory/vladstack && make test
   ```

   Check: it ends with `ALL TESTS PASSED`. 
5. **Make the GitHub token.** Fine-grained, for your vladstack repo only at first: Contents and Pull requests read and write, no Workflows, 30-day expiry. Store it without it touching your shell history:

   ```bash
   security add-generic-password -a factory -s gh-factory-token -w
   ```
6. **Run the first task.**

   ```bash
   scripts/new-task.sh <you>/vladstack "Add a one-line description to README.md"
   scripts/pick-next.sh
   ```

   Check: it prints `started T-0001`. Watch it with `tmux attach -t T-0001` (leave with Ctrl-b then d). When it finishes, `cat ~/factory/logs/T-0001.result.json` shows `"checks":"pass"`, and the branch `agent/T-0001` is on GitHub with only `README.md` changed. Set `OPEN_PR=1` if you'd rather get a draft PR per task.
7. **Point it at a project.** Add one project repo to your token and send your first small scope. Once the inspector exists, add its package to the project and set `INSPECTOR_URL`, plus the registration key: `security add-generic-password -a factory -s inspector-register-key -w`.

**Keep it plugged in.** For runs longer than a few minutes, keep your Mac on power with the lid open. The scripts keep it awake while an agent runs.

## Using the inspector in your project

This is the inspector screen. On the left are sessions, which you can filter by date, time, developer and outcome. In the middle are the session’s data in and out and its stages. On the right is the selected stage’s input, output and changes.

![The inspector screen: sessions list, the stages of a Login session, and the input and output of the Compare password stage](inspector-screen.png)

*The design. The inspector isn't built yet; the full scope is in [inspector.md](inspector.md).*

The inspector is a log reader for builds in progress. It records what data went into each step of the code and what came out, so you can see what the code did without reading it. It’s useful on its own, with or without the factory.

**How a run is recorded.** Each action, such as one login or one Kid message, is a **session**. Inside it, each step is a **stage**: a method is an umbrella stage and the functions it calls are its children. One session ID follows the data from the app to the backend, so a tap in a Flutter app and the backend’s work show up together.

**How the code logs.** The agent wraps each function with `stage()`. The package runs the real function, so it logs what actually came back:

```ts
const user = await stage("Find user", { email }, () => db.findUser(email));
```

**Two levels.** Light logs each stage’s input and output. Deep also logs changes the agent marks inside a stage. Switch with `INSPECTOR_LEVEL`, no code change.

**Where it runs.** On in local and staging builds, removed from production builds. The server is online, so phones, staging backends and agents can all reach it. There’s no login: everyone with the address can read logs. Passwords and tokens are masked before sending.

**Reading logs.** In the inspector screen, pick a session, then a stage, to see its input and output. Filter by date, time, developer, project or branch. From the command line, `inspector pull <session>` returns JSON or readable text you can paste into a chat or a ticket.

Setup in a project: install the package, set `INSPECTOR_URL`, and point your `AGENTS.md` at `inspector/AGENTS.md` so the agent wraps functions the same way every time.

## What works today and what is coming

This is new, so set expectations accordingly.

| Piece | State |
| --- | --- |
| Queue, claim, worktrees, guards, kill switch | In the repo and tested with stand-ins; not yet run end to end with a real agent |
| Test registration, `prompts/build-task.md`, hand-off, locked tests | In the repo and tested with stand-ins |
| Factory evals and CI gate | In the repo; warn only, no real results yet |
| Inspector server and TypeScript package | Scoped in `docs/inspector.md`, to build next |
| Inspector screen | Designed, to build after the server |
| Flutter package | After the TypeScript package |

Until the inspector is built, you can still use the queue and guarded runs for small tasks and review the result yourself.

## Questions

**Which agent should I use?** Claude Code is set up and tested. Codex or Cursor can follow the same prompt; `run-agent.sh` is the one place to swap it.

**What does it cost?** Agent usage comes out of your own plan or API account. Each task is capped at 2.00 USD of model spend and 40 turns, and at most two run at once.

**Can it work on company repos?** Yes, one repo at a time, added to your token. It only pushes feature branches; it never opens PRs to staging or main.

**What if the agent gets stuck?** After 3 failed rounds it stops and hands over as “needs help” with the failing log. Read it, improve the scope or the test, and send it again.

**What if I disagree with a test result?** The test may be wrong. Change it in the scope and send a new version; the agent can never change it.

**How do I stop everything?** `scripts/stop-all.sh`. Resume with `rm ~/factory/STOP`.

**Do I still need to read code?** Yes, where it matters: entry points, data changes, anything sensitive, and anything the inspector or the diff flags. The aim is not to read every line, but to be sure the agent followed best practice and your architecture.

**Isn’t this just vibe coding?** No. Vibe coding accepts whatever comes back. Here you define the product, the architecture and the tests, and nothing reaches staging until you have reviewed it like you would a teammate’s work.
