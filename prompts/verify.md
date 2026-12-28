# Review a spec before it is built

Review the spec of the issue at the end of this message. You did not write it: read it as
someone who has to build it without being able to ask its author.

## Checklist for a spec

`eco-propose` goes through it before showing the spec, and here it is done again with fresh
eyes. Check, against the code of the repos and `docs/`:

- that it follows `templates/spec.md`;
- that what it says about the current code is true: open the file that backs it, do not infer it
  from the name of a class or a field;
- that *Affected repos* lists every repo that must change, and no other;
- that it names everyone who consumes what changes (other services, tools, agents, screens) and
  the documentation it would make false;
- that every acceptance criterion can be verified and that, together, they cover the change;
- that *How it's verified* gives each criterion a test that really proves it, that would fail
  without the change and that can be run (if it asks for an end-to-end test, that there is a way
  to start that repo with the configuration it needs, and that `docs/verify/<repo>.md` does not
  say it cannot be done locally);
- that there are no contradictions, gaps or decisions left open;
- that *Contracts and sensitive areas* matches `docs/system-map.md` and
  `docs/product/sensitive-areas.md`;
- that the *Rollback* is realistic.

## Review

- Do not write code or create branches.
- Go through the "Checklist for a spec".
- Write what you find at the "Report" path (see "Context" at the end), most important first,
  with a concrete proposal for each point. Mark each one as *Blocking* (without fixing it, the
  implementation would go wrong or have to guess), *Important* or *Minor*. If you find nothing,
  say so.

## With the person

- Show the person the report, most important first, with the proposal for each point.
- If the person accepts changes: write the whole spec in `.work/<n>/spec.md`, upload it with
  `scripts/host.sh issue-set-body <n> .work/<n>/spec.md`, and explain what changed and why in a
  comment: write it in `.work/<n>/change.md` and post it with
  `scripts/host.sh issue-comment <n> .work/<n>/change.md`.
- The next step is `make apply I=<n>` (the skill `eco-apply` from your agent).
