#!/usr/bin/env bash
# ============================================================
# Tests check-agent-commands.rb (backlog #0-207 AC4): it passes on the plugin's own definitions in a made-up product
# (tests/_product.sh, #0-393), every hook run,
# and fails, with the message the case names, when a definition's command list holds a form Claude Code refuses
# whatever the rules say (a recursive cp, git -C, a pipe, a glob, ..) or this factory refuses itself (an absolute path,
# which holds on one machine only: the spike of #0-392), one no allow rule matches,
# one a deny rule matches, one a session hook refuses (a push of another branch than the lock's) or the agent's own
# guard keyed on it refuses (a commit by the read-only defect-seeder), when an agent with Bash has no list and no
# exemption, an exemption or an ALSO_FOR entry is stale, or a list line is not "- `<command>`"; and (backlog #0-235)
# when an allow rule of either settings file, or of a preloaded skill's allowed-tools, runs a program outside
# SAFE_PREFIXES (rm, find, python3, git clean, any git subcommand, a gh or git subcommand nobody judged, a bare Bash),
# holds a shell operator, or an EXEMPT_RULES entry is stale; and (backlog #0-396 AC13) when an allow rule runs a shell
# or a wrapper, git with an option or a pattern for its subcommand, or a git subcommand that may commit unseen.
# Each case runs on a copy of .claude/ with one change.
# Needs ruby, jq and git.
# Run: plugins/autopilot/checks/test-agent-commands.sh   (checks/run.sh runs it in profitbuild/factory's CI, on every
# event: it has no list of inputs to skip it by, as run-agent-command-tests.sh, backlog #0-241, had in the first product)
# ============================================================
# The cases write Markdown list lines as literal text: a backtick in single quotes is meant.
# shellcheck disable=SC2016
set -uo pipefail

CHECK=${CHECK:-$(cd "$(dirname "$0")" && pwd)/check-agent-commands.rb}
# shellcheck source=../tests/_product.sh
. "$(dirname "$0")/../tests/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SRC="$WORK/product"; make_product "$SRC" || exit 1
failures=0
n=0
root=""

# fresh — a copy of the product's .claude/ and the plugin's agents and hooks (modes kept) in a new case root, in $root.
fresh() {
    n=$((n+1)); root="$WORK/case$n"
    mkdir -p "$root/plugins/autopilot" && cp -Rp "$SRC/.claude" "$root/"
    cp -Rp "$SRC/plugins/autopilot/hooks" "$root/plugins/autopilot/"   # the guards are the plugin's (backlog #0-346)
    cp -Rp "$SRC/plugins/autopilot/agents" "$root/plugins/autopilot/"  # and the agents (backlog #0-347)
    cp -Rp "$SRC/plugins/autopilot/skills" "$root/plugins/autopilot/"  # and the skills the agents preload (step 4b.2)
    cp -Rp "$SRC/plugins/autopilot/bin" "$root/plugins/autopilot/"     # and the message check guard-commit.sh runs (#0-396)
    # profile-hook.sh reads the configuration (scripts/_config.sh) and runs the profile's hooks (backlog #0-346 AC5).
    mkdir -p "$root/plugins/autopilot/scripts" "$root/.factory" && cp -p "$SRC/plugins/autopilot/scripts/_config.sh" "$root/plugins/autopilot/scripts/"
    cp -Rp "$SRC/plugins/autopilot/profiles" "$root/plugins/autopilot/" && cp -p "$SRC/.factory/autopilot.json" "$root/.factory/"
    rm -f "$root/.claude/settings.local.json"
}
# expect <0|1> <name> [<text the output must contain>] [<hooks>] — starts the check on $root in the background and
# records what it must give; report reads every case in order once all have ended. <hooks> is what the check's
# --hooks-for gets (backlog #0-338): the agents whose hooks the case's expected failure needs, `all` for every hook
# (no flag), and `none` when left out — every rule but the hooks still covers every form, and the hooks are 770
# processes a run. A case that expects a hook's refusal and names no agent gets exit 0 and fails loudly; the
# first case runs them all. Each case has its own root, which nothing changes after expect, so the
# cases run in parallel: one run of the check took seconds with every hook for every listed form (fewer since
# --hooks-for), and run one after another the cases took three minutes of Factory guards (#0-207, review round 1).
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
case_roots=(); case_wants=(); case_names=(); case_texts=()
expect() {
    local hooks=${4:-none} flag=()
    [ "$hooks" = all ] || flag=(--hooks-for "$hooks")
    case_roots+=("$root"); case_wants+=("$1"); case_names+=("$2"); case_texts+=("${3:-}")
    # bash 3.2 (macOS) has no `wait -n`: poll for a free slot.
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 0.2; done
    # ${flag[@]+…}: an empty array under `set -u` is an unbound variable to bash 3.2 (macOS), which ci-local's and the
    # owner's runs may use.
    # LC_ALL=C: Ruby then reads US-ASCII unless told otherwise, as in a bare container, and the definitions hold more.
    ( LC_ALL=C LANG=C ruby "$CHECK" "$root" ${flag[@]+"${flag[@]}"} >"$root.out" 2>&1; echo "$?" >"$root.rc" ) &
}
report() {
    local i want name text out rc
    wait
    for i in "${!case_roots[@]}"; do
        want=${case_wants[$i]} name=${case_names[$i]} text=${case_texts[$i]}
        out=$(cat "${case_roots[$i]}.out"); rc=$(cat "${case_roots[$i]}.rc" 2>/dev/null || echo missing)
        if [ "$rc" != "$want" ]; then
            echo "::error::$name: expected exit $want, got $rc"; printf '%s\n' "$out" | sed 's/^/    /'; failures=$((failures+1))
        elif [ -n "$text" ] && ! grep -qF -- "$text" <<<"$out"; then
            echo "::error::$name: the output does not say \"$text\""; printf '%s\n' "$out" | sed 's/^/    /'; failures=$((failures+1))
        else echo "  ok: $name"; fi
    done
}
# listed <agent> <line> — a fresh copy whose <agent>.md command list also holds <line>, as its first line.
listed() {
    fresh
    AGENT_FILE="$root/plugins/autopilot/agents/$1.md" LINE="$2" ruby -e '
      f = ENV.fetch("AGENT_FILE"); s = File.read(f, encoding: "UTF-8")
      s.sub!("<!-- commands:start -->\n", "<!-- commands:start -->\n#{ENV.fetch("LINE")}\n") or abort "no list in #{f}"
      File.write(f, s)'
}

# A case whose setup fails would run the check on an unchanged copy, and one that expects exit 0 would pass testing nothing:
# so a command that fails between the cases fails this file (the independent review of incident-platform #0-393 step 2).
trap 'echo "::error::line $LINENO: the setup of a case failed"; failures=$((failures+1))' ERR

echo "check-agent-commands (backlog #0-207 AC4)"
# The whole product, not fresh's copy of the parts the cases change.
root="$WORK/whole"; cp -Rp "$SRC" "$root"
expect 0 "the plugin's own definitions pass, every hook run" "pass their hooks and an allow rule" all
listed picker '- `cp -r .ai/work/_template .ai/work/0-25`'
expect 1 "a recursive cp (the third case)"          "a recursive cp"
listed picker '- `mkdir -p /workspace/.ai/work/0-25`'
expect 1 "an absolute path"                         "an absolute or ~ path"
listed implementer '- `git -C incident-service status`'
expect 1 "git -C"                                   "git -C"
listed implementer '- `cd incident-service`'
expect 1 "cd"                                       "cd, which Claude Code"
listed picker '- `ls ~/.ai/work`'
expect 1 "a ~ path"                                 "an absolute or ~ path"
fresh
printf '\n<!-- commands:start -->\n- `git status --short`\n<!-- commands:end -->\n' >>"$root/plugins/autopilot/agents/implementer-light.md"
expect 1 "an ALSO_FOR follower with its own list: stale" "ALSO_FOR names implementer-light for implementer, and implementer-light has a command list of its own"
listed picker '- `git show HEAD:BACKLOG.md | grep 0-25`'
expect 1 "a pipe"                                   "a separator, pipe, redirect or substitution outside quotes"
listed implementer '- `./mvnw test -pl shared > .ai/runs/out.log`'
expect 1 "a redirect"                               "a separator, pipe, redirect or substitution outside quotes"
listed implementer '- `ls incident-service/*.md`'
expect 1 "an unquoted glob"                         "an unquoted glob"
listed shipper '- `git add ../outside.txt`'
expect 1 "a path through .."                        "a path through .."
listed implementer '- `cat BACKLOG.md`'
expect 1 "no allow rule (cat)"                      "no allow rule of the two settings files matches it"
listed implementer '- `sed -i s/x/y/ BACKLOG.md`'
expect 1 "no allow rule (sed)"                      "no allow rule of the two settings files matches it"
listed shipper '- `git push -u origin main`'
expect 1 "a deny rule"                              "the deny rule Bash(git push -u origin main*) matches it"
listed shipper '- `git push -u origin fix/0-26-another-item`'
expect 1 "a session hook: another branch than the lock's" "refused by guard-git-push.sh" shipper
listed implementer '- `./mvnw test -pl shared -DskipTests`'
expect 1 "a session hook: skipped verification"     "BLOCKED by guard-maven.sh" implementer
listed defect-seeder '- `git commit -m "x"`'
expect 1 "the agent's guard: the seeder commits" "refused by readonly-bash.sh" defect-seeder
listed implementer '- `cat BACKLOG.md`'
expect 1 "implementer-light is checked with implementer's list" "(implementer-light): cat BACKLOG.md"
listed picker 'git status'
expect 1 "a list line that is not - \`command\`"     "is not \"- \`<command>\`\""
fresh
ruby -e 'f = ARGV[0]; s = File.read(f, encoding: "UTF-8"); s.sub!(/<!-- commands:start -->.*?<!-- commands:end -->\n/m, "") or abort; File.write(f, s)' \
    "$root/plugins/autopilot/agents/shipper.md"
expect 1 "an agent with Bash without a list"        "the definition of shipper runs Bash and has no command list"
fresh
printf -- '---\nname: new-agent\ndescription: x\ntools: Read, Bash\n---\n\nNew.\n' >"$root/plugins/autopilot/agents/new-agent.md"
expect 1 "a new agent with Bash and no list"        "the definition of new-agent runs Bash and has no command list"
fresh
printf -- '---\nname: new-agent\ndescription: x\n---\n\nEvery tool.\n' >"$root/plugins/autopilot/agents/new-agent.md"
expect 1 "a new agent with no tools: line holds Bash" "the definition of new-agent runs Bash"
fresh
printf -- '---\nname: new-agent\ndescription: x\ntools: Read, Write\n---\n\nNo Bash.\n' >"$root/plugins/autopilot/agents/new-agent.md"
expect 0 "a new agent without Bash needs no list"
fresh
printf '\n<!-- commands:start -->\n- `git status --short`\n<!-- commands:end -->\n' >>"$root/plugins/autopilot/agents/review-general.md"
expect 1 "an exempt agent with a list: stale"       "EXEMPT names review-general, which has a command list"
fresh
rm "$root/plugins/autopilot/agents/factory-ops.md"
expect 1 "an exemption for no agent: stale"         "EXEMPT names factory-ops, which is no agent with Bash"
fresh
jq '.permissions.deny += ["Bash(git status --short)"]' "$SRC/.claude/settings.json" >"$root/.claude/settings.json"
expect 1 "a deny rule of settings.json alone"        "the deny rule Bash(git status --short) matches it"
fresh
HJ_FILE="$root/plugins/autopilot/hooks/hooks.json" ruby -e '
  f = ENV.fetch("HJ_FILE"); s = File.read(f, encoding: "UTF-8")
  s.sub!("foreground-bash.sh --agent autopilot:implementer,autopilot:implementer-light", "readonly-bash.sh --agent autopilot:implementer,autopilot:implementer-light") or abort "no hook in #{f}"
  File.write(f, s)'
expect 1 "implementer-light is checked with the guard keyed on it" "(implementer-light): ./mvnw -q test" implementer
fresh
HJ_FILE="$root/plugins/autopilot/hooks/hooks.json" ruby -e '
  f = ENV.fetch("HJ_FILE"); s = File.read(f, encoding: "UTF-8")
  s.sub!("foreground-bash.sh --agent autopilot:implementer,autopilot:implementer-light", "readonly-bash.sh --agent autopilot:implementer,autopilot:implementer-light") or abort "no hook in #{f}"
  File.write(f, s)'
expect 1 "--hooks-for a follower alone runs its hooks" "(implementer-light): ./mvnw -q test" implementer-light
fresh
ruby -e 'f = ARGV[0]; s = File.read(f, encoding: "UTF-8"); s.sub!(/(<!-- commands:start -->\n).*?(<!-- commands:end -->)/m, "\\1\\2") or abort; File.write(f, s)' \
    "$root/plugins/autopilot/agents/picker.md"
expect 1 "an empty list"                            "the command list names no command"

# Rule 4 (backlog #0-235): an allow rule that lets a program remove or move a path it does not name.
# allowing <settings file> <rule> — a fresh copy whose <settings file> also allows <rule>.
allowing() {
    fresh
    jq --arg r "$2" '.permissions.allow = ((.permissions.allow // []) + [$r])' "$SRC/.claude/$1" >"$root/.claude/$1"
}
allowing settings.autopilot.json 'Bash(rm *)'
expect 1 "an allow rule for rm"                     "the allow rule Bash(rm *): it runs rm, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(find .ai/runs *)'
expect 1 "an allow rule for find"                   "it runs find .ai/runs, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(python3 *)'
expect 1 "an allow rule for an interpreter"         "it runs python3, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(git clean -fdx)'
expect 1 "git clean (removes ignored files)"        "it runs git clean -fdx, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(git *)'
expect 1 "any git subcommand"                       "the allow rule Bash(git *): it runs git, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(env rm -rf .ai/runs)'
expect 1 "a wrapper (env)"                          "it runs env rm -rf .ai/runs, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(*)'
expect 1 "every command (Bash(*))"                  "it runs any program"
allowing settings.autopilot.json 'Bash'
expect 1 "every command (a bare Bash)"              "the allow rule Bash: it allows every Bash command"
allowing settings.autopilot.json 'Bash(rm:*)'
expect 1 "a prefix rule (rm:*)"                     "the allow rule Bash(rm:*): it runs rm"
allowing settings.json 'Bash(rm *)'
expect 1 "an allow rule of settings.json alone"     ".claude/settings.json: the allow rule Bash(rm *)"
allowing settings.autopilot.json 'Bash(git status *)'
expect 0 "an allow rule with a safe prefix passes"
# Review round 1 of #0-235: a prefix is as narrow as the rules it was judged on, and a rule's own text carries no
# shell operator.
allowing settings.autopilot.json 'Bash(gh pr checkout *)'
expect 1 "a gh subcommand nobody judged (checkout)" "it runs gh pr checkout, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(git fetch *)'
expect 1 "a wider fetch than the one judged"        "the allow rule Bash(git fetch *): it runs git fetch, which is not in SAFE_PREFIXES"
# Backlog #0-391: the session's hooks are files of the working tree, so a switch other than to main, or a new branch
# from any start point, could check out an older commit's plugins/: no allow rule holds one, and a wider rule fails.
allowing settings.autopilot.json 'Bash(git switch *)'
expect 1 "any git switch (an older commit's plugins/)" "the allow rule Bash(git switch *): it runs git switch, which is not in SAFE_PREFIXES"
allowing settings.autopilot.json 'Bash(git checkout -b *)'
expect 1 "git checkout -b (from any start point)"   "the allow rule Bash(git checkout -b *): it runs git checkout -b, which is not in SAFE_PREFIXES"
for form in 'git switch -c x HEAD~1' 'git switch -c x' 'git switch --detach HEAD~1' 'git switch --orphan x' \
            'git switch fix/0-1-older' 'git switch main --orphan x' 'git checkout -b x HEAD~1' 'git checkout --orphan x'; do
    listed shipper "- \`$form\`"
    expect 1 "the shipper's $form (no allow rule)"   "no allow rule of the two settings files matches it"
done
allowing settings.autopilot.json 'Bash(git status && rm -rf .ai/runs)'
expect 1 "a shell operator in the rule"             'its text holds a shell operator ("&")'
allowing settings.autopilot.json 'Bash(git status $(rm -rf x))'
expect 1 "a substitution in the rule"               'its text holds a shell operator ("$(")'
allowing settings.autopilot.json "$(printf 'Bash(git status\nrm -rf .ai/runs)')"
expect 1 "a newline in the rule"                    'its text holds a shell operator ("\n")'
# Rule 5 (backlog #0-396 AC13): an allow rule that would run a commit guard-commit.sh does not see. Rule 4 refuses most
# of these too, for removal; each case reads rule 5's own words, so it fails without rule 5.
allowing settings.autopilot.json 'Bash(env *)'
expect 1 "a wrapper (env)"                          "the allow rule Bash(env *): it runs env, which runs another command"
allowing settings.autopilot.json 'Bash(/bin/sh *)'
expect 1 "a shell by its path"                      "the allow rule Bash(/bin/sh *): it runs sh, which runs another command"
allowing settings.autopilot.json 'Bash(timeout 60 *)'
expect 1 "a wrapper with an argument"               "it runs timeout, which runs another command"
allowing settings.autopilot.json 'Bash(git *)'
expect 1 "any git (rule 5)"                         "the allow rule Bash(git *): it runs git with any subcommand or option"
allowing settings.autopilot.json 'Bash(git:*)'
expect 1 "any git, as a prefix rule"                "the allow rule Bash(git:*): it runs git with any subcommand or option"
allowing settings.autopilot.json 'Bash(git -c x=y commit *)'
expect 1 "an option before git's subcommand"        "it runs git -c, git's option before its subcommand"
allowing settings.autopilot.json 'Bash(*)'
expect 1 "any program (rule 5)"                     "the allow rule Bash(*): its program is the pattern *, which may name a wrapper or git"
allowing settings.autopilot.json 'Bash(A=1 git commit *)'
expect 1 "an assignment before the program"         "the allow rule Bash(A=1 git commit *): it starts with A=1, an assignment before the program"
# A pattern for the program: only the factory's scripts' passes (case 1), since `*` matches `../` and only
# factory-ops-bash.sh refuses it there (review round 3 of factory#63).
for r in 'Bash(/usr/bin/*)' 'Bash(g*)' 'Bash(./*)' 'Bash(.//*)' 'Bash(src/*)' 'Bash(plugins/autopilot/*)' 'Bash(../bin/*)' 'Bash(~/bin/*)' 'Bash(plugins/../../*)'; do
    allowing settings.autopilot.json "$r"
    expect 1 "a program pattern not the scripts': $r" "the allow rule $r: its program is the pattern"
done
# Rule 3 judges a listed commit with a body as a code commit, a path of code staged (backlog #0-396, review round 1 of
# factory#63): an example that lost its Why: would pass as a technical commit, and the hook would refuse every run's.
fresh
ruby -e 'f = ARGV[0]; s = File.read(f, encoding: "UTF-8"); s.sub!(/ -m "Why: [^"]*"/, "") or abort; File.write(f, s)' \
    "$root/plugins/autopilot/agents/implementer.md"
expect 1 "a code commit's example without Why:"     "refused by guard-commit.sh (exit 2): BLOCKED by guard-commit.sh: the message does not keep the format of plugins/autopilot/rules/commit-format.md: no Why: line" implementer
# A git subcommand nobody judged for a hidden commit (rule 4 refuses these too, for removal: each case reads rule 5's words).
allowing settings.autopilot.json 'Bash(git rebase *)'
expect 1 "git rebase (-x runs any command)"         "it runs git rebase, which is not in GIT_NO_HIDDEN_COMMIT"
allowing settings.autopilot.json 'Bash(git submodule foreach *)'
expect 1 "git submodule foreach"                    "it runs git submodule, which is not in GIT_NO_HIDDEN_COMMIT"
fresh
# git's add, rm and mv are SAFE_PREFIXES since backlog #0-236 (the run's state left the working tree); the git
# exemption left is the shipper's one switch.
jq '.permissions.allow -= ["Bash(git switch main)"]' "$SRC/.claude/settings.autopilot.json" >"$root/.claude/settings.autopilot.json"
expect 1 "a git exemption no longer allowed: stale" "EXEMPT_RULES names Bash(git switch main), which no allow rule holds"
fresh
jq '.permissions.allow -= ["Bash(./mvnw *)"]' "$SRC/.claude/settings.autopilot.json" >"$root/.claude/settings.autopilot.json"
expect 1 "an exempt rule no longer allowed: stale"  "EXEMPT_RULES names Bash(./mvnw *), which no allow rule holds"
fresh
ruby -e 'f = ARGV[0]; s = File.read(f, encoding: "UTF-8"); s.sub!(/\A---\n/, "---\nallowed-tools: Read Bash(rm -rf *)\n") or abort; File.write(f, s)' \
    "$root/plugins/autopilot/skills/ship-record/SKILL.md"
expect 1 "a preloaded skill's allowed-tools"        "ship-record/SKILL.md (allowed-tools, preloaded by shipper): the allow rule Bash(rm -rf *)"
# The product's own skill, written here: the made-up product has none, and the case changed a file that was not there.
fresh; mkdir -p "$root/.claude/skills/ship"
printf -- '---\nname: ship\ndescription: the product owner'"'"'s\nallowed-tools: Bash(rm -rf *)\n---\n\nBody.\n' >"$root/.claude/skills/ship/SKILL.md"
expect 0 "a skill no autopilot agent preloads is not read"
fresh
ruby -e 'f = ARGV[0]; s = File.read(f, encoding: "UTF-8"); s.sub!(/\A---\n/, "---\nallowed-tools:\n  - Read\n  - Bash(find .ai/runs -delete)\n") or abort; File.write(f, s)' \
    "$root/plugins/autopilot/skills/ship-record/SKILL.md"
expect 1 "a preloaded skill's allowed-tools as a YAML list" "the allow rule Bash(find .ai/runs -delete)"
fresh
AGENT_FILE="$root/plugins/autopilot/agents/shipper.md" ruby -e '
  f = ENV.fetch("AGENT_FILE"); s = File.read(f, encoding: "UTF-8")
  s.sub!("  - ship-record\n", "  - ship-record\n  - no-such-skill\n") or abort "no skills in #{f}"
  File.write(f, s)'
expect 1 "a preloaded skill that does not exist"    "shipper preloads the skill no-such-skill"

# The product's own values (the review of factory PR #42): its base branch, and a secret scan outside .github/.
develop() {
    fresh
    jq '.baseBranch = "develop"' "$SRC/.factory/autopilot.json" >"$root/.factory/autopilot.json"
    sed 's/Bash(git switch main)/Bash(git switch develop)/; s/Bash(git fetch origin main)/Bash(git fetch origin develop)/' \
        "$SRC/.claude/settings.autopilot.json" >"$root/.claude/settings.autopilot.json"
}
develop; sed 's/git switch main/git switch develop/' "$SRC/plugins/autopilot/agents/shipper.md" >"$root/plugins/autopilot/agents/shipper.md"
expect 0 "another base branch: the generated rules that name it pass"
develop
expect 1 "another base branch, a definition that still says main" "shipper.md (shipper): git switch main: no allow rule"
fresh; jq '.baseBranch = "develop"' "$SRC/.factory/autopilot.json" >"$root/.factory/autopilot.json"
expect 1 "a switch to a branch that is not the base" "the allow rule Bash(git switch main): it runs git switch main"
fresh; jq 'del(.baseBranch)' "$SRC/.factory/autopilot.json" >"$root/.factory/autopilot.json"
expect 1 "a configuration without a base branch" "names no baseBranch"
fresh; rm "$root/.factory/autopilot.json"
expect 1 "no configuration" "cannot read .factory/autopilot.json"
fresh; jq '.secretScan.command = "tools/scan.sh"' "$SRC/.factory/autopilot.json" >"$root/.factory/autopilot.json"
expect 0 "a secret scan outside .github/: the push is checked, no exception" "Hooks run for shipper only" shipper

# --hooks-for (backlog #0-338): the filter narrows rule 3 only, a name with no list fails, and the summary says it.
fresh
expect 0 "--hooks-for picker: the summary names it"  "Hooks run for picker only (--hooks-for)" picker
fresh
expect 0 "--hooks-for none: the summary names it"    "Hooks run for no agent (--hooks-for none)" none
fresh
expect 1 "--hooks-for an agent with no list fails"   "--hooks-for names review-general, which has no command list" review-general
fresh
expect 1 "--hooks-for an unknown agent fails"        "--hooks-for names nobody, which has no command list" nobody
listed shipper '- `git push -u origin fix/0-26-another-item`'
expect 0 "--hooks-for leaves out a hook's refusal of another agent" "Hooks run for picker only" picker
listed implementer '- `cat BACKLOG.md`'
expect 1 "--hooks-for none still runs the allow rules on every form" "no allow rule of the two settings files matches it" none

# Its arguments (review round 1 of #0-338): a flag without a value, a value that is a flag, an argument too many.
for args in "--hooks-for" "--hooks-for --hooks-for" "--hooks-for picker extra" "--hooks-for ,"; do
    rc=0
    # shellcheck disable=SC2086 # the words of $args are the arguments, split on purpose
    out=$(ruby "$CHECK" "$SRC" $args 2>&1) || rc=$?
    if [ "$rc" -ne 0 ] && grep -qE 'needs <agent>|unknown arguments|names no agent' <<<"$out"; then echo "  ok: refused: $args"
    else echo "::error::refused: $args: exit $rc ($out)"; failures=$((failures+1)); fi
done

report
if [ "$failures" -gt 0 ]; then echo "$failures agent command check test(s) failed."; exit 1; fi
echo "All agent command check tests passed."
