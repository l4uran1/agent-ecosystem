---
name: eco-tests
description: Run the tests of the ecosystem repo itself (bootstrap.sh, scripts/, hooks, conventions and Makefile) and shellcheck.
---

# Tests of the ecosystem repo

Run `./bootstrap.sh tests` in the folder of the ecosystem repo you are changing: its worktree if you are changing it, or the root otherwise. If something fails, show the person the failure as it is; do not hide it or disable the test.
