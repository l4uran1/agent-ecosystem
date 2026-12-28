---
name: eco-rule
description: Turn a convention of a repo of the ecosystem into a deterministic rule (linter configuration, custom lint rule or test) that fails in seconds. When no rule can check it exactly, write a minimal document with the reason instead. For after correcting the agent, or when the person describes a convention.
argument-hint: "<n> [convention]"
disable-model-invocation: true
metadata:
  based-on: create-rule, by Codely <support@codely.com>, https://github.com/CodelyTV/agent-harness
  license: MIT
---

# Turn a convention into a rule

Arguments: $ARGUMENTS

If the line above is empty or was not substituted (Codex does not), take the arguments from the person's message.

A written convention holds only if the agent loads the document, reads it the way the team does, and the review catches the miss. A **rule** fails in seconds and says what to do instead, so the agent corrects itself. This skill takes one convention and makes it a rule when it can. When it cannot, it documents it in a few lines, with the reason no rule checks it.

- **Issue (`<n>`):** the change is in a service repo and has an issue, like any other (`AGENTS.md`). If the person does not give it, ask for it; if there is none, they create it first (`eco-propose`). Only a convention of the ecosystem repo itself goes without an issue, in a `chore/` branch.
- **Without a description:** take the convention from the conversation: what the person corrected you on, and your version before the correction.
- **With a description:** take it from there and from the code.

## Principles

- **Exact or document.** Write a rule when it covers the whole convention and reports only real violations. The effort of writing it is no reason to skip it. Having to guess (which class is an aggregate, which file is an entry point) is: document the convention instead.
- **Baseline.** The rule is an error for new code. The code that already breaks it is its **baseline**: the rule ignores it, and the baseline only shrinks. Leave that code as it is.
- **Red, then green.** A rule counts once you have seen it fail on a violation and pass on the repo. It is the TDD of `AGENTS.md` applied to the rule.
- **The rule holds the how; the document, the why.** Every convention ends with a minimal document. With a rule, the document names it and drops the examples.

## Steps

### 1. Pin down the convention

Done when you can state, in one sentence each:

- what the code must do or must not do
- its scope: repo, folders, layers or file types
- its exceptions, if the person or the documents mention any
- why the team wants it, if the conversation or the repo says it
- a real example that follows it and one that breaks it: the corrected code and your first version, or files of the repo

Ask only if the convention can be read in two ways or its scope is unclear. Ask once, with every question together.

### 2. Prepare the worktree

- **Service repo:** `./bootstrap.sh branch <n>`, from the ecosystem root, creates the branch of the issue in a worktree, or says where it already is.
- **Ecosystem repo:** a worktree of it in a `chore/<name>` branch (`AGENTS.md`).

Read the `AGENTS.md` of the repo: its build, test and lint commands and its commit format, which wins over any other.

### 3. Survey the tools

Read the configuration of lint, format, tests, hooks and CI. Done when you can state:

- the command a contributor runs to check their code, and the CI job that runs it
- each deterministic tool that command runs, the languages it understands, and the file where each takes a new rule
- what a rule does when two blocks of configuration match the same file: do their options merge, or does the last one replace the others?
- how the repo exempts existing code from a rule today
- where the tests of rules live and which command runs them, if there are any
- whether a rule already checks this convention, or part of it

### 4. Choose the mechanism

Take the first **rung** that covers the whole convention without guessing. Check that the installed version of the tool has the rule before you choose it.

1. The type system or the formatter.
2. A built-in rule of an installed linter.
3. A generic configurable rule of an installed linter (restricted imports or syntax).
4. A plugin that the community maintains for an installed linter.
5. A custom rule in the local plugin of an installed linter.
6. Out of reach of the installed linters (a language with none, files that are not code, a check across files): follow [`references/new-tool.md`](references/new-tool.md).

If a rule already checks part of the convention, extend it. If it exists but stays green on a violation, repair it. If there is already a generic rule for the same files and its options replace each other instead of merging, go one rung down.

A new dependency (rungs 4 and 6) needs the person's yes. If they say no, go down to a tool already installed.

Done when the convention has a mechanism, or no rung covers it exactly. Then go to step 7.

### 5. Write the rule

1. Add it as an error for the whole scope of the convention, with its exceptions in the rule or in its scope.
2. Write its message for the agent that will read it: what to do instead and where the convention lives (`Convention: <path of the document>`). If the rule takes no message of its own, put that line as a comment next to it.
3. Run the rule on the repo. What fails is the baseline. Count it with this run, never with a text search.
4. Record the baseline by the smallest unit the tool can name: a file, or an object inside it when one file holds many. Use the first mechanism available: the suppressions file of the tool, a list of exempt units in the configuration of the rule, or inline comments. State next to it that it only shrinks, and make that true: a check fails when a unit of the baseline no longer breaks the rule.
5. Fix violations instead of adding them to the baseline only when the tool has a safe autofix or they are a handful of one-line changes.

### 6. Prove it

With the real configuration of the repo:

- **Red:** the rule fails on a violation outside the baseline. Use the example that breaks it from step 1.
- **Green:** it passes on code that follows the convention.

Keep both cases as **tests of the rule** where step 3 found them, or create that place with the test runner of the repo, as long as the whole suite takes seconds. Keep the red case out of the real lint, the formatter and any other check. Without a test runner, prove the red with a temporary file and delete it.

The check command of step 3 must run the rule, and so must CI. If a hook lints the changed files before a commit, it runs the rule too.

Done when the rule has failed and the check command passes on the repo. Run the tests, lint and build of the repo as well, as in any change.

### 7. Write the minimal document

Write it where the repo keeps its conventions (often `docs/`), in the folder that fits the topic. If the convention is already written, add the line `Enforced by:` to that document instead of creating another.

With a rule:

```markdown
# <title>

<what it is, in one sentence>

**Why**: <the reason, if known>

Enforced by: <tool> · <rule>
```

Without a rule:

```markdown
# <title>

<what it is, in one sentence>

**Why**: <the reason, if known>

**Not enforced**: <why no rule can check it exactly, in one sentence>

## Examples

<the shortest good example and bad example, a few lines each>
```

The why is optional: if nobody said it, show the title and the sentence and ask for the why in one line. Without an answer, write the document without it.

The examples carry no real data (`AGENTS.md` › Real data). Add the document to the index of the repo's `AGENTS.md`, if it has one.

### 8. Commit

One commit in the repo of the convention with the rule, its tests, its baseline and the document, in the commit format of the repo. Without a rule, the commit only holds the document. Do not push or open the PR: tell the person, who decides when.

If the convention was in a review list of the ecosystem repo (`docs/review/<repo>.md`, `docs/reliability-checklist.md`), propose in the report to remove it from there or to name the rule. That change goes apart, in a `chore/` branch of the ecosystem repo: those lists are read from the main branch and do not change in the same branch as the code they judge.

### 9. Report

In a few lines:

- the convention, in a few words
- the rule and the size of its baseline, or why it stays as a document
- with a baseline: how to migrate a unit (change the code and remove it from the baseline)
- the change pending in the ecosystem repo, if any
