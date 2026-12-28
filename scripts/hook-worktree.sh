#!/usr/bin/env bash
# PreToolUse hook of Claude Code (Edit, Write, NotebookEdit; see .claude/settings.json): blocks
# writing in the main checkout of the ecosystem repo or of a service repo, also through a linked
# repo (AGENTS.md, "Before touching a repo"). Allows what the repo ignores (.work/, local.mk...),
# worktrees and anything outside the ecosystem folder. Other agents only have the written rule.
set -uo pipefail

file="$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')"
[[ -n "$file" ]] || exit 0

# The main folder of the ecosystem repo, also when the session was opened in a worktree of it.
eco="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --path-format=absolute --git-common-dir 2> /dev/null)" || exit 0
eco="${eco%/.git}"

# The file may be new, in folders that do not exist yet. No realpath -m: macOS does not have it.
dir="$(dirname "$file")"
while [[ ! -d "$dir" ]]; do dir="$(dirname "$dir")"; done
real="$(cd "$dir" && pwd -P)/${file#"$dir"/}"
# By its real path or, through a linked repo, by the path as written.
[[ "$real" == "$eco"/* || "$file" == "$eco"/* ]] || exit 0

top="$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null)" || exit 0
# In a worktree, .git is a file.
[[ -d "$top/.git" ]] || exit 0
git -C "$top" check-ignore -q --no-index "$real" && exit 0

echo "Do not write in the main checkout of $top: work in a worktree (<repo>/.worktrees/<branch>, see \"Before touching a repo\" in AGENTS.md)." >&2
exit 2
