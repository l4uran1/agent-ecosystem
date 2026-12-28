#!/usr/bin/env bash
# Written conventions of the ecosystem repo that can be checked. Each check_<rule> gets the root of
# an ecosystem repo, prints what to do about each violation and fails if there is any. Each rule is
# tried on a broken copy, where it must fail, and on the real repo, where it must pass.
# .githooks/pre-commit runs this file before each commit.
#
# Usage: tests/conventions.test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

passed=0 failed=0

pass() { passed=$((passed + 1)); echo "ok   $1"; }
fail() { failed=$((failed + 1)); echo "FAIL $1"; printf '     | %s\n' "${2//$'\n'/$'\n     | '}"; }

# holds <rule>: the real repo follows the rule.
holds() {
  local out
  if out="$("check_$1" "$ROOT")"; then pass "$1: the repo follows it"; else fail "$1: the repo follows it" "$out"; fi
}

# broken <rule> <how> <command...>: the rule fails on a copy of the repo broken by the command,
# which runs at the root of the copy.
copies=0
broken() {
  local rule="$1" how="$2" copy; shift 2
  copies=$((copies + 1)); copy="$TMP/$copies"
  mkdir -p "$copy/.claude"
  cp -R "$ROOT/.agents" "$ROOT/prompts" "$ROOT/Makefile" "$copy/"
  cp -RP "$ROOT/.claude/skills" "$copy/.claude/"
  (cd "$copy" && "$@") || { fail "$rule: $how" "the copy could not be broken"; return; }
  if "check_$rule" "$copy" > /dev/null; then fail "$rule: $how" "the rule did not notice"; else pass "$rule: $how"; fi
}

# remove_line <file> <regex>: fails if no line matches.
remove_line() { grep -qE "$2" "$1" && { grep -vE "$2" "$1" > "$1.new"; mv "$1.new" "$1"; }; }
# replace <file> <text> <new text>: fails if the text is not there.
replace() {
  local content; content="$(cat "$1")"
  [[ "$content" == *"$2"* ]] && printf '%s\n' "${content//"$2"/$3}" > "$1"
}

# --- rules ------------------------------------------------------------------

# A skill that changes something only starts when the person names it. These only check.
CHECK_ONLY_SKILLS=" eco-doctor eco-status eco-tests "

check_skills_start_on_purpose() {
  local root="$1" bad=0 dir name
  for dir in "$root"/.agents/skills/eco-*/; do
    name="$(basename "$dir")"
    [[ "$CHECK_ONLY_SKILLS" != *" $name "* ]] || continue
    # The YAML header of SKILL.md, for Claude Code and Cursor; openai.yaml, for Codex.
    if ! awk 'NR > 1 && /^---$/ { exit } NR > 1' "$dir/SKILL.md" | grep -qx 'disable-model-invocation: true'; then
      echo "$name: add 'disable-model-invocation: true' to the header of its SKILL.md. If it only checks, add it to the list in AGENTS.md and to CHECK_ONLY_SKILLS. Convention: AGENTS.md › Workflow"
      bad=1
    fi
    if ! grep -qx '  allow_implicit_invocation: false' "$dir/agents/openai.yaml" 2> /dev/null; then
      echo "$name: set 'allow_implicit_invocation: false' under 'policy:' in its agents/openai.yaml. Convention: AGENTS.md › Workflow"
      bad=1
    fi
  done
  return $bad
}

check_skills_linked() {
  local root="$1" bad=0 dir name
  for dir in "$root"/.agents/skills/eco-*/; do
    name="$(basename "$dir")"
    if [[ "$(readlink "$root/.claude/skills/$name")" != "../../.agents/skills/$name" ]]; then
      echo "$name: link it for Claude Code with 'ln -s ../../.agents/skills/$name .claude/skills/$name' (a link, not a copy). Convention: README.md › How a change flows"
      bad=1
    fi
  done
  return $bad
}

# Every step (prompts/<step>.md, and reject, which needs no agent) and every command below has a
# skill eco-<name> that runs ./bootstrap.sh <name>, without repeating its logic.
check_skills_run_bootstrap() {
  local root="$1" bad=0 prompt name command
  local names=(reject status prune doctor tests sync sync-all)
  for prompt in "$root"/prompts/*.md; do names+=("$(basename "$prompt" .md)"); done
  for name in "${names[@]}"; do
    case "$name" in
      sync) command="./bootstrap.sh" ;;
      sync-all) command="./bootstrap.sh --all" ;;
      *) command="./bootstrap.sh $name" ;;
    esac
    # In a code span: `[AGENT_SESSION=... ]<command>[ <arguments>]`
    if ! grep -qE "\`([A-Z_]+=[a-z]+ )?${command//./\\.}( [<\"][^\`]*)?\`" "$root/.agents/skills/eco-$name/SKILL.md" 2> /dev/null; then
      echo "eco-$name: the skill must exist and run '$command'. Convention: docs/flow.md"
      bad=1
    fi
  done
  return $bad
}

check_make_targets_in_help() {
  local root="$1" bad=0 target
  while read -r target; do
    # FORCE is not a command, and $(ENV_TARGETS) is listed by help itself.
    [[ "$target" =~ ^[a-z] ]] || continue
    if ! grep -qE "^$target:.*## " "$root/Makefile"; then
      echo "$target: add '## <what it does>' at the end of the line '$target:' so that make help lists it. Convention: README.md › Daily use"
      bad=1
    fi
  done < <(sed -n 's/^\.PHONY://p' "$root/Makefile" | tr -s ' ' '\n')
  return $bad
}

# --- tests ------------------------------------------------------------------

skills=.agents/skills
holds skills_start_on_purpose
broken skills_start_on_purpose "fails without disable-model-invocation" \
  remove_line $skills/eco-apply/SKILL.md '^disable-model-invocation: true$'
broken skills_start_on_purpose "fails if Codex may start it" \
  replace $skills/eco-apply/agents/openai.yaml "invocation: false" "invocation: true"
broken skills_start_on_purpose "fails without the settings of Codex" rm $skills/eco-apply/agents/openai.yaml

holds skills_linked
broken skills_linked "fails when a link is missing" rm .claude/skills/eco-apply
broken skills_linked "fails with a copy instead of a link" \
  bash -c 'rm .claude/skills/eco-apply && cp -R .agents/skills/eco-apply .claude/skills/'

holds skills_run_bootstrap
broken skills_run_bootstrap "fails when a skill runs another step" \
  replace $skills/eco-review/SKILL.md "bootstrap.sh review" "bootstrap.sh apply"
broken skills_run_bootstrap "fails when a new step has no skill" bash -c 'echo "# New" > prompts/deploy.md'
broken skills_run_bootstrap "tells sync from sync-all" \
  replace $skills/eco-sync-all/SKILL.md "bootstrap.sh --all" "bootstrap.sh"

holds make_targets_in_help
broken make_targets_in_help "fails when a target has no description" \
  replace Makefile "doctor: ## " "doctor: # "

echo
echo "Passed: $passed · Failed: $failed"
[[ $failed -eq 0 ]]
