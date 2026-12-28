#!/usr/bin/env bash
# ============================================================
# Tests check-hook-entries.rb (backlog #0-162 PR 2; since #0-346 the plugin's hooks.json): it passes on
# the plugin's own files in a made-up product (tests/_product.sh, #0-393), and fails, with the message the case names, when an entry of
# plugins/autopilot/hooks/hooks.json loses `onFailure: "block"` (or has another value), runs in the background, is not
# a command hook, runs something other than an executable hook of the plugin with plain arguments, or a hook without a
# row in the fail-closed table of test-hooks.sh; when a settings file carries hooks or disableAllHooks, does not
# register the marketplace, does not enable the plugin, or the autopilot's lacks FACTORY_SESSION; when an agent, a
# skill or a command declares hooks in its frontmatter; when a required guard is gone or narrowed; when an agent with
# Bash or a file tool has no guard keyed on it, an --agent names no agent, an exception is stale or two definitions
# share a name; when an agent other than the verifier has WebFetch, any WebSearch, the verifier more than its two tools,
# or a definition's tools cannot be read (#0-390); when a skill or a command pre-approves WebFetch (#0-397); and when a file does not parse or repeats a key. Each case runs on a
# copy of .claude/ and plugins/ with one change. Needs ruby (with Psych, as on GitHub's runners) and jq.
# Run: plugins/autopilot/checks/test-hook-entries.sh   (checks/run.sh runs it in profitbuild/factory's CI)
# ============================================================
# The cases write YAML and commands as literal text: `$` in single quotes is meant.
# shellcheck disable=SC2016
set -uo pipefail

CHECK=${CHECK:-$(cd "$(dirname "$0")" && pwd)/check-hook-entries.rb}
# shellcheck source=../tests/_product.sh
. "$(dirname "$0")/../tests/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SRC="$WORK/product"; make_product "$SRC" || exit 1
failures=0
n=0
root=""

# fresh — a copy of the product's .claude/ and the plugin's manifests, agents and hooks (modes kept) in a new case root.
fresh() {
    n=$((n+1)); root="$WORK/case$n"
    mkdir -p "$root/plugins/autopilot" && cp -Rp "$SRC/.claude" "$root/"
    cp -Rp "$SRC/plugins/.claude-plugin" "$root/plugins/" && cp -Rp "$SRC/plugins/autopilot/hooks" "$root/plugins/autopilot/"
    cp -Rp "$SRC/plugins/autopilot/.claude-plugin" "$root/plugins/autopilot/" && cp -Rp "$SRC/plugins/autopilot/profiles" "$root/plugins/autopilot/"
    cp -Rp "$SRC/plugins/autopilot/agents" "$root/plugins/autopilot/"
    cp -Rp "$SRC/plugins/autopilot/skills" "$SRC/plugins/autopilot/workflows" "$root/plugins/autopilot/"  # step 4b.2
    mkdir -p "$root/.claude/agents"
    rm -f "$root/.claude/settings.local.json"
}
# expect <0|1> <name> [<text the output must contain>] — runs the check on $root, in the C locale (Ruby then reads
# US-ASCII unless told otherwise, as in a bare container: test-hooks.sh holds non-ASCII text).
expect() {
    local want=$1 name=$2 text=${3:-} out rc
    out=$(LC_ALL=C LANG=C ruby "$CHECK" "$root" 2>&1); rc=$?
    if [ "$rc" -ne "$want" ]; then
        echo "::error::$name: expected exit $want, got $rc"; printf '%s\n' "$out" | sed 's/^/    /'; failures=$((failures+1))
    elif [ -n "$text" ] && ! grep -qF -- "$text" <<<"$out"; then
        echo "::error::$name: the output does not say \"$text\""; printf '%s\n' "$out" | sed 's/^/    /'; failures=$((failures+1))
    else echo "  ok: $name"; fi
}
# jqi <file under the case root> <jq filter> — changes a JSON file of the case in place.
jqi() { jq "$2" "$root/$1" > "$root/$1.tmp" && mv "$root/$1.tmp" "$root/$1"; }
HJ=plugins/autopilot/hooks/hooks.json
# hj_cmd <command end> <jq update of .command> — changes the hooks.json entry whose command ends with the text.
hj_cmd() { jqi "$HJ" "(.hooks.PreToolUse[].hooks[] | select(.command | endswith(\"$1\")) | .command) |= $2"; }
# hj_drop <command end> — removes the hooks.json entry whose command ends with the text.
hj_drop() { jqi "$HJ" "del(.hooks.PreToolUse[].hooks[] | select(.command | endswith(\"$1\")))"; }
# agent_tools <name> <tools line or -> [<more frontmatter>] — an agent definition of the case, the plugin's
# (autopilot:<name>, backlog #0-347); project_agent the same in .claude/agents/, a product's own (its bare name).
AG=plugins/autopilot/agents
agent_tools() { agent_in "$AG" "$@"; }
project_agent() { agent_in .claude/agents "$@"; }
agent_in() {
    local dir=$1 tools=""; shift
    [ "$2" = - ] || tools="tools: $2"$'\n'
    printf -- '---\nname: %s\ndescription: a test agent\n%s%s\n---\n\nBody.\n' "$1" "$tools" "${3:-}" > "$root/$dir/$1.md"
}
# key_agent <hook and its option, as in hooks.json> <agent> — adds the agent to that entry's --agent list.
key_agent() { jqi "$HJ" "(.hooks.PreToolUse[].hooks[] | select(.command | contains(\"$1\")) | .command) |= sub(\"--agent \"; \"--agent $2,\")"; }

# A case whose setup fails would run the check on an unchanged copy, and one that expects exit 0 would pass testing nothing:
# so a command that fails between the cases fails this file (the independent review of incident-platform #0-393 step 2).
trap 'echo "::error::line $LINENO: the setup of a case failed"; failures=$((failures+1))' ERR

echo "the plugin's own entries"
# The whole product, not fresh's copy of the parts the cases change: a directory of the plugin nobody named is found here.
root=$SRC; expect 0 "every entry of the plugin blocks" "block when their hook fails"

echo "the plugin's hooks.json"
fresh; jqi "$HJ" 'del(.hooks.PreToolUse[0].hooks[0].onFailure)'
expect 1 "an entry without onFailure" 'hooks.json: hooks.PreToolUse[0].hooks[0] has no "onFailure": "block"'
fresh; jqi "$HJ" '.hooks.PreToolUse[0].hooks[1].onFailure = "warn"'
expect 1 "onFailure other than block" 'hooks.PreToolUse[0].hooks[1] has no "onFailure": "block" ("warn")'
fresh; jqi "$HJ" 'del(.hooks.PreToolUse[0].hooks[0].timeout)'
expect 1 "an entry without a timeout" 'hooks.PreToolUse[0].hooks[0] has no "timeout" of 1 to 120 seconds (nil)'
fresh; jqi "$HJ" '.hooks.PreToolUse[0].hooks[0].timeout = 600'
expect 1 "a timeout above the bound" 'has no "timeout" of 1 to 120 seconds (600)'
fresh; jqi "$HJ" '.hooks.PreToolUse[0].hooks[0].timeout = "30"'
expect 1 "a timeout that is no number" 'has no "timeout" of 1 to 120 seconds ("30")'
fresh; jqi "$HJ" '.hooks.PreToolUse[0].hooks[0].async = true'
expect 1 "an entry in the background" 'sets async'
fresh; jqi "$HJ" '.hooks.PreToolUse[0].hooks[0].type = "prompt"'
expect 1 "a prompt hook" 'is a "prompt" hook'
fresh; hj_cmd "guard-commit.sh" 'sub("^\"\\$\\{CLAUDE_PLUGIN_ROOT\\}\"/hooks"; "\"$CLAUDE_PROJECT_DIR\"/plugins/autopilot/hooks")'
expect 1 "a hook named by the project's path, not the plugin's" 'is not "${CLAUDE_PLUGIN_ROOT}"/hooks/<name>.sh with plain arguments'
fresh; hj_cmd "guard-commit.sh" '. + " || true"'
expect 1 "shell syntax after a hook" 'with plain arguments'
fresh; hj_cmd "--agent autopilot:architect --architect" 'sub("architect --architect"; "architect;true --architect")'
expect 1 "a ; in an --agent list (commas are allowed, shell syntax is not)" 'with plain arguments'
fresh; hj_cmd "guard-commit.sh" 'sub("guard-commit"; "guard-nothing")'
expect 1 "a hook that does not exist" 'plugins/autopilot/hooks/guard-nothing.sh does not exist'
fresh; chmod -x "$root/plugins/autopilot/hooks/guard-git-push.sh"
expect 1 "a hook that is not executable" 'guard-git-push.sh is not executable'
fresh; cp -p "$root/plugins/autopilot/hooks/guard-commit.sh" "$root/plugins/autopilot/hooks/new-guard.sh"
jqi "$HJ" '.hooks.PreToolUse[0].hooks += [{type: "command", command: "\"${CLAUDE_PLUGIN_ROOT}\"/hooks/new-guard.sh", onFailure: "block", timeout: 30}]'
expect 1 "a hook without a row in FAILS_CLOSED" 'new-guard.sh has no row in FAILS_CLOSED'
# Kept from before #0-346 for what the check still does (review round 1, GEN-08): arguments, shapes, other events.
fresh; hj_cmd "--agent autopilot:architect --architect" 'sub("architect --architect"; "architect|true --architect")'
expect 1 "a | in an --agent list" 'with plain arguments'
fresh; hj_cmd "--agent autopilot:planner .ai/plan/ BACKLOG.md" 'sub(" .ai/plan/ "; " .ai/* ")'
expect 1 "an unquoted * in an argument (the shell would expand it)" 'with plain arguments'
fresh; hj_cmd "--agent autopilot:planner .ai/plan/ BACKLOG.md" 'sub(" .ai/plan/ "; " '"'"'.ai/plan/ ")'
expect 1 "an argument with an unbalanced quote" 'with plain arguments'
fresh; hj_cmd "--agent autopilot:planner .ai/plan/ BACKLOG.md" 'sub(" .ai/plan/ "; " '"'"'.ai/*'"'"' ")'
expect 0 "a * inside single quotes is a plain argument"
fresh; jqi "$HJ" '.hooks = []'
expect 1 "hooks that are not a map of events" '`hooks` is not a map of events'
fresh; jqi "$HJ" '.hooks.PostToolUse = [{matcher: "Bash", hooks: [{type: "command", command: "\"${CLAUDE_PLUGIN_ROOT}\"/hooks/guard-commit.sh"}]}]'
expect 1 "an entry of another event is checked too" 'hooks.json: hooks.PostToolUse[0].hooks[0] has no "onFailure": "block"'
fresh; ruby -rjson -e 'f = ARGV[0]; h = JSON.parse(File.read(f)); puts JSON.generate(h)' "$root/$HJ" > "$root/$HJ.tmp" && mv "$root/$HJ.tmp" "$root/$HJ"
expect 0 "hooks.json on one line (flow style) that is right passes"
fresh; printf '{"hooks": {"PreToolUse": [], "PreToolUse": []}}\n' > "$root/$HJ"
expect 1 "hooks.json repeating a key" 'plugins/autopilot/hooks/hooks.json repeats the key(s) hooks.PreToolUse'
fresh; printf '{"hooks": ' > "$root/$HJ"
expect 1 "hooks.json that does not parse" 'cannot read plugins/autopilot/hooks/hooks.json'

echo "the settings files"
fresh; printf '{"permissions": ' > "$root/.claude/settings.json"
expect 1 "settings.json that does not parse" 'cannot read .claude/settings.json'
fresh; printf '{"env": {}, "env": {}}\n' > "$root/.claude/settings.autopilot.json"
expect 1 "settings.autopilot.json repeating a key" '.claude/settings.autopilot.json repeats the key(s) env'
fresh; jqi .claude/settings.json '.disableAllHooks = true'
expect 1 "settings.json: disableAllHooks" 'sets disableAllHooks'
fresh; jqi .claude/settings.json '.hooks = {PreToolUse: []}'
expect 1 "settings.json: a hooks block (a hook outside the plugin)" '.claude/settings.json carries hooks'
fresh; jqi .claude/settings.autopilot.json '.hooks = {PreToolUse: []}'
expect 1 "settings.autopilot.json: a hooks block" '.claude/settings.autopilot.json carries hooks'
fresh; jqi .claude/settings.json 'del(.extraKnownMarketplaces)'
expect 1 "settings.json: the marketplace not registered" '.claude/settings.json does not register the marketplace test-product'
fresh; jqi .claude/settings.autopilot.json '.extraKnownMarketplaces["test-product"].source.path = "./other"'
expect 1 "settings.autopilot.json: the marketplace at another path" '.claude/settings.autopilot.json does not register the marketplace'
fresh; jqi .claude/settings.json '.enabledPlugins["autopilot@test-product"] = false'
expect 1 "settings.json: the plugin not enabled" 'does not enable autopilot@test-product'
fresh; jqi .claude/settings.autopilot.json 'del(.env.FACTORY_SESSION)'
expect 1 "settings.autopilot.json: no FACTORY_SESSION" 'does not set env.FACTORY_SESSION=autopilot'
fresh; jqi plugins/.claude-plugin/marketplace.json '.name = "local"'
expect 1 "the marketplace renamed, the settings not" '.claude/settings.json does not register the marketplace local as'
fresh; jqi plugins/.claude-plugin/marketplace.json '.name = "local"'
jqi .claude/settings.json '.extraKnownMarketplaces.local = .extraKnownMarketplaces["test-product"] | .enabledPlugins["autopilot@local"] = true'
expect 1 "the marketplace renamed, the autopilot's settings not" '.claude/settings.autopilot.json does not register the marketplace local as'
jqi .claude/settings.autopilot.json '.extraKnownMarketplaces.local = .extraKnownMarketplaces["test-product"]'
expect 0 "the marketplace renamed in all three (#0-393: its name is the product's, no constant of the check)"
jqi .claude/settings.json 'del(.enabledPlugins["autopilot@local"])'
expect 1 "the plugin enabled under the old name alone" 'does not enable autopilot@local'
for name in '""' null '"My Product"' '"a/b"' '["test-product"]'; do
    fresh; jqi plugins/.claude-plugin/marketplace.json ".name = $name"
    expect 1 "a marketplace named $name" 'names the marketplace'
done
fresh; rm "$root/plugins/.claude-plugin/marketplace.json"
expect 1 "no marketplace manifest" 'cannot read plugins/.claude-plugin/marketplace.json'
fresh; jqi plugins/.claude-plugin/marketplace.json '.plugins[0].hooks = {PreToolUse: []}'
expect 1 "the marketplace entry carrying inline hooks (review round 1, sec-3a71)" 'listing only autopilot at ./autopilot'
fresh; jqi plugins/.claude-plugin/marketplace.json '.plugins += [{name: "autopilot", source: "./elsewhere"}]'
expect 1 "a second autopilot entry with another source" 'listing only autopilot at ./autopilot'
fresh; jqi plugins/.claude-plugin/marketplace.json '.plugins[0].source = "./other"'
expect 1 "the autopilot entry with another source" 'listing only autopilot at ./autopilot'
echo "the plugin's manifest and root load nothing but hooks.json (review round 1 of #0-346, FAC-A04)"
for field in hooks mcpServers agents commands; do
    fresh; jqi plugins/autopilot/.claude-plugin/plugin.json ".$field = \"./x\""
    expect 1 "plugin.json declaring $field" "plugin.json has $field: only name, version, description"
done
fresh; jqi plugins/autopilot/.claude-plugin/plugin.json '.name = "other"'
expect 1 "plugin.json naming another plugin" 'is not the plugin autopilot'
# skills/ and workflows/ are the plugin's own since backlog #0-347 (step 4b.2), so no longer in this list.
for entry in commands output-styles .mcp.json .lsp.json settings.json; do
    fresh; mkdir -p "$root/plugins/autopilot/$entry"
    expect 1 "a $entry at the plugin's root" "plugins/autopilot/ holds $entry"
done
# rules/ holds the core rules since backlog #0-348 step 4c.2: a directory Claude Code does not load (review round 1).
fresh; mkdir -p "$root/plugins/autopilot/rules/review" && echo '# Common' > "$root/plugins/autopilot/rules/review/_common.md"
expect 0 "the core rules' rules/ at the plugin's root passes (#0-348 step 4c.2)"
# bin/ (the settings generator) and settings/ (the settings' core) since #0-349 step 5a; a settings.json at the root
# stays refused above.
fresh; mkdir -p "$root/plugins/autopilot/bin" "$root/plugins/autopilot/settings"
touch "$root/plugins/autopilot/bin/autopilot-settings" && echo '{}' > "$root/plugins/autopilot/settings/core.json"
expect 0 "bin/ and settings/ at the plugin's root pass (#0-349 step 5a)"
fresh; echo '# The autopilot plugin' > "$root/plugins/autopilot/README.md"
expect 0 "the plugin's README.md at its root passes (#0-349 step 5b)"
fresh; touch "$root/plugins/autopilot/.DS_Store" "$root/plugins/autopilot/.claude-plugin/.DS_Store"
expect 0 "Finder's .DS_Store in the plugin's root and manifest directory passes (review round 2)"
fresh; echo '{}' > "$root/plugins/autopilot/.claude-plugin/hooks.json"
expect 1 "a second file beside plugin.json" 'plugins/autopilot/.claude-plugin/ holds hooks.json: '
fresh; rm -rf "$root/plugins/autopilot/.claude-plugin"
expect 1 "no plugin manifest" 'cannot read plugins/autopilot/.claude-plugin/plugin.json'

echo "no frontmatter declares hooks (one layer, ADR-0041 amended by #0-346)"
fresh; agent_tools probe Read $'hooks:\n  PreToolUse:\n    - matcher: "Read"\n      hooks:\n        - type: command\n          command: "x"'
expect 1 "an agent with frontmatter hooks" 'plugins/autopilot/agents/probe.md: declares hooks in its frontmatter'
fresh; mkdir -p "$root/.claude/skills/deep/inner"
printf -- '---\nname: inner\nhooks:\n  PreToolUse: []\n---\n\nBody.\n' > "$root/.claude/skills/deep/inner/SKILL.md"
expect 1 "a skill in a subdirectory with frontmatter hooks" 'skills/deep/inner/SKILL.md: declares hooks in its frontmatter'
# Backlog #0-347 (step 4b.2): the plugin's skills are read as the product's are.
fresh; printf -- '---\nname: review\nhooks:\n  PreToolUse: []\n---\n\nBody.\n' > "$root/plugins/autopilot/skills/review/SKILL.md"
expect 1 "a plugin skill with frontmatter hooks" 'plugins/autopilot/skills/review/SKILL.md: declares hooks in its frontmatter'
fresh; rm -rf "$root/plugins/autopilot/skills"
expect 1 "a plugin with no skill" 'plugins/autopilot/skills has no skill'
fresh; mkdir -p "$root/.claude/skills/open"; printf -- '---\nname: open\n' > "$root/.claude/skills/open/SKILL.md"
expect 1 "a skill whose frontmatter does not close" 'skills/open/SKILL.md: no frontmatter between two --- lines'
fresh; mkdir -p "$root/.claude/commands"; printf 'A command with no frontmatter.\n' > "$root/.claude/commands/plain.md"
expect 0 "a command with no frontmatter has no hooks"

echo "no skill or command pre-approves WebFetch (backlog #0-397 AC8)"
# skill_allows <SKILL.md or command, under the case root> <the allowed-tools lines, as written>
skill_allows() {
    mkdir -p "$root/$(dirname "$1")"
    printf -- '---\nname: probe\ndescription: names WebFetch in its text\n%s\n---\n\nUse WebFetch.\n' "$2" > "$root/$1"
}
FETCH='pre-approves WebFetch in its allowed-tools'
for f in .claude/skills/probe/SKILL.md .claude/skills/deep/inner/SKILL.md .claude/commands/probe.md plugins/autopilot/skills/probe/SKILL.md; do
    fresh; skill_allows "$f" 'allowed-tools: Read WebSearch WebFetch'; expect 1 "$f with WebFetch" "$f: $FETCH"
done
for tools in 'WebFetch' 'Read, WebFetch' 'WebFetch(domain:osv.dev)' '"Read WebFetch"' '[Read, WebFetch]' $'\n  - Read\n  - WebFetch' \
             'webfetch' $'>-\n  Read\n  WebFetch' '{a: WebFetch}' '"Web\x46etch"'; do
    fresh; skill_allows .claude/skills/probe/SKILL.md "allowed-tools: $tools"; expect 1 "allowed-tools: ${tools//$'\n'/ / }" "$FETCH"
done
fresh; skill_allows .claude/skills/probe/SKILL.md $'<<: {allowed-tools: WebFetch}'; expect 1 "WebFetch through a merge key" "$FETCH"
for tools in 'WebSearch' 'Read Bash(git status)' ''; do
    fresh; skill_allows .claude/skills/probe/SKILL.md "allowed-tools: $tools"; expect 0 "allowed-tools: ${tools:-(empty)}"
done
fresh; skill_allows .claude/skills/probe/SKILL.md 'argument-hint: WebFetch'; expect 0 "WebFetch outside allowed-tools"
# What the YAML parser stops at, or never starts on, Claude Code may read on (the review of #0-397).
INSIDE='probe/SKILL.md: holds --- or a ... line inside its frontmatter'
fresh; skill_allows .claude/skills/probe/SKILL.md $'...\nallowed-tools: WebFetch'; expect 1 "a skill's allowed-tools after a ... line" "$INSIDE"
fresh; skill_allows .claude/skills/probe/SKILL.md $'argument-hint: a --- b\nallowed-tools: Read'; expect 1 "--- inside a skill's frontmatter" "$INSIDE"
FIRST='commands/probe.md: has a frontmatter, or names allowed-tools, but its first line is not a plain ---'
for lead in $'\xEF\xBB\xBF' $'\n' ' '; do
    fresh; skill_allows .claude/commands/probe.md 'allowed-tools: WebFetch'
    { printf '%s' "$lead"; cat "$root/.claude/commands/probe.md"; } > "$root/x" && mv "$root/x" "$root/.claude/commands/probe.md"
    expect 1 "a frontmatter after $(printf '%q' "$lead")" "$FIRST"
    fresh; mkdir -p "$root/.claude/commands"; printf '%s---\nhooks:\n  PreToolUse: []\n---\n\nBody.\n' "$lead" > "$root/.claude/commands/probe.md"
    expect 1 "hooks in a frontmatter after $(printf '%q' "$lead")" "$FIRST"
done
fresh; mkdir -p "$root/.claude/commands"
for trail in $'\xC2\xA0' $'\xEF\xBB\xBF'; do
    for field in $'hooks:\n  PreToolUse: []' '{name: p, allowed-tools: WebFetch}' '"allowed\x2dtools": WebFetch'; do
        printf -- '---%s\n%s\n---\n\nBody.\n' "$trail" "$field" > "$root/.claude/commands/probe.md"
        expect 1 "a first line --- and $(printf '%q' "$trail"), then ${field//$'\n'/ / }" "$FIRST"
    done
done
printf 'Text before it.\n---\nallowed-tools: WebFetch\n---\n' > "$root/.claude/commands/probe.md"; expect 1 "allowed-tools after a line of text" "$FIRST"
printf '# Hooks\n\nhooks: what they do.\n\n---\n\nMore.\n' > "$root/.claude/commands/probe.md"; expect 0 "a command that writes about hooks, with a rule line"
for name in skill.md Skill.md; do
    for dir in .claude/skills plugins/autopilot/skills; do
        fresh; mkdir -p "$root/$dir/probe"; printf -- '---\nname: probe\nallowed-tools: WebFetch\n---\n' > "$root/$dir/probe/$name"
        expect 1 "$dir/probe/$name" "$dir/probe/$name: name it SKILL.md"
    done
done
fresh; printf -- '---\nname: open\ndescription: never closed\n' > "$root/$AG/open.md"
expect 1 "an agent whose frontmatter does not close" 'open.md: no frontmatter between two --- lines'
fresh; printf -- '---\nname: twice\nname: twice\ntools: Read\n---\n\nBody.\n' > "$root/$AG/twice.md"
expect 1 "a frontmatter repeating a key" 'twice.md: the frontmatter repeats the key(s) name'

echo "every agent's guard, keyed on it (backlog #0-186)"
fresh; agent_tools probe "Read, Bash"
expect 1 "an agent with Bash and no guard keyed on it" 'probe.md: holds Bash but hooks.json keys no Bash guard'
fresh; agent_tools probe "Read, Bash"; key_agent "readonly-bash.sh --agent autopilot:acceptance-reviewer" autopilot:probe
expect 0 "the same agent, keyed in readonly-bash.sh's list"
# Backlog #0-347: a plugin agent's guard names it autopilot:<name>, as Claude Code gives its agent_type.
fresh; agent_tools probe "Read, Bash"; key_agent "readonly-bash.sh --agent autopilot:acceptance-reviewer" probe
expect 1 "a plugin agent keyed by its bare name is unguarded" 'probe.md: holds Bash but hooks.json keys no Bash guard'
fresh; project_agent probe "Read, Bash"; key_agent "readonly-bash.sh --agent autopilot:acceptance-reviewer" probe
expect 0 "a product's own agent, keyed by its bare name"
fresh; project_agent probe "Read, Bash"
expect 1 "a product's own agent with Bash and no guard" '.claude/agents/probe.md: holds Bash but hooks.json keys no Bash guard'
fresh; rm -rf "${root:?}/${AG:?}"
expect 1 "a plugin without agents" 'plugins/autopilot/agents has no agent definition'
fresh; agent_tools probe "Read, Edit"
expect 1 "an agent with a file tool and no write-scope.sh" 'hooks.json keys no write-scope.sh on a matcher with Edit'
fresh; agent_tools probe -
expect 1 "an agent with no tools: line (every tool)" 'probe.md: declares no tools: (so holds every tool)'
fresh; key_agent "readonly-bash.sh --agent autopilot:acceptance-reviewer" ghost
expect 1 "an --agent naming no agent" '--agent names ghost, which is no agent of plugins/autopilot/agents/'
fresh; key_agent "readonly-bash.sh --agent autopilot:acceptance-reviewer" picker
expect 1 "an --agent naming the bare name of a plugin agent" '--agent names picker, which is no agent of plugins/autopilot/agents/'
fresh; sed -i.bak 's/^tools: .*/tools: Read, Grep, Glob/' "$root/$AG/shipper.md" && rm -f "$root/$AG/shipper.md.bak"
expect 1 "an exception for an agent that needs no guard any more" 'shipper.md: has its guards, so its entry in UNGUARDED (check-hook-entries.rb) is stale'
fresh; cp "$root/$AG/picker.md" "$root/$AG/picker-copy.md"
expect 1 "two definitions of one agent" 'are both the agent autopilot:picker'

echo "the required guards, one case each (backlog #0-164 AC4)"
for cmd in plugin-probe.sh guard-commit.sh guard-protected-bash.sh guard-git-push.sh guard-factory-scripts.sh \
           isolation-probe.sh guard-write-in-repo.sh; do
    fresh; hj_drop "/hooks/$cmd"
    expect 1 "hooks.json without $cmd" "does not run $cmd on "
done
for kind in Bash Edit; do
    fresh; hj_drop "/hooks/profile-hook.sh $kind"
    expect 1 "hooks.json without profile-hook.sh $kind (backlog #0-346 AC5)" "does not run profile-hook.sh $kind on "
done
fresh; hj_cmd "/hooks/profile-hook.sh Edit" 'sub(" Edit$"; " Bash")'
expect 1 "profile-hook.sh with the other kind on the Edit matcher" 'does not run profile-hook.sh Edit on '
fresh; hj_cmd "/guard-commit.sh" '. + " --lenient"'
expect 1 "a required guard with other arguments" 'does not run guard-commit.sh on Bash'
fresh; jqi "$HJ" '(.hooks.PreToolUse[] | select(.matcher | test("Edit")) | .matcher) |= "Edit|Write"'
expect 1 "a required guard moved to a narrower matcher" 'does not run guard-write-in-repo.sh on Edit|Write|MultiEdit|NotebookEdit'

echo "the profiles' hooks (backlog #0-346 AC5)"
PJ=plugins/autopilot/profiles/spring-boot/profile.json
PH=plugins/autopilot/profiles/spring-boot/hooks
fresh; jqi "$PJ" '.hooks.Bash += ["guard-nothing.sh"]'
expect 1 "a profile hook that does not exist" 'names the hook guard-nothing.sh, which is not a file of'
fresh; jqi "$PJ" '.hooks.Bash += ["../../../hooks/_lib.sh"]'
expect 1 "a profile hook outside its hooks directory" 'names the hook ../../../hooks/_lib.sh'
fresh; chmod -x "$root/$PH/guard-maven.sh"
expect 1 "a profile hook that is not executable" 'guard-maven.sh is not executable'
fresh; cp -p "$root/$PH/guard-maven.sh" "$root/$PH/guard-new.sh"; jqi "$PJ" '.hooks.Bash += ["guard-new.sh"]'
expect 1 "a profile hook without a row in PROFILE_FAILS_CLOSED" 'guard-new.sh has no row in PROFILE_FAILS_CLOSED'
fresh; cp -p "$root/$PH/guard-maven.sh" "$root/$PH/stray.sh"
expect 1 "a file in a profile's hooks that no kind names" 'stray.sh is named by no kind'
fresh; jqi "$PJ" '.hooks.Read = ["guard-maven.sh"]'
expect 1 "a kind profile-hook.sh is never run for" 'hooks is not a map of Bash or Edit'
fresh; jqi "$PJ" '.hooks.Bash = "guard-maven.sh"'
expect 1 "a kind that is not a list" 'hooks is not a map of Bash or Edit'

echo "only the verifier reaches the web (ADR-0037; check-web-access.sh's until backlog #0-390)"
ONLY='probe.md: only the verifier (autopilot:verifier) may have WebFetch'
for tools in 'Read, WebFetch' 'WebFetch , Read' 'Read, WebFetch(domain:osv.dev)' ' Read,WebFetch '; do
    fresh; project_agent probe "$tools"
    expect 1 "a product's agent with tools: ${tools//$'\n'/ / }" "$ONLY"
done
fresh; agent_tools probe "Read, WebFetch"; expect 1 "a plugin's agent with WebFetch" "$ONLY"
fresh; agent_tools probe "Read, WebSearch"; expect 1 "an agent with WebSearch" 'probe.md: no agent may have WebSearch'
fresh; agent_tools probe -; expect 1 "an agent without tools:" 'probe.md: declares no tools: as one plain line'
for tools in '[Read, WebFetch]' $'\n  - Read\n  - WebFetch' $'\n- WebFetch' '["Read, WebFetch"]' '[Read, Grep]' 'true' \
             '"Read, WebFetch"' $'Read,\n  WebFetch' $'>-\n  Read,\n  WebFetch' 'Read # WebFetch' '&a Read'; do
    fresh; project_agent probe "$tools"
    expect 1 "tools: in another form than one plain line: ${tools//$'\n'/ / }" 'probe.md: declares no tools: as one plain line'
done
# What the parser gives is not the line's text: another parser could take the other one.
fresh; project_agent probe "Read, WebFetch" '<<: {tools: Read}'
expect 1 "a merge key over tools:" 'probe.md: declares no tools: as one plain line'
fresh; project_agent probe - '<<: {tools: Read}'
expect 1 "tools: in a merge key alone" 'probe.md: declares no tools: as one plain line'
for break in $'\r' $'\xe2\x80\xa8' $'\xc2\x85'; do
    fresh; project_agent probe - "# a note${break}tools: Read"
    expect 1 "tools: after a line break of YAML 1.1 in a comment ($(printf '%s' "$break" | od -An -tx1 | tr -d ' '))" \
        'probe.md: declares no tools: as one plain line'
done
for pair in 'BASH Bash' 'Webfetch WebFetch' 'Websearch WebSearch' 'EDIT Edit' 'Notebookedit NotebookEdit'; do
    fresh; project_agent probe "Read, ${pair% *}"
    expect 1 "a tool in another case: ${pair% *}" "probe.md: names the tool ${pair% *}: write ${pair#* }"
done
fresh; touch "$root/$AG/.DS_Store"; expect 0 "Finder's .DS_Store beside the agents"
for tools in 'Read WebFetch' 'Read, webfetch' 'Read, "WebFetch"' 'mcp__x__y WebFetch' 'Bash(x) WebFetch' 'Bash(x) WebFetch(y)' \
             'Bash(x'; do
    fresh; project_agent probe "$tools"
    expect 1 "a tool it cannot read: $tools" 'probe.md: cannot read the tool'
done
fresh; project_agent probe "WebFetch$(seq -f ', Tool%g' 1 20000 | tr -d '\n' | tr '0-9' 'a-j')"
expect 1 "WebFetch first in a list longer than a pipe holds" "$ONLY"
for tools in 'Read,Grep' 'Read, mcp__docs-1__read_page' 'Read, Skill(a, b)' 'Read,, Grep'; do
    fresh; project_agent probe "$tools"; expect 0 "a list that is right: $tools"
done
fresh; mkdir -p "$root/.claude/agents/sub"; project_agent sub/probe "Read, WebFetch"
expect 1 "a product's agent in a subdirectory" '.claude/agents/sub: not a plain <name>.md'
fresh; mkdir -p "$root/$AG/sub"; agent_in "$AG/sub" probe "Read"
expect 1 "a plugin's agent in a subdirectory (Claude Code names it after it)" 'plugins/autopilot/agents/sub: not a plain <name>.md'
fresh; mkdir -p "$root/.claude/agents/.hidden"; project_agent .hidden/probe "Read, WebFetch"
expect 1 "a dot directory" '.claude/agents/.hidden: not a plain <name>.md'
fresh; project_agent .probe "Read, WebFetch"; expect 1 "a dot file" '.claude/agents/.probe.md: not a plain <name>.md'
fresh; mkdir -p "$root/elsewhere"; agent_in elsewhere probe "Read, WebFetch"
ln -s ../../elsewhere/probe.md "$root/.claude/agents/probe.md"
expect 1 "a link to a file" '.claude/agents/probe.md: not a plain <name>.md'
fresh; mkdir -p "$root/elsewhere"; agent_in elsewhere probe "Read, WebFetch"; ln -s ../../elsewhere "$root/.claude/agents/linked"
expect 1 "a link to a directory" '.claude/agents/linked: not a plain <name>.md'
fresh; printf -- '---\nname: probe\ndescription: "never closed\ntools: Read\n---\n\nBody.\n' > "$root/$AG/probe.md"
expect 1 "a frontmatter that does not parse (Claude Code drops its tools:)" 'probe.md: the frontmatter is not YAML'
fresh; printf -- 'Text.\n---\nname: probe\ndescription: d\ntools: Read\n---\n' > "$root/$AG/probe.md"
expect 1 "text before the frontmatter" 'probe.md: no frontmatter between two --- lines'
for key in '"tools": Read, WebFetch' 'tools : Read, WebFetch' $'? tools\n: Read, WebFetch'; do
    fresh; project_agent probe Read "$key"
    expect 1 "a second tools key: ${key//$'\n'/ / }" 'probe.md: the frontmatter repeats the key(s) tools'
done
fresh; printf -- '---\nname: probe\ndescription: helps --- a lot\ntools: Read\n---\n\nBody.\n' > "$root/$AG/probe.md"
expect 1 "--- inside the frontmatter" 'probe.md: holds --- or a ... line inside its frontmatter'
fresh; project_agent probe Read $'...\ntools: Read, WebFetch'
expect 1 "a second document after a ... line" 'probe.md: holds --- or a ... line inside its frontmatter'
fresh; agent_tools verifier "Read, WebFetch, Bash"
expect 1 "the verifier with Bash" 'the verifier may have only Read and WebFetch, not: Bash'
fresh; agent_tools verifier "Read, WebFetch, WebSearch"; expect 1 "the verifier with WebSearch" 'no agent may have WebSearch'
fresh; sed 's/^name: verifier$/name: checker/' "$SRC/$AG/verifier.md" > "$root/$AG/verifier.md"
expect 1 "no agent of the verifier's name" 'has no agent autopilot:verifier'
fresh; project_agent verifier "Read"
expect 1 "a product's own verifier beside the plugin's" "the verifier is the plugin's agent (autopilot:verifier), not a project's"
if [ "$failures" -gt 0 ]; then echo "$failures hook entry test(s) failed"; exit 1; fi
echo "All hook entry tests passed."
