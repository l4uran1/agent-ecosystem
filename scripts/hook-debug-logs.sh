#!/usr/bin/env bash
# PreToolUse hook of Claude Code (Bash; see .claude/settings.json): blocks a git commit while
# [DEBUG-<n>] logs are left in the changes of the repo (AGENTS.md, "Bugs"). It looks at the lines
# added since HEAD and at new files, so logs committed before do not count.
# shortcut: finds the repo from the session's folder, the first "cd" and "git -C"; parse the
# command if commits from other folders slip through.
set -uo pipefail

input="$(cat)"
cmd="$(jq -r '.tool_input.command // empty' <<< "$input")"
dir="$(jq -r '.cwd // empty' <<< "$input")"

start=$'(^|[;&|(\n])[[:space:]]*'
path=$'("[^"]+"|\'[^\']+\'|[^[:space:];&|]+)'
commit="${start}git([[:space:]]+-C[[:space:]]+$path)?[[:space:]]+commit([[:space:]]|\$)"
change_dir="${start}cd[[:space:]]+$path"

# enter <path, maybe quoted>: moves dir to it, relative to where it was.
enter() {
  local to="${1//[\"\']/}"
  [[ "$to" == /* ]] || to="$dir/$to"
  dir="$to"
}

[[ "$cmd" =~ $commit ]] || exit 0
in_repo="${BASH_REMATCH[3]}"
[[ ! "$cmd" =~ $change_dir ]] || enter "${BASH_REMATCH[2]}"
[[ -z "$in_repo" ]] || enter "$in_repo"

top="$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null)" || exit 0
cd "$top" || exit 0
found="$(
  git diff HEAD -U0 2> /dev/null | grep -E '^\+.*\[DEBUG-[0-9]+\]'
  # /dev/null: without new files, grep would read the standard input.
  git ls-files --others --exclude-standard -z | xargs -0 grep -nIE '\[DEBUG-[0-9]+\]' /dev/null
)"
[[ -n "$found" ]] || exit 0
printf 'Debugging logs left in %s; remove them before committing:\n%s\n' "$top" "$found" >&2
exit 2
