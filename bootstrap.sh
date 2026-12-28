#!/usr/bin/env bash
# Sets up the ecosystem repo: clones missing repos and keeps every repo's main branch up to date.
#
# Usage:
#   ./bootstrap.sh setup      step by step, leave everything ready for you: local.mk, the session of
#                             the git host CLI and the repos. It can run again
#   ./bootstrap.sh            clone the missing "core" repos and update every repo you have
#   ./bootstrap.sh --all      also clone the "optional" repos
#   ./bootstrap.sh status     show the branch and state of each repo and of its worktrees
#   ./bootstrap.sh prune      remove the worktrees already merged and clean, with their local branch
#   ./bootstrap.sh branch X   create branch X (the local one, the remote one someone else pushed,
#                             or a new one from the main branch) in a worktree
#                             <repo>/.worktrees/X of each given repo, without touching its main
#                             checkout. If <repo> is a symbolic link, it is replaced by the
#                             worktree at that same path:
#                             ./bootstrap.sh branch fix/login-loop api web
#   ./bootstrap.sh branch N   with the number of an issue of the ecosystem repo and no repos:
#                             create feature/N-<slug> (fix/N-<slug> if it is labelled bug) in
#                             the repos of the "Affected repos" section of its spec; <slug>
#                             comes from its title
#
# The workflow (README.md). Each step starts your agent (AGENT and METHOD, see
# scripts/agent.sh) with prompts/<step>.md; scripts/host.sh talks to the git host:
#   ./bootstrap.sh explore [idea]
#                             explore an idea, without code or issues
#   ./bootstrap.sh propose <feature|bug> [idea]
#                             write the spec and create its issue
#   ./bootstrap.sh verify N   review the spec of issue N before building it, in a new session
#   ./bootstrap.sh apply N    branch N, then implement it with TDD and open one PR per repo
#   ./bootstrap.sh review N   review the implementation against the spec, in a new session
#                             (creates the worktrees if needed). With AGENT_REVIEWER set to
#                             another agent, that agent reviews first and yours checks its report.
#                             Does not start with failed checks or conflicts; run again, it only
#                             reviews what changed since the previous report
#   ./bootstrap.sh respond N  deal with what keeps the open PRs of issue N from being merged:
#                             failing checks, conflicts and reviewers' comments
#   ./bootstrap.sh archive N  once every PR is merged: your agent writes the final summary and
#                             checks docs/; then the summary is published, the issue closed and
#                             its worktrees, branches and temporary files removed
#   ./bootstrap.sh reject N <reason>
#                             drop issue N: close its open PRs with the reason, publish it on the
#                             issue, close it as not planned and remove worktrees, branches and
#                             temporary files (does nothing if a PR is already merged)
#
#   ./bootstrap.sh map-review review docs/system-map.md against the code and open a PR of the
#                             ecosystem repo with the changes (no issue)
#   ./bootstrap.sh doctor     check the ecosystem repo is filled in and set up (placeholders, TODOs,
#                             system map age, files left out by .gitignore, the git host CLI,
#                             origin/HEAD, and that the ecosystem repo is on its main branch, up
#                             to date)
#   ./bootstrap.sh tests      run every suite in tests/ (and shellcheck, if installed)
#
# Safe to run as often as you like: it never deletes anything, never switches your
# branch and never touches your files (branch only replaces repo symbolic links). If a
# repo is on another branch, its main branch is updated in the background without moving
# you off your branch.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/local-mk.sh
source "$ROOT/scripts/local-mk.sh"
load_local_mk
LIST="$ROOT/repos.txt"
# From the shell of an agent, the steps stay in its session (see scripts/agent.sh).
AGENT_SESSION="${AGENT_SESSION:-$([[ -t 0 && -z "${CLAUDECODE:-}${CODEX_THREAD_ID:-}${CURSOR_AGENT:-}" ]] && echo new || echo current)}"
export AGENT_SESSION

# Main branch used when repos.txt does not set one for a repo.
# Override for a single run with: DEFAULT_BRANCH=master ./bootstrap.sh
DEFAULT_BRANCH="${DEFAULT_BRANCH:-main}"

cd "$ROOT"

# Reads repos.txt and prints "folder url group branch" per line, skipping comments and blanks.
read_repos() {
  grep -vE '^\s*(#|$)' "$LIST" | awk -v def="$DEFAULT_BRANCH" '{print $1, $2, $3, ($4 == "" ? def : $4)}'
}

# Whether sync deals with a repo: the core ones, those already cloned and, with --all, the rest.
want_repo() {
  local dir="$1" group="$2" include_optional="$3"
  [[ "$group" == "core" || "$include_optional" == "yes" || -e "$dir" ]]
}

# Main branch of a repo already in the ecosystem repo, as configured in repos.txt.
main_branch_of() {
  local target="$1" dir _url _group branch
  while read -r dir _url _group branch; do
    [[ "$dir" == "$target" ]] && { echo "$branch"; return; }
  done < <(read_repos)
  echo "$DEFAULT_BRANCH"
}

# False only when the ecosystem repo has an origin but no origin/HEAD: git clone sets it, git
# init plus git remote add does not, and the documented commands start worktrees from it.
has_origin_head() {
  [[ -e "$ROOT/.git" ]] && git -C "$ROOT" remote get-url origin > /dev/null 2>&1 || return 0
  git -C "$ROOT" symbolic-ref --quiet refs/remotes/origin/HEAD > /dev/null
}

# Turns on .githooks/ in the ecosystem repo, unless the person already has hooks of their own
# there: core.hooksPath would turn those off.
enable_githooks() {
  local hooks
  [[ -e "$ROOT/.git" && -f "$ROOT/.githooks/pre-commit" ]] || return 0
  ! git -C "$ROOT" config core.hooksPath > /dev/null || return 0
  hooks="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)/hooks"
  [[ -z "$(find "$hooks" -type f ! -name '*.sample' 2> /dev/null)" ]] || return 0
  git -C "$ROOT" config core.hooksPath .githooks
  echo "-> ecosystem repo: commit hook turned on (.githooks/pre-commit)"
}

cmd_sync() {
  local include_optional="no"
  [[ "${1:-}" == "--all" ]] && include_optional="yes"

  if ! has_origin_head; then
    if git -C "$ROOT" remote set-head origin --auto > /dev/null 2>&1; then
      echo "-> ecosystem repo: origin/HEAD set to the remote's default branch"
    else
      echo "!! ecosystem repo: could not set origin/HEAD (git remote set-head origin --auto)"
    fi
  fi

  enable_githooks

  local cloned=0 updated=0 background=0 skipped=0 failed=0
  while read -r dir url group main; do
    want_repo "$dir" "$group" "$include_optional" || continue

    if [[ ! -e "$dir/.git" ]]; then
      if [[ -e "$dir" ]]; then
        echo "!! $dir exists but is not a git repo. Check it manually."
        failed=$((failed + 1)); continue
      fi
      echo "-> cloning $dir (large repos can take a few minutes)"
      if git clone --progress --branch "$main" "$url" "$dir"; then
        cloned=$((cloned + 1))
      else
        echo "!! could not clone $dir ($url, branch $main)"; failed=$((failed + 1))
      fi
      continue
    fi

    local branch dirty=""
    branch="$(git -C "$dir" rev-parse --abbrev-ref HEAD)"
    [[ -n "$(git -C "$dir" status --porcelain)" ]] && dirty="yes"

    # On the main branch, clean: regular pull.
    if [[ "$branch" == "$main" && -z "$dirty" ]]; then
      if git -C "$dir" pull --quiet --ff-only origin "$main"; then
        updated=$((updated + 1))
      else
        echo "!! $dir: could not fast-forward $main (local commits on $main?)"
        failed=$((failed + 1))
      fi
      continue
    fi

    # On the main branch with uncommitted changes: git fast-forwards it if the new commits do
    # not touch your files; if they do, it refuses without writing anything.
    if [[ "$branch" == "$main" ]]; then
      local merge_err
      if ! git -C "$dir" fetch --quiet origin "$main"; then
        echo "!! $dir: could not fetch from the remote"; failed=$((failed + 1))
      elif merge_err="$(git -C "$dir" merge --quiet --ff-only "origin/$main" 2>&1)"; then
        echo "   $dir: $main updated; your uncommitted changes are intact"
        updated=$((updated + 1))
      else
        echo "   $dir: uncommitted changes on $main clash with the new commits; nothing was touched"
        # git lists the files involved, each after a tab.
        grep $'^\t' <<< "$merge_err" | sed 's/^\t/      /'
        echo "      commit or discard them and run sync again"
        skipped=$((skipped + 1))
      fi
      continue
    fi

    # On another branch, with the main branch checked out in another worktree (e.g. the clone
    # a repo link pointed to): git cannot move it from here, so pull it there if it is clean.
    local other
    other="$(worktree_of "$dir" "$main")"
    if [[ -n "$other" ]]; then
      if [[ -n "$(git -C "$other" status --porcelain)" ]]; then
        echo "   $dir: on '$branch'; $main is in $other with uncommitted changes, not updated"
        skipped=$((skipped + 1))
      elif git -C "$other" pull --quiet --ff-only origin "$main"; then
        updated=$((updated + 1))
      else
        echo "!! $dir: could not fast-forward $main in $other"; failed=$((failed + 1))
      fi
      continue
    fi

    # On another branch (clean or not): update the main branch in the background, without
    # switching branches or touching files. Only fast-forwards; otherwise git refuses.
    local before after
    before="$(git -C "$dir" rev-parse --quiet --verify "refs/heads/$main" || true)"
    if git -C "$dir" fetch --quiet origin "$main:$main"; then
      after="$(git -C "$dir" rev-parse "refs/heads/$main")"
      if [[ "$before" != "$after" ]]; then
        echo "   $dir: on '$branch'; $main updated in the background"
        background=$((background + 1))
      else
        echo "   $dir: on '$branch'; $main already up to date"
        skipped=$((skipped + 1))
      fi
    else
      echo "!! $dir: on '$branch'; could not update $main (local commits not on the remote?)"
      failed=$((failed + 1))
    fi
  done < <(read_repos)

  echo
  echo "Cloned: $cloned · Updated: $updated · Main updated in background: $background · Unchanged: $skipped · Errors: $failed"
  [[ $failed -eq 0 ]]
}

# "clean" or "uncommitted changes", for the checkout or worktree <dir>.
work_state() {
  if [[ -n "$(git -C "$1" status --porcelain)" ]]; then echo "uncommitted changes"; else echo "clean"; fi
}

cmd_status() {
  printf '%-20s %-34s %s\n' "REPO" "BRANCH" "STATE"
  while read -r dir _url _group _main; do
    if [[ ! -e "$dir/.git" ]]; then
      printf '%-20s %-34s %s\n' "$dir" "-" "not cloned"; continue
    fi
    printf '%-20s %-34s %s\n' "$dir" "$(git -C "$dir" rev-parse --abbrev-ref HEAD)" "$(work_state "$dir")"
    # Below it, the repo's other worktrees: path relative to the repo when inside it.
    local top path branch
    top="$(git -C "$dir" rev-parse --show-toplevel)"
    while read -r path branch; do
      [[ "$path" == "$top" ]] && continue
      printf '  └ %-32s %-34s %s\n' "${path#"$top"/}" "${branch:-(detached)}" "$(work_state "$path")"
    done < <(git -C "$dir" worktree list --porcelain \
      | awk '/^worktree /{if (p) print p, b; p=substr($0, 10); b=""} /^branch /{b=substr($0, 19)} END{if (p) print p, b}')
  done < <(read_repos)

  local merged
  merged="$(all_merged_worktrees)"
  if [[ -n "$merged" ]]; then
    echo
    echo "Worktrees already merged and clean (make prune removes them):"
    while read -r path branch; do echo "  ${path#"$ROOT"/} ${branch:-(detached)}"; done <<< "$merged"
  fi

  # A review holds only for the commits it reviewed (cmd_review writes them down).
  local dir wt sha stale=""
  for dir in .work/*/; do
    [[ -f "$dir/review-commits" ]] || continue
    while read -r wt sha; do
      [[ ! -d "$wt" || "$(git -C "$wt" rev-parse HEAD)" == "$sha" ]] \
        || stale+="  #$(basename "$dir"): $wt"$'\n'
    done < "$dir/review-commits"
  done
  if [[ -n "$stale" ]]; then
    echo
    echo "Reviews that no longer hold, with commits after them (run eco-review again):"
    printf '%s' "$stale"
  fi
}

# Worktrees of <dir> already merged, as "<path> <branch>": clean, and with their last commit
# (and the one of their remote branch, if any) on origin/<main>, brought in by a merge. A new
# worktree with no commits of its own is on the first-parent line of main and does not count.
# Neither does a repo folder that is itself a worktree (it lives at the root).
# merged_worktrees <dir> <main>
merged_worktrees() {
  local dir="$1" main="$2" mainline path head branch upstream
  mainline="$(git -C "$dir" rev-list --first-parent "origin/$main" 2> /dev/null)" || return 0
  while read -r path head branch; do
    [[ "$path" == "$ROOT" || "$(dirname "$path")" == "$ROOT" ]] && continue
    git -C "$dir" merge-base --is-ancestor "$head" "origin/$main" || continue
    grep -qxF "$head" <<< "$mainline" && continue
    [[ -z "$(git -C "$path" status --porcelain)" ]] || continue
    # If the branch went on on the remote after the merge, someone is still working on it.
    upstream="$(git -C "$path" rev-parse --quiet --verify "@{upstream}")" \
      && ! git -C "$dir" merge-base --is-ancestor "$upstream" "origin/$main" && continue
    echo "$path $branch"
  done < <(git -C "$dir" worktree list --porcelain | tail -n +2 \
    | awk '/^worktree /{if (p) print p, h, b; p=substr($0, 10); h=""; b=""} /^HEAD /{h=$2} /^branch /{b=substr($0, 19)} END{if (p) print p, h, b}')
}

# The merged worktrees of the ecosystem repo and of every cloned repo.
all_merged_worktrees() {
  local dir main
  [[ -e "$ROOT/.git" ]] && merged_worktrees "$ROOT" "$(ecosystem_branch)"
  while read -r dir _url _group main; do
    [[ -e "$ROOT/$dir/.git" ]] && merged_worktrees "$ROOT/$dir" "$main"
  done < <(read_repos)
}

# Removes the merged worktrees and their local branches. Remote branches are left to the git
# host (deleted on merge) or to archive.
cmd_prune() {
  local path branch main removed=0
  while read -r path branch; do
    [[ -n "$path" ]] || continue
    main="$(git -C "$path" worktree list --porcelain | sed -n '1s/^worktree //p')"
    if ! git -C "$main" worktree remove "$path" 2> /dev/null; then
      echo "!! could not remove ${path#"$ROOT"/} (files owned by another user?); remove it with sudo rm -rf and run git -C $main worktree prune"
      continue
    fi
    # Already on origin/<main>: -D loses nothing even if the local main branch is behind.
    [[ -z "$branch" ]] || git -C "$main" branch -D "$branch" > /dev/null
    echo "-> removed ${path#"$ROOT"/} ${branch:-(detached)}"
    removed=$((removed + 1))
  done <<< "$(all_merged_worktrees)"
  echo "Worktrees removed: $removed"
}

# Path of the worktree of <repo> that has <branch> checked out, or nothing.
worktree_of() {
  git -C "$1" worktree list --porcelain \
    | awk -v b="branch refs/heads/$2" '/^worktree /{p=substr($0, 10)} $0 == b {print p}'
}

# Creates the worktree <path> of <repo> on <branch>: the local one if it exists; otherwise
# the one on the remote (someone else pushed it); otherwise a new one from origin/<main>.
add_worktree() {
  local repo="$1" path="$2" name="$3" main="$4"
  if git -C "$repo" show-ref --verify --quiet "refs/heads/$name"; then
    git -C "$repo" worktree add --quiet "$path" "$name"
  elif git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/$name"; then
    git -C "$repo" worktree add --quiet --track -b "$name" "$path" "origin/$name"
  else
    git -C "$repo" worktree add --quiet --no-track -b "$name" "$path" "origin/$main"
  fi
}

# Worktrees live in <repo>/.worktrees/: the repo ignores them without touching its .gitignore.
ignore_worktrees() {
  local exclude
  exclude="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
  mkdir -p "$(dirname "$exclude")"
  grep -qxF '/.worktrees/' "$exclude" 2>/dev/null || echo '/.worktrees/' >> "$exclude"
}

# The workflow commands are files of the ecosystem repo: on another branch, or with its main
# branch behind, another version of them runs. Prints a one-line warning, or nothing.
ecosystem_warning() {
  local main branch behind
  main="$(ecosystem_branch)"
  branch="$(git -C "$ROOT" branch --show-current 2> /dev/null)" || return 0
  if [[ "$branch" != "$main" ]]; then
    echo "The ecosystem repo is on ${branch:-a detached HEAD}, not on $main: the commands of that branch run"
    return 0
  fi
  git -C "$ROOT" fetch --quiet origin "$main" 2> /dev/null || return 0
  behind="$(git -C "$ROOT" rev-list --count "HEAD..origin/$main" 2> /dev/null)" || return 0
  if [[ "$behind" -gt 0 ]]; then
    echo "The ecosystem repo is $behind commit(s) behind origin/$main: update it with git pull"
  fi
}

# Warns (without stopping) before a workflow command if the ecosystem repo is not on its
# main branch, up to date.
warn_ecosystem() {
  local warning
  warning="$(ecosystem_warning)"
  if [[ -n "$warning" ]]; then echo "!! $warning" >&2; fi
}

cmd_branch() {
  local name="${1:?Give the branch name}"; shift
  warn_ecosystem

  # Without repos, <name> is the number of an issue: the branch and the repos come from it.
  if [[ $# -eq 0 ]]; then
    is_issue "$name" \
      || { echo "Give the affected repos, e.g.: branch $name api web, or the number of an issue"; exit 1; }
    local n="$name" out
    out="$(issue_branch "$n")" || exit 1
    name="${out%%$'\n'*}"
    # shellcheck disable=SC2086 # repo names have no spaces
    set -- ${out#*$'\n'}
    echo "   repos of issue #$n: $*"
  fi

  # Keeps going after a failure so the other repos still get the branch, but exits
  # non-zero if any repo failed: callers (people or agents) must not miss it.
  local failed=0 dir main path link target
  for dir in "$@"; do
    [[ -e "$dir/.git" ]] || { echo "!! $dir is not cloned"; failed=$((failed + 1)); continue; }
    path="$(worktree_of "$dir" "$name")"
    if [[ -n "$path" ]]; then
      echo "   $dir: $name is already in ${path#"$ROOT"/}"; continue
    fi
    # New branches always start from the latest main branch on the remote,
    # even if the repo is on another branch or its local main branch is behind.
    main="$(main_branch_of "$dir")"
    git -C "$dir" fetch --quiet origin "$main" \
      || { echo "!! $dir: could not fetch $main"; failed=$((failed + 1)); continue; }
    # If the branch is already on the remote (someone else pushed it), it starts from there.
    git -C "$dir" fetch --quiet origin "+refs/heads/$name:refs/remotes/origin/$name" 2> /dev/null || true

    # A linked repo is replaced by a worktree at the same path, so nothing is written to
    # the clone the link points to. The link is put back if that fails.
    if [[ -L "$dir" ]]; then
      link="$(readlink "$dir")"; target="$(cd "$dir" && pwd -P)"; path="$dir"
      rm "$dir"
      add_worktree "$target" "$ROOT/$dir" "$name" "$main" || { ln -s "$link" "$dir"; path=""; }
    else
      path="$dir/.worktrees/$name"
      ignore_worktrees "$dir"
      add_worktree "$dir" "$ROOT/$path" "$name" "$main" || path=""
    fi
    if [[ -n "$path" ]]; then
      echo "-> $dir: $name in $path"
    else
      echo "!! $dir: could not create the worktree of $name"; failed=$((failed + 1))
    fi
  done

  [[ $failed -eq 0 ]] || { echo; echo "Errors: $failed"; return 1; }
}

# Main branch of the ecosystem repo itself: the remote's default branch if git knows it,
# otherwise DEFAULT_BRANCH.
ecosystem_branch() {
  local head
  head="$(git -C "$ROOT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  if [[ -n "$head" ]]; then echo "${head#origin/}"; else echo "$DEFAULT_BRANCH"; fi
}

is_issue() { [[ "$1" =~ ^[0-9]+$ ]]; }

# Branch-friendly form of an issue title: "Export orders to CSV!" -> export-orders-to-csv.
slug() {
  tr '[:upper:]' '[:lower:]' <<< "$1" | sed -E 's/[^a-z0-9]+/-/g; s/^-+//' | cut -c1-40 | sed -E 's/-+$//'
}

# Prints the section <heading> of the spec it reads.
spec_section() {
  awk -v heading="$1" '
    /^##[[:space:]]/ { on = (index($0, heading) > 0); next }
    /^#/ { on = 0 }
    on
  '
}

# Whether the spec of issue <n> says that it affects no repo ("- None: <where it is done>"), e.g.
# a change of settings in a console.
affects_no_repo() {
  scripts/host.sh issue-get "$1" body | tr -d '\r' | spec_section "Affected repos" \
    | grep -qiE '^[[:space:]]*[-*][[:space:]]+none([[:space:]:.,]|$)'
}

# Prints the branch of issue <n> and, on the next lines, the repos of the "Affected repos"
# section of its spec, once each. Fails before anything is created if the issue does not
# exist, its spec lists no repo, or names a repo that is not in repos.txt.
issue_branch() {
  local n="$1" title body labels type repos known repo unknown=""
  title="$(scripts/host.sh issue-get "$n" title)" || return 1
  body="$(scripts/host.sh issue-get "$n" body | tr -d '\r')" || return 1
  labels="$(scripts/host.sh issue-get "$n" labels)" || return 1

  repos="$(spec_section "Affected repos" <<< "$body" \
    | awk '/^[[:space:]]*[-*][[:space:]]+/ { sub(/^[[:space:]]*[-*][[:space:]]+/, ""); gsub(/`/, ""); print $1 }' | sort -u)"
  [[ -n "$repos" ]] \
    || { echo "!! The spec of issue #$n lists no repo under \"## Affected repos\" (see templates/spec.md)" >&2; return 1; }

  known="$(read_repos | awk '{print $1}')"
  for repo in $repos; do
    grep -qxF "$repo" <<< "$known" || unknown="$unknown $repo"
  done
  [[ -z "$unknown" ]] || { echo "!! The spec of issue #$n names repos that are not in repos.txt:$unknown" >&2; return 1; }

  if grep -qxF bug <<< "$labels"; then type=fix; else type=feature; fi
  echo "$type/$n-$(slug "$title")"
  echo "$repos"
}

# Leaves the branch of issue <n> in worktrees of its repos. Sets ISSUE_BRANCH, ISSUE_REPOS
# (one per line) and ISSUE_WORKTREES (paths from the root, separated by spaces).
checkout_issue() {
  local out repo path
  out="$(issue_branch "$1")" || return 1
  ISSUE_BRANCH="${out%%$'\n'*}"; ISSUE_REPOS="${out#*$'\n'}"; ISSUE_WORKTREES=""
  # shellcheck disable=SC2086 # repo names have no spaces
  cmd_branch "$ISSUE_BRANCH" $ISSUE_REPOS || return 1
  for repo in $ISSUE_REPOS; do
    path="$(worktree_of "$repo" "$ISSUE_BRANCH")"
    ISSUE_WORKTREES+="${ISSUE_WORKTREES:+ }${path#"$(cd "$ROOT" && pwd -P)"/}"
  done
}

need_issue() {
  is_issue "${2:-}" || { echo "Give the number of the issue, e.g.: $1 42" >&2; exit 1; }
}

cmd_explore() {
  warn_ecosystem
  exec scripts/agent.sh explore ${1:+"Idea: $1"}
}

# Reviews the whole system map against the code with the agent, without an issue.
cmd_map_review() {
  warn_ecosystem
  exec scripts/agent.sh map-review
}

# Drafts go to a folder of their own in .work/ until the issue has a number: the agent
# renames it to .work/<n>/ once it creates the issue.
cmd_propose() {
  warn_ecosystem
  local type="${1:-}" idea="${2:-}" draft
  [[ "$type" == feature || "$type" == bug ]] || { echo "Give the type: propose <feature|bug> [idea]" >&2; exit 1; }
  mkdir -p .work
  draft="$(mktemp -d ".work/draft-$(date +%Y%m%d)-XXXX")"
  exec scripts/agent.sh propose "Type: $type" "Draft: $draft" ${idea:+"Idea: $idea"}
}

# verify and review need eyes that did not write the spec or the code: a new session, with a UI
# or without one (headless, the one the skills start from inside an agent).
need_new_session() {
  [[ "$AGENT_SESSION" == new || "$AGENT_SESSION" == headless ]] && return 0
  echo "!! $1 needs a clean session: run it with the skill eco-$1, or from a terminal (./bootstrap.sh $1 <n>)" >&2
  exit 1
}

# Without a UI nobody can answer: the agent only writes the report, and the session that started
# it presents it to the person.
cmd_verify() {
  warn_ecosystem
  need_issue verify "${1:-}"
  need_new_session verify
  local report=".work/$1/verify.md"
  mkdir -p ".work/$1"
  [[ "$AGENT_SESSION" == headless ]] || exec scripts/agent.sh verify "$1" "Report: $report"
  rm -f "$report"
  scripts/agent.sh verify "$1" "Report: $report" \
    "No person: do only the \"Review\" and finish; another session presents the report." || exit 1
  [[ -s "$report" ]] || { echo "!! The review ended with no report in $report" >&2; exit 1; }
  printf '\nInstructions for this session: read the report in %s and follow "With the person" in prompts/verify.md.\n' "$report"
}

cmd_apply() {
  warn_ecosystem
  need_issue apply "${1:-}"
  if affects_no_repo "$1"; then
    echo "!! The spec of issue #$1 affects no repo: there is nothing to build. Once it is done, run archive $1" >&2
    exit 1
  fi
  checkout_issue "$1" || exit 1
  scripts/host.sh issue-assign-me "$1" || echo "   Could not assign issue #$1 to you: do it by hand"
  mkdir -p ".work/$1"
  exec scripts/agent.sh apply "$1" "Branch: $ISSUE_BRANCH" "Worktrees: $ISSUE_WORKTREES"
}

# Deals with what keeps the open PRs of an issue from being merged: failing checks, conflicts
# and reviewers' comments. Works in the session that built the issue or in a new one.
cmd_respond() {
  warn_ecosystem
  need_issue respond "${1:-}"
  local n="$1" repo out state number url open=()
  checkout_issue "$n" || exit 1
  for repo in $ISSUE_REPOS; do
    out="$(scripts/host.sh pr-list "$repo" "$ISSUE_BRANCH")" || { echo "!! $repo: its PRs could not be listed" >&2; exit 1; }
    while read -r state number url; do
      [[ "$state" == open ]] && open+=("Open PR of $repo: $number $url")
    done <<< "$out"
  done
  [[ ${#open[@]} -gt 0 ]] || { echo "!! #$n has no open PR: there is nothing to deal with" >&2; exit 1; }
  mkdir -p ".work/$n"
  exec scripts/agent.sh respond "$n" "Branch: $ISSUE_BRANCH" "Worktrees: $ISSUE_WORKTREES" "${open[@]}"
}

# Prints the worktrees of the issue that conflict with the remote main branch, one per line.
conflicting_worktrees() {
  local repo wt main code
  for repo in $ISSUE_REPOS; do
    wt="$(worktree_of "$repo" "$ISSUE_BRANCH")"; main="$(main_branch_of "$repo")"
    git -C "$wt" fetch --quiet origin "$main" || echo "!! $repo: could not fetch $main" >&2
    # 1 means conflicts; git older than 2.38 has no --write-tree and fails with another code.
    code=0; git -C "$wt" merge-tree --write-tree HEAD "origin/$main" > /dev/null 2>&1 || code=$?
    [[ $code -ne 1 ]] || echo "${wt#"$(cd "$ROOT" && pwd -P)"/}"
  done
}

# Reviewed in a new session, from the worktrees (from the remote branch if someone else built
# it) and its PRs, against the spec. It does not start with failed checks or conflicts: fixing
# them changes the code under review.
cmd_review() {
  warn_ecosystem
  need_issue review "${1:-}"
  need_new_session review
  local n="$1" repo out prs state number url context=() pending=() failed=()
  checkout_issue "$n" || exit 1
  context=("Branch: $ISSUE_BRANCH" "Worktrees: $ISSUE_WORKTREES")
  for repo in $ISSUE_REPOS; do
    if out="$(scripts/host.sh pr-list "$repo" "$ISSUE_BRANCH" 2> /dev/null)"; then
      prs="$(paste -sd ',' - <<< "$out" | sed 's/,/, /g')"
    else
      prs="could not be listed"
    fi
    context+=("PRs of $repo: ${prs:-none}")
    while read -r state number url; do
      [[ "$state" == open ]] || continue
      state="$(scripts/host.sh pr-checks "$repo" "$number")" || state=unknown
      case "$state" in
        passed|none) ;;
        failed) failed+=("$repo: $url") ;;
        *) echo "!! The checks of $repo ($url) are $state: the review cannot call the PR ready to merge" >&2
           pending+=("Checks of $repo: $state ($url)") ;;
      esac
    done <<< "$out"
  done
  if [[ ${#failed[@]} -gt 0 ]]; then
    echo "!! Failed checks, fix them first (eco-respond $n):" >&2
    printf '   - %s\n' "${failed[@]}" >&2
    exit 1
  fi
  out="$(conflicting_worktrees)"
  if [[ -n "$out" ]]; then
    echo "!! Conflicts with the main branch, merge it first (eco-respond $n if the PR is open):" >&2
    printf '   - %s\n' "${out//$'\n'/$'\n   - '}" >&2
    exit 1
  fi
  context+=(${pending[@]+"${pending[@]}"})
  mkdir -p ".work/$n"

  # The previous report is kept as a round. If the branch only moved forward since then, the
  # reviewer starts from it and looks only at what is new.
  local report=".work/$n/review.md" commits=".work/$n/review-commits" round="" i=1 wt sha previous="" reviewed=""
  if [[ -s "$report" ]]; then
    while [[ -e ".work/$n/review-round-$i.md" ]]; do i=$((i + 1)); done
    round=".work/$n/review-round-$i.md"
    mv "$report" "$round"
    if [[ -s "$commits" ]]; then
      while read -r wt sha; do
        git -C "$wt" merge-base --is-ancestor "$sha" HEAD 2> /dev/null || { previous=""; break; }
        previous+="${previous:+; }$wt $sha"
      done < "$commits"
    fi
    [[ -z "$previous" ]] || context+=("Previous review: $round" "Commits of the previous review: $previous")
  fi
  # Read before the review: commits added while it runs are not covered by it.
  for wt in $ISSUE_WORKTREES; do reviewed+="$wt $(git -C "$wt" rev-parse HEAD)"$'\n'; done

  # With AGENT_REVIEWER set to another agent, that agent reviews first and AGENT checks its report.
  local reviewer="${AGENT_REVIEWER:-}" first code=0
  if [[ -n "$reviewer" && "$reviewer" != "${AGENT:-}" ]]; then
    first=".work/$n/review-$reviewer.md"
    rm -f "$first"
    AGENT="$reviewer" scripts/agent.sh review "$n" "${context[@]}" "Report: $first" \
      || echo "!! The review by $reviewer ended with an error"
    if [[ -s "$first" ]]; then
      context+=("First review: $first, by $reviewer")
    else
      echo "!! $reviewer left no report in $first: ${AGENT:-the main agent} reviews alone"
    fi
  fi
  scripts/agent.sh review "$n" "${context[@]}" "Report: $report" || code=$?

  if [[ -s "$report" ]]; then
    printf '%s' "$reviewed" > "$commits"
  else
    echo "!! The review left no report in $report${round:+: the previous one stays}" >&2
    [[ -z "$round" ]] || mv "$round" "$report"
  fi
  # The main branch may move on while the review runs, and the report would not cover it.
  out="$(conflicting_worktrees)"
  if [[ -n "$out" ]]; then
    echo "!! The main branch moved on during the review and now conflicts: merge it (eco-respond $n) and review again:" >&2
    printf '   - %s\n' "${out//$'\n'/$'\n   - '}" >&2
  fi
  return "$code"
}

# Whether the spec of issue <n> names a sensitive area ("Sensitive area: <name>", not "none").
touches_sensitive_area() {
  scripts/host.sh issue-get "$1" body | tr -d '\r*' | spec_section "Contracts and sensitive areas" \
    | grep -iE 'sensitive areas?:[[:space:]]*[^[:space:]]' | grep -qivE 'sensitive areas?:[[:space:]]*(none|no)([[:space:].,;]|$)'
}

# Only once every PR of the issue is merged: the agent writes the final summary (and opens the
# docs/ PR if needed); then the summary is published, the issue closed and its worktrees,
# branches and temporary files removed.
cmd_archive() {
  warn_ecosystem
  need_issue archive "${1:-}"
  local n="$1" out branch=none repos="" repo state number url merged open problems=() summary prs=() pr
  if affects_no_repo "$n"; then
    echo "   The spec of #$n affects no repo: there are no PRs to check"
  else
    out="$(issue_branch "$n")" || exit 1
    branch="${out%%$'\n'*}"; repos="${out#*$'\n'}"
  fi

  for repo in $repos; do
    merged=0; open=""
    out="$(scripts/host.sh pr-list "$repo" "$branch")" || { problems+=("$repo: its PRs could not be listed"); continue; }
    while read -r state number url; do
      case "$state" in
        merged) merged=$((merged + 1)); prs+=("$repo $number $url") ;;
        open) open+="${open:+, }$url" ;;
      esac
    done <<< "$out"
    if [[ -n "$open" ]]; then problems+=("$repo: PR not merged: $open")
    elif [[ $merged -eq 0 ]]; then problems+=("$repo: no merged PR of $branch")
    fi
  done
  if [[ ${#problems[@]} -gt 0 ]]; then
    echo "!! #$n cannot be closed yet:" >&2
    printf '   - %s\n' "${problems[@]}" >&2
    exit 1
  fi

  # Approving the PR counts as the review by someone else that a sensitive area needs.
  if touches_sensitive_area "$n"; then
    for pr in ${prs[@]+"${prs[@]}"}; do
      read -r repo number url <<< "$pr"
      [[ "$(scripts/host.sh pr-approvals "$repo" "$number")" != 0 ]] \
        || echo "!! #$n touches a sensitive area and $url was merged without an approval: check on the issue that someone else reviewed its spec" >&2
    done
  fi

  # An issue already closed (by hand, or archived before) is only cleaned up.
  local closed=""
  [[ "$(scripts/host.sh issue-get "$n" state)" == closed ]] && closed=yes
  if [[ -n "$closed" ]]; then
    echo "-> #$n was already closed: only its worktrees and branches are removed"
  else
    summary=".work/$n/summary.md"
    mkdir -p ".work/$n"
    # In an agent's session it takes two runs: the first prints the instructions; once the agent
    # runs it again with the approved summary, it publishes it and closes the issue.
    if [[ "$AGENT_SESSION" != current || ! -s "$summary" ]]; then
      scripts/agent.sh archive "$n" "Branch: $branch" "Repos: $(paste -sd ' ' - <<< "${repos:-none}")" "Summary: $summary" || true
      [[ "$AGENT_SESSION" != current ]] || exit 0
    fi
    [[ -s "$summary" ]] || { echo "!! No summary in $summary: #$n is not closed and nothing is removed" >&2; exit 1; }
    scripts/host.sh issue-comment "$n" "$summary"
    scripts/host.sh issue-close "$n" completed
  fi

  for repo in $repos; do remove_issue_branch "$repo" "$branch"; done
  # The findings of verify and review outlive the issue, to see what fails in the workflow.
  if [[ -s ".work/$n/findings.tsv" ]]; then
    mkdir -p .work/retro
    cat ".work/$n/findings.tsv" >> .work/retro/findings.tsv
  fi
  rm -rf ".work/$n"
  [[ -n "$closed" ]] || echo "-> #$n closed, with the summary published"
}

# Drops an issue: closes its open PRs with the reason, publishes it on the issue, closes it as
# not planned and removes worktrees, branches and temporary files. Does nothing if a PR is
# already merged: revert it first. If the spec lists no valid repo (a proposal left halfway),
# only the issue is closed.
cmd_reject() {
  warn_ecosystem
  need_issue reject "${1:-}"
  local n="$1" reason="${2:-}" out branch="" repos="" repo state number url problems=() closes=() pr
  [[ -n "$reason" ]] || { echo "Give the reason: reject $n \"<reason>\"" >&2; exit 1; }
  if out="$(issue_branch "$n" 2> /dev/null)"; then
    branch="${out%%$'\n'*}"; repos="${out#*$'\n'}"
  else
    echo "   The spec of #$n lists no valid repo: only the issue is closed"
  fi
  # The ecosystem repo is not in repos.txt, but may have the branch too (docs/, templates/...).
  if [[ -n "$branch" ]] && { has_local_branch . "$branch" || has_remote_branch . "$branch"; }; then
    repos+=$'\n.'
  fi

  for repo in $repos; do
    out="$(scripts/host.sh pr-list "$repo" "$branch")" || { problems+=("$repo: its PRs could not be listed"); continue; }
    while read -r state number url; do
      case "$state" in
        merged) problems+=("$repo: $url is already merged; revert it with another PR (see the spec's Rollback)") ;;
        open) closes+=("$repo $number") ;;
      esac
    done <<< "$out"
  done
  if [[ ${#problems[@]} -gt 0 ]]; then
    echo "!! #$n cannot be rejected yet:" >&2
    printf '   - %s\n' "${problems[@]}" >&2
    exit 1
  fi

  mkdir -p ".work/$n"
  printf '%s\n' "$reason" > ".work/$n/reason.md"
  for pr in ${closes[@]+"${closes[@]}"}; do
    repo="${pr% *}"; number="${pr#* }"
    scripts/host.sh pr-close "$repo" "$number" ".work/$n/reason.md" \
      || { echo "!! $repo: could not close PR $number; close it by hand and run reject again" >&2; exit 1; }
    echo "-> $repo: closed PR $number"
  done
  scripts/host.sh issue-comment "$n" ".work/$n/reason.md"
  scripts/host.sh issue-close "$n" not-planned

  for repo in $repos; do remove_issue_branch "$repo" "$branch"; done
  rm -rf ".work/$n"
  echo "-> #$n rejected, with the reason published"
}

has_local_branch() { git -C "$1" show-ref --verify --quiet "refs/heads/$2" 2> /dev/null; }
has_remote_branch() { git -C "$1" ls-remote --exit-code --heads origin "$2" > /dev/null 2>&1; }

# Removes the worktree and the branch (local and remote) of an issue in a repo. A worktree
# with uncommitted changes is kept, with its branch.
remove_issue_branch() {
  local repo="$1" branch="$2" path main linked=""
  path="$(worktree_of "$repo" "$branch")"
  main="$(git -C "$repo" worktree list --porcelain | sed -n '1s/^worktree //p')"
  if [[ "$path" == "$main" ]]; then
    echo "   $repo: $branch is checked out in the main checkout ($main); it is kept"; return
  fi
  if [[ -n "$path" ]]; then
    if [[ -n "$(git -C "$path" status --porcelain)" ]]; then
      echo "   $repo: $path has uncommitted changes; it is kept, with its branch"; return
    fi
    [[ "$path" == "$(cd "$repo" && pwd -P)" ]] && linked=yes
    if ! git -C "$main" worktree remove "$path" 2> /dev/null; then
      # Containers leave files owned by root (caches, reports) that only root can delete.
      echo "!! $repo: could not remove $path (files owned by another user, e.g. root from a container?)."
      echo "   Remove it with: sudo rm -rf '$path' && git -C '$main' worktree prune"
      return
    fi
    # It was a linked repo: it becomes the link again.
    [[ -z "$linked" ]] || ln -s "$main" "$repo"
  fi
  git -C "$main" branch -D "$branch" > /dev/null 2>&1 || true
  if has_remote_branch "$main" "$branch"; then
    git -C "$main" push --quiet origin --delete "$branch"
  fi
  echo "-> $repo: removed the worktree and the branch $branch"
}

# Files a team fills in when adopting the template.
context_files() {
  local f
  for f in AGENTS.md openspec/config.yaml docs/system-map.md docs/product/*.md docs/product/decisions/[0-9]*.md; do
    [[ -f "$f" && "$f" != */README.md ]] && echo "$f"
  done
}

# Prints "P file:line: <token>" for each unfilled placeholder and "T file:line: text" for
# each TODO, ignoring HTML comments. <id>, <n>, <slug>, <repo>, <branch>, <step>, <reason>
# and <short-description> are notation used by the rules themselves, not placeholders.
scan_context() {
  awk '
    FNR == 1 { in_comment = 0 }
    {
      line = $0; text = ""
      while (line != "") {
        if (in_comment) {
          i = index(line, "-->"); if (!i) break
          line = substr(line, i + 3); in_comment = 0
        } else {
          i = index(line, "<!--"); if (!i) { text = text line; break }
          text = text substr(line, 1, i - 1); line = substr(line, i + 4); in_comment = 1
        }
      }
      if (text ~ /TODO:/) print "T " FILENAME ":" FNR ": " text
      while (match(text, /<[^<>]+>/)) {
        token = substr(text, RSTART, RLENGTH)
        if (token !~ /^<(id|n|slug|repo|branch|step|reason|short-description)>$/) print "P " FILENAME ":" FNR ": " token
        text = substr(text, RSTART + RLENGTH)
      }
    }' "$@"
}

# Seconds since the epoch for a YYYY-MM-DD date, with GNU date or BSD/macOS date.
to_epoch() {
  date -d "$1" +%s 2>/dev/null || date -j -f %Y-%m-%d "$1" +%s 2>/dev/null
}

cmd_doctor() {
  local errors=0 warnings=0 kind rest f
  local files=()
  while read -r f; do files+=("$f"); done < <(context_files)

  # Placeholders are errors: the agent would read them as real values. TODOs are warnings.
  if [[ ${#files[@]} -gt 0 ]]; then
    while read -r kind rest; do
      if [[ "$kind" == P ]]; then
        echo "!! $rest  (placeholder not filled in)"; errors=$((errors + 1))
      else
        echo "   $rest"; warnings=$((warnings + 1))
      fi
    done < <(scan_context "${files[@]}")

    for f in "${files[@]}"; do
      if grep -q 'TEMPLATE:' "$f"; then
        echo "   $f: TEMPLATE comment still in place; delete it once the file is filled in"
        warnings=$((warnings + 1))
      fi
    done
  fi

  # The system map must be reviewed regularly: an outdated map misleads the agent.
  local max_age="${MAP_MAX_AGE_DAYS:-90}" reviewed epoch age
  if [[ -f docs/system-map.md ]]; then
    reviewed="$(sed -n 's/^Last reviewed: *\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\).*/\1/p' docs/system-map.md | head -n 1)"
    if [[ -n "$reviewed" ]] && epoch="$(to_epoch "$reviewed")"; then
      age=$(( ($(date +%s) - epoch) / 86400 ))
      if [[ $age -gt $max_age ]]; then
        echo "   docs/system-map.md: last reviewed $reviewed, $age days ago (limit: $max_age): run make map-review"
        warnings=$((warnings + 1))
      fi
    elif ! grep -q '^Last reviewed: *<' docs/system-map.md; then
      echo "   docs/system-map.md: no 'Last reviewed: YYYY-MM-DD' line"
      warnings=$((warnings + 1))
    fi
  fi

  # Without AGENTS.md the agent does not know the commands or the rules of the repo.
  local repo _url group _main
  while read -r repo _url group _main; do
    [[ "$group" == core && -e "$repo/.git" && ! -f "$repo/AGENTS.md" ]] || continue
    echo "   $repo: no AGENTS.md with its commands and rules (see templates/service-repo/)"
    warnings=$((warnings + 1))
  done < <(read_repos)

  local warning
  warning="$(ecosystem_warning)"
  if [[ -n "$warning" ]]; then echo "   $warning"; warnings=$((warnings + 1)); fi
  if ! has_origin_head; then
    echo "   origin/HEAD is not set in the ecosystem repo: run ./bootstrap.sh, or git remote set-head origin --auto"
    warnings=$((warnings + 1))
  fi

  # The workflow commands need the git host CLI, logged in.
  if ! warning="$(scripts/host.sh check-auth 2>&1)"; then
    echo "   ${warning#!! }: the workflow commands need it"; warnings=$((warnings + 1))
  fi

  # Anything ignored that is not a service repo never reaches the rest of the team.
  if git rev-parse --git-dir > /dev/null 2>&1; then
    local services path top
    services=" $(read_repos | awk '{printf "%s ", $1}')"
    while read -r path; do
      top="${path%%/*}"
      [[ "$services" == *" $top "* ]] && continue
      # Personal settings (agent, IDE) and temporary files, ignored on purpose.
      case "$path" in
        .claude/settings.local.json|CLAUDE.local.md|local.mk|.work/*|.worktrees/*|docs/superpowers/*|openspec/changes/*|.idea/*) continue ;;
      esac
      echo "   $path: ignored by .gitignore; if the team needs it, add it with '!' (see .gitignore)"
      warnings=$((warnings + 1))
    done < <(git status --ignored --porcelain | sed -n 's/^!! //p')
  fi

  echo
  echo "Errors: $errors · Warnings: $warnings"
  [[ $errors -eq 0 ]]
}

# Runs every suite in tests/, even after a failure, then shellcheck if it is installed.
# Returns the code of the first suite that failed.
cmd_tests() {
  local code=0 suite status
  for suite in "$ROOT"/tests/*.test.sh; do
    status=0; "$suite" || status=$?
    [[ $code -ne 0 ]] || code=$status
  done
  if command -v shellcheck > /dev/null; then
    local files=("$ROOT/bootstrap.sh" "$ROOT"/scripts/*.sh "$ROOT"/tests/*.test.sh)
    [[ ! -f "$ROOT/.githooks/pre-commit" ]] || files+=("$ROOT/.githooks/pre-commit")
    shellcheck "${files[@]}" || { [[ $code -ne 0 ]] || code=1; }
  else
    echo "   shellcheck is not installed: lint skipped"
  fi
  return "$code"
}

# --- setup ----------------------------------------------------------------

# Prints the answer, or <default> if it is left empty: ask <question> [default]
ask() {
  local answer=""
  printf '   %s%s: ' "$1" "${2:+ [$2]}" >&2
  read -r answer || true
  echo "${answer:-${2:-}}"
}
# yes_no <question> <y|n>: the second one is the default.
yes_no() { [[ "$(ask "$1 (y/n)" "$2")" =~ ^[yY] ]]; }

# "group/name" of a git URL (SSH, HTTPS or path), to recognise a repo whatever its host is called.
repo_key() { sed -E 's#\.git/?$##; s#:#/#g' <<< "$1" | awk -F/ 'NF >= 2 {print $(NF-1) "/" $NF}'; }
# The URL without "group/name": git@github.com:, https://gitlab.com/, git@alias:...
url_prefix() { sed -E 's#[^/:]+/[^/:]+/?$##' <<< "$1"; }
can_read() { GIT_TERMINAL_PROMPT=0 git ls-remote "$1" HEAD > /dev/null 2>&1 < /dev/null; }

OWN_WORKFLOW="I work with my own workflow: do not follow docs/flow.md."

# Writes local.mk with the answers.
setup_local_mk() {
  if [[ -f local.mk ]]; then echo "   local.mk already exists: it is kept"; return 0; fi
  local agent="" candidate workflow reviewer="" method="" host="" settings
  for candidate in claude codex agent; do
    if command -v "$candidate" > /dev/null; then agent="$candidate"; break; fi
  done
  agent="$(ask "Your agent: claude, codex, agent (Cursor) or another command" "$agent")"
  if [[ -z "$agent" ]]; then echo "!! The workflow needs an agent: install one and run setup again"; return 1; fi
  command -v "$agent" > /dev/null || echo "   $agent is not installed: install it before the first step"

  while true; do
    workflow="$(ask "Workflow: team (docs/flow.md) or own" team)"
    case "$workflow" in t|team|o|own) break ;; *) echo "   Answer team or own" ;; esac
  done
  settings="AGENT = $agent"$'\n'
  if [[ "$workflow" == o* ]]; then
    if [[ "$agent" == claude ]]; then
      grep -qsF "$OWN_WORKFLOW" CLAUDE.local.md || echo "$OWN_WORKFLOW" >> CLAUDE.local.md
      echo "   Your own workflow: written in CLAUDE.local.md"
    else
      echo "   Add this to the personal instructions of $agent (README.md, \"With a workflow of your own\"):"
      echo "      $OWN_WORKFLOW"
    fi
  else
    reviewer="$(ask "Another agent that reviews first in make review (empty for none)")"
    while true; do
      method="$(ask "Method: default, openspec or superpowers (SETUP.md, step 3)" default)"
      case "$method" in default|openspec|superpowers) break ;; *) echo "   There is no method \"$method\"" ;; esac
    done
    [[ -z "$reviewer" ]] || settings+="AGENT_REVIEWER = $reviewer"$'\n'
    settings+="METHOD = $method"$'\n'
  fi

  # scripts/host.sh takes the host from this URL.
  case "$(git remote get-url origin 2> /dev/null || true)" in
    *github*|*gitlab*) ;;
    *)
      while [[ "$host" != gh && "$host" != glab ]]; do
        host="$(ask "CLI of your git host: gh (GitHub) or glab (GitLab)" gh)"
      done
      settings+="GIT_HOST = $host"$'\n' ;;
  esac
  printf '%s' "$settings" > local.mk
  echo "   local.mk written"
}

# repos.txt has the URLs of the team. Someone who reaches the host in another way (an SSH alias,
# HTTPS) needs git to translate them. Only offered if it works.
setup_urls() {
  local url theirs mine
  url="$(read_repos | awk 'NR == 1 {print $2}')"
  if [[ -z "$url" ]] || can_read "$url"; then return 0; fi
  theirs="$(url_prefix "$url")"
  mine="$(url_prefix "$(git config --get remote.origin.url || true)")"
  if [[ -z "$mine" || "$mine" == "$theirs" ]] || ! can_read "$mine${url#"$theirs"}"; then
    echo "!! git cannot read $url: check your access"
    return 0
  fi
  echo "   git cannot read $theirs..., the URL of repos.txt, but it can read $mine..."
  if yes_no "Translate one to the other in your git configuration (git config --global)?" y; then
    git config --global --add "url.$mine.insteadOf" "$theirs"
  fi
}

# Moves a clone and repairs its worktrees, which hold absolute paths: move_repo <from> <to>
move_repo() {
  local from="$1" to="$2" path worktrees=()
  while read -r path; do
    [[ "$path" == "$from" ]] || worktrees+=("${path/#"$from"/$to}")
  done < <(git -C "$from" worktree list --porcelain | sed -n 's/^worktree //p')
  mv "$from" "$to" || { echo "!! Could not move $from"; return 1; }
  echo "   $(basename "$to"): moved from $from"
  [[ ${#worktrees[@]} -gt 0 ]] || return 0
  git -C "$to" worktree repair "${worktrees[@]}" > /dev/null 2>&1 \
    || echo "!! $to: check its worktrees with git worktree list"
}

# Looks in a folder for the missing repos, by their remote and not by the name of the folder, and
# links them or moves them here.
setup_existing_clones() {
  local dir url group _main missing=() core_missing=""
  while read -r dir url group _main; do
    [[ ! -e "$dir" ]] || continue
    missing+=("$dir $url")
    [[ "$group" != core ]] || core_missing=1
  done < <(read_repos)
  # Not for the optional ones alone: whoever does not want them would be asked every time.
  [[ -n "$core_missing" ]] || return 0

  local from
  from="$(ask "Folder where you already have the repos cloned (empty if none)")"
  [[ -n "$from" ]] || return 0
  from="$(cd "${from/#\~/$HOME}" 2> /dev/null && pwd -P)" \
    || { echo "   There is no such folder: the repos are cloned"; return 0; }

  local found=() git_dir repo key entry
  while read -r git_dir; do
    repo="$(dirname "$git_dir")"
    key="$(repo_key "$(git -C "$repo" config --get remote.origin.url || true)")"
    for entry in "${missing[@]}"; do
      if [[ "$(repo_key "${entry#* }")" == "$key" ]]; then found+=("${entry%% *} $repo"); fi
    done
  done < <(find "$from" -maxdepth 3 -name .git -type d -not -path '*/.worktrees/*' 2> /dev/null)
  if [[ ${#found[@]} -eq 0 ]]; then echo "   None of the missing repos is there: they are cloned"; return 0; fi

  echo "   Found:"
  for entry in "${found[@]}"; do echo "      ${entry%% *} <- ${entry#* }"; done
  echo "   Moving a clone takes its branches, uncommitted changes and worktrees with it. Stop first"
  echo "   whatever is running from there."
  local how
  how="$(ask "Link them (l), move them here (m) or clone them again (n)?" l)"
  for entry in "${found[@]}"; do
    dir="${entry%% *}"; repo="${entry#* }"
    [[ ! -e "$dir" ]] || continue   # two clones of the same repo: the first one counts
    case "$how" in
      l|L) ln -s "$repo" "$dir" && echo "   $dir -> $repo" ;;
      m|M) move_repo "$repo" "$ROOT/$dir" ;;
    esac
  done
}

# Clones and updates the repos. The optional ones, only if the person wants them.
setup_repos() {
  local dir _url group _main optional="" all=""
  while read -r dir _url group _main; do
    [[ "$group" == core || -e "$dir" ]] || optional+="${optional:+, }$dir"
  done < <(read_repos)
  if [[ -n "$optional" ]] && yes_no "Clone the optional repos too ($optional)?" n; then all=--all; fi
  cmd_sync "$all"
}

# Step by step, leaves the ecosystem ready for one person. It can run again: it skips what is done
# and never deletes anything.
cmd_setup() {
  if [[ -n "${CLAUDECODE:-}${CODEX_THREAD_ID:-}${CURSOR_AGENT:-}" ]]; then
    echo "!! setup asks questions: run it from a terminal, not from an agent"; return 1
  fi
  if read_repos | grep -q 'git@github.com:acme/'; then
    echo "!! repos.txt still has the repos of the example: set up the ecosystem repo first (SETUP.md)"; return 1
  fi

  echo "1/4 Requirements"
  local tool to_install=""
  for tool in git jq; do command -v "$tool" > /dev/null || to_install+=" $tool"; done
  if [[ -n "$to_install" ]]; then echo "!! Install and run setup again:$to_install"; return 1; fi
  echo "   git and jq are installed"

  echo "2/4 Your settings (local.mk)"
  setup_local_mk || return 1

  echo "3/4 Git host"
  scripts/host.sh login || return 1
  setup_urls

  echo "4/4 Repos"
  setup_existing_clones
  setup_repos || { echo "!! Check the repos with errors and run setup again"; return 1; }

  local warning
  warning="$(ecosystem_warning)"
  [[ -z "$warning" ]] || echo "   $warning"
  echo
  echo "Ready. Start your agent in this folder and tell it what you want to do (README.md, \"How a change flows\")."
}

case "${1:-}" in
  setup) cmd_setup ;;
  status) cmd_status ;;
  prune) cmd_prune ;;
  branch) shift; cmd_branch "$@" ;;
  explore) shift; cmd_explore "$@" ;;
  map-review) cmd_map_review ;;
  propose) shift; cmd_propose "$@" ;;
  verify) shift; cmd_verify "$@" ;;
  apply) shift; cmd_apply "$@" ;;
  review) shift; cmd_review "$@" ;;
  respond) shift; cmd_respond "$@" ;;
  archive) shift; cmd_archive "$@" ;;
  reject) shift; cmd_reject "$@" ;;
  doctor) cmd_doctor ;;
  tests) cmd_tests ;;
  ""|--all) cmd_sync "${1:-}" ;;
  *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1 ;;
esac
