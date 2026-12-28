---
name: eco-status
description: Show the branch and the state of each repo of the ecosystem and of its worktrees.
---

# State of the repos

Run the commands from the ecosystem root (its main folder, on its main branch), not from a worktree.

Run `./bootstrap.sh status` and tell the person what matters: repos with uncommitted changes or not on their main branch, reviews that no longer hold, and worktrees already merged (`eco-prune` removes them, if the person asks for it).
