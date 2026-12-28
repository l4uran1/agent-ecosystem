---
name: eco-sync-all
description: Same as eco-sync, cloning the optional repos of the ecosystem too.
disable-model-invocation: true
---

# Sync every repo

Run the commands from the ecosystem root (its main folder, on its main branch), not from a worktree.

Run `./bootstrap.sh --all` and tell the person what was cloned, what was updated and which warnings there are. Large repos can take several minutes to clone.
