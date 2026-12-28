#!/usr/bin/env bash
# Tests for the Claude Code hooks (.claude/settings.json), scripts/hook-worktree.sh and
# scripts/hook-debug-logs.sh, and for .ignore. They run on a fake ecosystem folder.
#
# Usage: tests/hooks.test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

passed=0 failed=0
# In two pieces, so that this file does not look like a forgotten debugging log.
LOG='log("[DEBUG-''42] here")'

# expect <description> <expected exit code> <command...>
expect() {
  local desc="$1" want="$2" out code; shift 2
  out="$("$@" 2>&1)"; code=$?
  if [[ $code == "$want" ]]; then passed=$((passed + 1)); echo "ok   $desc"
  else failed=$((failed + 1)); echo "FAIL $desc (exit $code, expected $want)"; echo "     | $out"; fi
}

# new_repo <folder> <file> <content>: a git repo with one commit.
new_repo() {
  git init -q -b main "$1"
  mkdir -p "$(dirname "$1/$2")"; echo "$3" > "$1/$2"
  git -C "$1" add -A; git -C "$1" commit -q -m init
}

# The ecosystem repo, with api cloned in it (and a worktree of api) and web linked from outside.
eco="$TMP/eco"
mkdir -p "$eco/scripts"
cp "$ROOT/.gitignore" "$ROOT/.ignore" "$eco/" 2> /dev/null
cp "$ROOT"/scripts/hook-*.sh "$eco/scripts/" 2> /dev/null
new_repo "$eco" AGENTS.md "# Rules"
new_repo "$eco/api" src/a.js "needle()"
printf '.worktrees/\n.env.local\n' >> "$eco/api/.git/info/exclude"
git -C "$eco/api" worktree add -q "$eco/api/.worktrees/x" -b x
new_repo "$TMP/web" a.js "needle()"
ln -s "$TMP/web" "$eco/web"

# --- hook-worktree.sh ---------------------------------------------------------

edit() { jq -n --arg f "$1" '{tool_input: {file_path: $f}}' | "$eco/scripts/hook-worktree.sh"; }
edit_notebook() { jq -n --arg f "$1" '{tool_input: {notebook_path: $f}}' | "$eco/scripts/hook-worktree.sh"; }

expect "worktree: blocks the main checkout of a service repo" 2 edit "$eco/api/src/a.js"
expect "worktree: blocks a new file in new folders of a main checkout" 2 edit "$eco/api/src/new/folder/b.js"
expect "worktree: blocks a notebook in a main checkout" 2 edit_notebook "$eco/api/n.ipynb"
expect "worktree: blocks the main checkout of the ecosystem repo" 2 edit "$eco/AGENTS.md"
expect "worktree: blocks writing through the link of a service repo" 2 edit "$eco/web/a.js"
expect "worktree: allows a worktree" 0 edit "$eco/api/.worktrees/x/src/a.js"
expect "worktree: allows the temporary documents in .work/" 0 edit "$eco/.work/42/notes.md"
expect "worktree: allows files the ecosystem repo ignores" 0 edit "$eco/local.mk"
expect "worktree: allows files the service repo ignores" 0 edit "$eco/api/.env.local"
expect "worktree: allows files outside the ecosystem folder" 0 edit "$TMP/web/a.js"
expect "worktree: allows a path that does not exist, outside" 0 edit "$TMP/no/such/file"
rm "$eco/web"; git -C "$TMP/web" worktree add -q "$eco/web" -b y
expect "worktree: allows a linked repo already replaced by its worktree" 0 edit "$eco/web/a.js"
git -C "$eco" worktree add -q "$eco/.worktrees/z" -b z
cp "$ROOT"/scripts/hook-*.sh "$eco/.worktrees/z/scripts/" 2> /dev/null
from_worktree() { jq -n --arg f "$1" '{tool_input: {file_path: $f}}' | "$eco/.worktrees/z/scripts/hook-worktree.sh"; }
expect "worktree: run from a worktree of the ecosystem repo, blocks its main checkout" 2 from_worktree "$eco/AGENTS.md"
expect "worktree: run from a worktree of the ecosystem repo, allows that worktree" 0 from_worktree "$eco/.worktrees/z/AGENTS.md"

# --- hook-debug-logs.sh -------------------------------------------------------

# run_bash <cwd> <command>
run_bash() {
  jq -n --arg d "$1" --arg c "$2" '{cwd: $d, tool_input: {command: $c}}' | "$eco/scripts/hook-debug-logs.sh"
}

expect "debug: allows a commit without debugging logs" 0 run_bash "$eco/api" "git commit -am x"
echo "$LOG" >> "$eco/api/src/a.js"
expect "debug: blocks a commit with a debugging log" 2 run_bash "$eco/api" "git add -A && git commit -m x"
expect "debug: blocks it from a subfolder" 2 run_bash "$eco/api/src" "git commit -am x"
expect "debug: blocks it with git -C" 2 run_bash "$eco" "git -C api commit -am x"
expect "debug: blocks it after a cd" 2 run_bash "$eco" "cd api && git commit -am x"
expect "debug: blocks it after a cd to a quoted path" 2 run_bash / "cd \"$eco/api\"
git commit -am x"
expect "debug: looks only at the repo of the commit" 0 run_bash "$eco" "git commit -am x"
expect "debug: ignores other commands" 0 run_bash "$eco/api" "git status"
expect "debug: ignores a commit that is only mentioned" 0 run_bash "$eco/api" 'echo "git commit"'
git -C "$eco/api" commit -q -am "already there"
expect "debug: ignores logs that were already committed" 0 run_bash "$eco/api" "git commit -am x"
echo "$LOG" > "$eco/api/new.js"
expect "debug: blocks a new file with a debugging log" 2 run_bash "$eco/api" "git add -A && git commit -m x"
rm "$eco/api/new.js"
echo 'Tag debugging logs with [DEBUG-<n>]' >> "$eco/api/src/a.js"
expect "debug: the rule written in a document is not a log" 0 run_bash "$eco/api" "git commit -am x"

# --- .claude/settings.json ----------------------------------------------------

hooks_of() { jq -r --arg t "$1" '.hooks.PreToolUse[] | select(.matcher | split("|") | index($t)) | .hooks[].command' "$ROOT/.claude/settings.json"; }
# shellcheck disable=SC2016 # expanded by the inner bash
for pair in Edit:hook-worktree Write:hook-worktree NotebookEdit:hook-worktree Bash:hook-debug-logs; do
  expect "settings: ${pair%:*} runs ${pair#*:}.sh, which exists" 0 \
    bash -c '[[ "$1" == *"/scripts/$2.sh" ]] && CLAUDE_PROJECT_DIR="$3" && eval "test -x $1"' \
    _ "$(hooks_of "${pair%:*}")" "${pair#*:}" "$ROOT"
done

# --- .githooks/pre-commit -------------------------------------------------------

hooked="$TMP/hooked"
mkdir -p "$hooked/tests"
cp -R "$ROOT/.githooks" "$hooked/" 2> /dev/null
printf '#!/usr/bin/env bash\n[[ ! -f broken ]] || { echo "ok   fine"; echo "FAIL a rule"; exit 1; }\n' > "$hooked/tests/conventions.test.sh"
chmod +x "$hooked/tests/conventions.test.sh"
new_repo "$hooked" a a
git -C "$hooked" config core.hooksPath .githooks
expect "pre-commit: allows a commit that follows the conventions" 0 git -C "$hooked" commit -q --allow-empty -m x
touch "$hooked/broken"
expect "pre-commit: blocks a commit that breaks a convention" 1 git -C "$hooked" commit -q --allow-empty -m x
# shellcheck disable=SC2016 # expanded by the inner bash
expect "pre-commit: shows only what fails" 0 bash -c 'out="$(git -C "$1" commit -q --allow-empty -m x 2>&1)"; [[ "$out" == *"FAIL a rule"* && "$out" != *"ok   fine"* ]]' _ "$hooked"
rm "$hooked/broken"
git -C "$hooked" worktree add -q "$hooked/wt" -b wt
touch "$hooked/wt/broken"
expect "pre-commit: in a worktree, checks that worktree" 1 git -C "$hooked/wt" commit -q --allow-empty -m x

# --- .ignore --------------------------------------------------------------------

if type -P rg > /dev/null; then
  mkdir -p "$eco/.work/42"; echo "needle()" > "$eco/.work/42/notes.md"
  found() { (cd "$eco" && rg --hidden -l needle . | sort | paste -sd ' ' -); }
  expect "ignore: a search from the root finds the service repos, not worktrees or temporary files" 0 \
    test "$(found)" = "./api/src/a.js ./web/a.js"
else
  echo "   ripgrep is not installed: the test of .ignore is skipped"
fi

echo
echo "Passed: $passed · Failed: $failed"
[[ $failed -eq 0 ]]
