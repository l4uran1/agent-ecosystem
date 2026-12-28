# <Company> ecosystem

<!--
  TEMPLATE: fill in every <placeholder> and delete these comments.
  Keep this file short: every line here is read by the agent in every task.
  Only shared rules go here; build/test commands live in each repo's own AGENTS.md.
-->

This folder holds the repos of every <Company> service, each with its own git, plus what
they all share: this file, `docs/`, `prompts/` and the workflow scripts. The ecosystem repo
ignores the service repos: a change in `api/` is committed in `api/`, never in the ecosystem
repo.

## Ecosystem settings

- Main branch of every repo: `<main>` (see `repos.txt` for exceptions).
- Git host CLI: `<gh | glab>`. "PR" in this file means pull request or merge request.
- Branch names: `feature/<n>-<slug>` for features and `fix/<n>-<slug>` for bugs, where `<n>`
  is the number of the change's issue in the ecosystem repo. The workflow commands create
  them.

## Before touching a repo

- Read the `AGENTS.md` of the repo you are about to work in: its build, test and lint
  commands and conventions are there. This file only holds shared rules.
- Work only in the repos the change needs. Do not modify others "while you are at it".
- Modify a repo only from a worktree of its branch, never from its main checkout:
  `make apply` and `make review` create it in `<repo>/.worktrees/<branch>`. If `<repo>` is a
  symbolic link, do not write through it: they replace it with the worktree at that same
  path. If someone else already pushed the branch, the worktree starts from it. In Claude Code,
  a hook blocks writing in a main checkout.
- The ecosystem repo follows the same rule: its folder always stays on the main branch, up to
  date, because the workflow commands are its own files and another branch would run another
  version of them. Change the ecosystem repo itself (`AGENTS.md`, `docs/`, `prompts/`,
  scripts) in a worktree of it, e.g. `git worktree add .worktrees/<branch> -b <branch> origin/HEAD`.
  `./bootstrap.sh doctor` and the workflow commands warn when it is not on the main branch,
  up to date.

## System map

`docs/system-map.md` describes the contracts between services: internal HTTP calls,
queues and events, pub/sub channels and shared tables.

Read it BEFORE proposing or implementing a change that:
- publishes, consumes or changes messages on a queue or event bus,
- publishes to or subscribes to a pub/sub channel,
- adds or changes an internal endpoint,
- reads or writes database tables owned by another service,
- touches authentication or credentials shared between services.

If your change creates, modifies or removes one of those contracts, say so in its spec and,
once it is done, update `docs/system-map.md` (in the team's workflow, `make archive` checks
it). Do not read it for changes that stay inside a single service.

The full review of the map against the code, without an issue, is `make map-review`.
`./bootstrap.sh doctor` warns when the map has not been reviewed for 90 days.

## Product context

`docs/product/` holds the sensitive areas, external constraints, glossary and past
decisions. Read it when a change affects user-visible behaviour.

The sensitive areas are listed in `docs/product/sensitive-areas.md`, and only there. A
change that touches one, however small it looks, needs someone else on the team to review
its spec on the issue before it is built, whatever the workflow. If that person approves the PR
afterwards, the approval counts as that review: it does not have to be written on the issue.

## Workflow

The team's workflow is in `docs/flow.md`: each change has an issue in the ecosystem repo whose
body is the spec, and it is worked on with the `eco-*` skills. Read it before starting a change
and follow it, unless the person works with a workflow of their own: they will tell you, or
their personal instructions will (see "With a workflow of your own" in `README.md`). Then
follow theirs. The rest of this file applies with any workflow.

- Every change has an issue in the ecosystem repo. Each affected repo gets its own PR, with the
  issue title in its title and the link to the issue in its description. Only the upkeep of the
  ecosystem repo itself (`chore/` branches, `make map-review`) goes without an issue.
- The `eco-*` skills that change something do not start on their own: only when the person names
  them. Never start a step of the workflow the person did not ask for. `eco-doctor`,
  `eco-status` and `eco-tests` only check: use them whenever they help.
  Enforced by: `tests/conventions.test.sh` · `skills_start_on_purpose`.
- Never approve or merge a PR: a person does.

## TDD and verification (always)

- Before implementing any behaviour, write a failing test and check that it fails for the
  right reason. Then the minimal implementation that makes it pass. Then refactor.
- Do not write production code without a test that justifies it.
- The test checks what *How it's verified* in the spec names (e.g. the payload that is sent), not
  an intermediate object that builds it.
- Do not mark a task as done without running the tests, lint and build of the affected
  repo. If something fails, fix it or say so; never hide it or disable a test.
- Verifying also means running the change: start whatever it needs and check that it does
  what the spec says (`docs/verify/<repo>.md`, if it exists). Passing tests is not enough.
- If you remove the reference that backed a comment, check what it says against the code, and
  correct it if it is not so.
- If something still fails after three attempts to fix it, stop and tell the person what you
  tried. Do not keep trying blindly.
- A flaky test (one that sometimes passes and sometimes does not) is investigated like a bug.
  Never add waits or retries to it, or skip it, to make it pass. If you cannot find the cause,
  stop and tell the person; only with their agreement, delete it and explain why in the commit
  and in the PR.
- The rules a change is judged by (this file, each repo's `AGENTS.md`, `prompts/`,
  `docs/review/<repo>.md`, `docs/reliability-checklist.md`) are read from the main branch of the
  ecosystem repo. Do not change them in the same branch as the code they judge.
- Commit each change in the repo it belongs to. Never mix several repos in one commit.

## Bugs

- Do not propose any fix before finding the root cause. Reproduce the bug, form a
  hypothesis and check it before touching code. If a fix does not work, investigate
  again: do not chain blind fixes.
- Before investigating, get a command that shows the failure (a test, a `curl`, a script) and
  run it to watch it fail. Without it, no hypothesis can be checked.
- If the cause is not obvious, write down 3–5 hypotheses that a test can rule out, and check
  them one at a time.
- Tag debugging logs with `[DEBUG-<n>]` and remove them before committing
  (`git grep -E '\[DEBUG-[0-9]+\]'` must find nothing; in Claude Code, a hook blocks the commit
  if any is left).
- First write a test that reproduces the bug and watch it fail.

## Reviewing someone else's PR

- Do not modify their branch and do not post comments on their PR: report your findings
  to the person who asked for the review.
- Never approve or merge a PR.

## Real data

- Never write the name or the content of real files or data (of customers, people or QA) in the
  code, the tests, PRs, commits, issues or `.work/`. Describe them without identifying them ("a
  2-page tax form"): git hosts keep the history of what is edited or deleted.

## Git

- Never push to the main branch: everything goes through a PR.
- Branches always start from an up-to-date main branch.
- Do not force-push branches that have an open PR under review.
