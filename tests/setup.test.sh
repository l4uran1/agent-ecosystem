#!/usr/bin/env bash
# Tests for "./bootstrap.sh setup". Every remote is a local repo, gh and the agents are fakes, and
# git reads a global configuration of its own: nothing touches the network or your settings.
#
# Usage: tests/setup.test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

passed=0 failed=0

unset CLAUDECODE CODEX_THREAD_ID CURSOR_AGENT AGENT AGENT_REVIEWER METHOD GIT_HOST
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main

# The only tools setup sees: those of the system it needs, without the real agents or gh.
mkdir "$TMP/bin"
for tool in bash env git jq awk sed grep find dirname basename mktemp mkdir mv ln cat rm paste head tr sort readlink cp date; do
  ln -s "$(type -P "$tool")" "$TMP/bin/$tool"
done
# fake <name> <body>
fake() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }
fake claude ""
# shellcheck disable=SC2016 # expanded by the fake, not here
fake gh 'echo "gh $*" >> "$FAKE_LOG"; [[ "$*" != "auth status" || ! -f "$FAKE_LOG.no-auth" ]]'

for repo in api web tool; do
  git init -q "$TMP/remotes/acme/$repo.git"
  git -C "$TMP/remotes/acme/$repo.git" commit -q --allow-empty -m init
done

# new <name>: an ecosystem repo just cloned, whose repos are api and web (core) and tool (optional).
# Sets eco (its folder) and out (what setup prints).
new() {
  eco="$TMP/$1/eco"; out="$TMP/$1/out"
  mkdir -p "$eco/scripts"
  cp "$ROOT/bootstrap.sh" "$eco/"
  cp "$ROOT/scripts/local-mk.sh" "$ROOT/scripts/host.sh" "$eco/scripts/"
  git init -q "$eco"
  git -C "$eco" remote add origin "file://$TMP/remotes/github/eco.git"
  printf 'api file://%s core\nweb file://%s core\ntool file://%s optional\n' \
    "$TMP/remotes/acme/api.git" "$TMP/remotes/acme/web.git" "$TMP/remotes/acme/tool.git" > "$eco/repos.txt"
  export FAKE_LOG="$TMP/$1/gh.log"
}
# setup <answer...>: runs setup with one answer per question. Without more answers, the defaults.
setup() {
  (cd "$eco" && printf '%s\n' "$@" | PATH="$TMP/bin" ./bootstrap.sh setup) > "$out" 2>&1
}
has_settings() { printf 'AGENT = claude\n' > "$eco/local.mk"; }

# check <description> <command...>
check() {
  local desc="$1"; shift
  if "$@"; then
    passed=$((passed + 1)); echo "ok   $desc"
  else
    failed=$((failed + 1)); echo "FAIL $desc"; sed 's/^/     | /' "$out"
  fi
}
not() { ! "$@"; }
said() { grep -qE -- "$1" "$out"; }
setting() { grep -qx -- "$1" "$eco/local.mk"; }

# --- requirements -----------------------------------------------------------

new no-jq
mkdir "$TMP/no-jq/bin"; cp -P "$TMP/bin/"* "$TMP/no-jq/bin/"; rm "$TMP/no-jq/bin/jq"
(cd "$eco" && PATH="$TMP/no-jq/bin" ./bootstrap.sh setup < /dev/null) > "$out" 2>&1; code=$?
check "stops at the start when a tool is missing" test $code -ne 0
check "names the missing tool" said "jq"
check "changes nothing when a tool is missing" test ! -e "$eco/local.mk" -a ! -e "$eco/api"

new from-agent
(cd "$eco" && CLAUDECODE=1 PATH="$TMP/bin" ./bootstrap.sh setup < /dev/null) > "$out" 2>&1; code=$?
check "does not run from an agent, which cannot answer" test $code -ne 0
check "from an agent, says to run it from a terminal" said "from a terminal"

new examples
cp "$ROOT/repos.txt" "$eco/repos.txt"
setup; code=$?
check "stops while repos.txt still has the examples of the template" test $code -ne 0
check "with the examples, points to SETUP.md" said "SETUP\.md"

# --- local.mk ---------------------------------------------------------------
# Questions: agent, workflow, reviewer, method. Then: folder of the clones, optional repos.

new defaults
setup; code=$?
check "works with the default answers" test $code -eq 0
check "proposes the agent that is installed" setting "AGENT = claude"
check "default method" setting "METHOD = default"
check "no reviewer unless asked for" not grep -q AGENT_REVIEWER "$eco/local.mk"
check "does not write GIT_HOST when the URL tells the host" not grep -q GIT_HOST "$eco/local.mk"
check "clones the core repos" test -d "$eco/api/.git" -a -d "$eco/web/.git"
check "does not clone the optional repos by default" test ! -e "$eco/tool"
check "follows the team's workflow by default" test ! -e "$eco/CLAUDE.local.md"
check "says that it is ready" said "^Ready"

setup; code=$?
check "can run again" test $code -eq 0
check "run again, does not ask for the settings" not said "Your agent"
check "run again, does not ask for clones it does not need" not said "already have the repos"

new answers
setup codex team claude wrong superpowers "" y
check "writes the agent" setting "AGENT = codex"
check "writes the reviewer" setting "AGENT_REVIEWER = claude"
check "asks again for a method that does not exist" setting "METHOD = superpowers"
check "says when the agent is not installed" said "codex is not installed"
check "clones the optional repos if asked" test -d "$eco/tool/.git"

new keeps-local-mk
echo "AGENT = mine" > "$eco/local.mk"
setup
check "keeps an existing local.mk" test "$(cat "$eco/local.mk")" = "AGENT = mine"

new no-agent
rm "$TMP/bin/claude"
setup ""; code=$?
fake claude ""
check "stops without an agent" test $code -ne 0
check "without an agent, does not write local.mk" test ! -e "$eco/local.mk"

new unknown-host
git -C "$eco" remote set-url origin "file://$TMP/remotes/git.example.com/eco.git"
setup "" "" "" "" gh
check "asks for the git host when the URL does not tell" setting "GIT_HOST = gh"

own="I work with my own workflow: do not follow docs/flow.md."
new own-claude
echo "My notes" > "$eco/CLAUDE.local.md"
setup "" o
check "own workflow: tells claude in CLAUDE.local.md" grep -qxF "$own" "$eco/CLAUDE.local.md"
check "own workflow: keeps what CLAUDE.local.md had" grep -qx "My notes" "$eco/CLAUDE.local.md"
check "own workflow: does not ask for method or reviewer" not said "Method|review"
check "own workflow: writes local.mk" setting "AGENT = claude"

new own-codex
setup codex own
check "own workflow: with another agent, prints the sentence to add" said "do not follow docs/flow\.md"
check "own workflow: with another agent, writes no file of claude" test ! -e "$eco/CLAUDE.local.md"

# --- git host ---------------------------------------------------------------

new logged-in; has_settings
setup
check "does not log in twice" not grep -q "auth login" "$FAKE_LOG"

new logged-out; has_settings
touch "$FAKE_LOG.no-auth"
setup
check "logs in to the git host" grep -qx "gh auth login" "$FAKE_LOG"

# The team's URL cannot be reached, but the person cloned through another one (e.g. an SSH alias).
other_url() {
  new "$1"; has_settings
  sed -i.bak "s#file://$TMP/remotes/#file://$TMP/$1/team/#" "$eco/repos.txt"
  git -C "$eco" remote set-url origin "file://$TMP/remotes/github/eco.git"
  before="$(cat "$GIT_CONFIG_GLOBAL")"
}
other_url alias-yes
sed -i.bak "s#remotes/github/eco#remotes/acme/eco#" "$eco/.git/config"
echo "GIT_HOST = gh" >> "$eco/local.mk"
setup y
check "translates the team's URL to the one that works for the person" test -d "$eco/api/.git"
printf '%s\n' "$before" > "$GIT_CONFIG_GLOBAL"

other_url alias-no
sed -i.bak "s#remotes/github/eco#remotes/acme/eco#" "$eco/.git/config"
setup n; code=$?
check "leaves the git configuration alone if the person says no" test "$(cat "$GIT_CONFIG_GLOBAL")" = "$before"
check "fails when a repo cannot be cloned" test $code -ne 0
check "when a repo cannot be cloned, does not say it is ready" not said "^Ready"

other_url alias-useless
git -C "$eco" remote set-url origin "file://$TMP/elsewhere/github/eco.git"
setup
check "does not offer a URL that does not work either" not said "Translate"

# --- repos the person already has -------------------------------------------

# old_clones: a folder with a clone of api, on a branch, with uncommitted changes and a worktree.
old_clones() {
  old="$(dirname "$eco")/old"
  git clone -q "file://$TMP/remotes/acme/api.git" "$old/my-api"
  git -C "$old/my-api" switch -q -c feature/x
  echo wip > "$old/my-api/wip"
  git -C "$old/my-api" worktree add -q "$old/my-api/.worktrees/y" -b y 2> /dev/null
  git init -q "$old/no-remote"
}
new link; has_settings; old_clones
setup "$old"
check "finds a clone by its remote and links it by default" test "$(readlink "$eco/api")" = "$old/my-api"
check "clones the repos it does not find" test -d "$eco/web/.git"

new move; has_settings; old_clones
setup "$old" m
check "moves a clone if asked" test -d "$eco/api/.git" -a ! -L "$eco/api" -a ! -e "$old/my-api"
check "moves it with its branch" test "$(git -C "$eco/api" branch --show-current)" = feature/x
check "moves it with its uncommitted changes" test -f "$eco/api/wip"
check "moves it with its worktrees working" test "$(git -C "$eco/api/.worktrees/y" branch --show-current 2> /dev/null)" = y
check "leaves the other repos of the folder" test -d "$old/no-remote/.git"

new leave; has_settings; old_clones
setup "$old" n
check "leaves the clones where they are if asked, and clones again" test -d "$old/my-api/.git" -a -d "$eco/api/.git" -a ! -L "$eco/api"

new no-folder; has_settings
setup "$TMP/nowhere"
check "a folder that does not exist does not stop it" test -d "$eco/api/.git"

echo
echo "Passed: $passed · Failed: $failed"
[[ $failed -eq 0 ]]
