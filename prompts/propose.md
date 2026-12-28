# Propose a change

Write the spec of a change with the person and create its issue in the ecosystem repo. The
"Type" (feature or bug), the "Draft" folder and, if there is one, the "Idea" are in the context
at the end of this message. If there is no idea, ask what should change.

## Before writing

- Understand the change: read the code of the affected repos and ask about anything unclear.
- If it touches queues, pub/sub channels, internal endpoints, tables of another service or
  shared credentials, read `docs/system-map.md`.
- If it affects something users see, read `docs/product/`, especially
  `sensitive-areas.md`.
- If it is a bug, find the root cause before proposing the fix (`AGENTS.md`).
- Look for a similar issue: `scripts/host.sh issue-search "<keywords>"`, with several searches
  if needed. If one matches, show it to the person before going on; if it was closed, with the
  reason (`scripts/host.sh issue-get <number> comments`).
- Do not write code or create branches: that is `make apply`.

## The spec

Write it in `<Draft>/spec.md`, following `templates/spec.md`:

- *Context*: also the decisions taken and the alternatives discarded, and the new domain terms
  with their meaning, if they are not in `docs/product/glossary.md`.
- *Affected repos*: one repo per line (`- api`), with its name in `repos.txt`. The workflow
  commands create the branches from this list. If the change touches no repo (e.g. settings in a
  console), `- None: <where it is done>`: there is no `eco-apply`, and `eco-archive` closes the
  issue without looking for PRs.
- *Acceptance criteria*: each one verifiable on its own. `make review` checks them one by one.
- *How it's verified*: for each criterion, the test that proves it. Prefer the one that is hard
  to fool: an end-to-end test with the app running for what users see; a differential one (old
  code against new, with the same inputs) for a migration or a rewrite that must not change
  anything; a property-based one (idempotence, round trip, invariants) for what transforms
  data. A unit test is enough for isolated logic. Test through the highest entry point that
  already exists (the endpoint, the queue consumer), once rather than the same behaviour in
  every layer, and agree on it with the person. Check what the consumer of a response sees (its
  body, its status), not headers a proxy may rewrite.
- *Contracts and sensitive areas*: what changes according to `docs/system-map.md` and
  `docs/product/sensitive-areas.md`, or "None". Always with the line `Sensitive area: <name>`, or
  `Sensitive area: none`: `eco-archive` reads it.

## Before showing it

Go through the "Checklist for a spec" in `prompts/verify.md` as if you had not written the spec:
it is the one `eco-verify` will apply. In particular:

- Whatever the spec takes for granted about the current code, check it in the code and write down
  in the draft folder the `file:line` that backs it. If you cannot find it, it is not a premise:
  it is a question.
- An open decision (where something is done, what a field is called, what happens in an edge
  case): ask the person now, do not leave it for `eco-apply`.

Fix what you find, and tell the person what you cannot settle yourself.

## Create the issue

1. Show the spec to the person and wait until they approve it.
2. Create the issue with `scripts/host.sh issue-create <Type> "<title>" <Draft>/spec.md`,
   with a short, clear title. The script prints the issue number.
3. Rename the draft folder to `.work/<number>/`.
4. If the spec touches contracts or sensitive areas, remind the person to ask someone on the
   team to review the issue before implementing it.
5. Give them the number and the link (`scripts/host.sh issue-get <number> url`). The next
   steps are `eco-verify <number>` (optional; it opens a separate session) and
   `eco-apply <number>`, which you can follow yourself if the person wants to go on in this
   session. From a terminal: `make verify I=<number>` and `make apply I=<number>`.

Drafts in `.work/` are never committed.
