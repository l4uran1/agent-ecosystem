---
name: eco-prune
description: Remove the worktrees of the ecosystem that are already merged and clean, with their local branch.
disable-model-invocation: true
---

# Remove the merged worktrees

Run the commands from the ecosystem root (its main folder, on its main branch), not from a worktree.

Run `./bootstrap.sh prune` and tell the person which worktrees were removed and which could not be.
