id: T-0000
repo: <owner>/<project>
base: main
max_minutes: 30
scope: scopes/login/scope.md
scope_id: login
scope_version: 1
tests: scopes/login/tests.yaml
prompt: |
  Build the Authenticate stage only; Create session comes in the next task.
  Assumptions: the users table and the password hashing helper already exist.
