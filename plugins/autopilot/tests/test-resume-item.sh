#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/scripts/resume-item.sh (backlog #0-215), in a temporary repository: a run resumes on the item's
# existing branch, and every refusal (a bad argument, a tree that is not a clean main at the base, a branch that does
# not exist or that no run started, one whose plugins/autopilot/scripts is not the base's, #0-253) leaves the tree on a clean main.
# Run: plugins/autopilot/tests/test-resume-item.sh   (profitbuild/factory's CI runs it through run.sh)
# ============================================================
set -uo pipefail

# shellcheck source=_product.sh
. "$(dirname "$0")/_product.sh" || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# The made-up product whose files the cases copy; the plugin in it is this one.
SRC=$WORK/test-product
make_product "$SRC" || exit 1
failures=0
ok()   { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

# gh is a stub: the branches of the open pull requests from a file, and a failure when gh-fails exists.
mkdir -p "$WORK/bin"
printf '#!/bin/sh\ncat "%s/open-prs" 2>/dev/null; [ ! -f "%s/gh-fails" ]\n' "$WORK" "$WORK" > "$WORK/bin/gh"
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"

R=$WORK/repo
git init -q -b main "$R"
cd "$R" || exit 1
git config user.email t@t && git config user.name t
mkdir -p plugins/autopilot/scripts .ai/rules .factory
for s in _common _backlog _protected _config resume-item; do cp "$SRC/plugins/autopilot/scripts/$s.sh" plugins/autopilot/scripts/; done
cp "$SRC"/.ai/rules/protected-paths.md .ai/rules/
cp "$SRC"/.factory/autopilot.json .factory/
printf '.ai/runs/\n' > .gitignore
# Touches as the items of the backlog write them (backlog #0-226). 0-33's is the kind of line PR #761's item (#0-361)
# had: prose after a top-level comma, which reads as modules no configuration knows.
cat > BACKLOG.md <<'EOF'
# Backlog

### 0-25. The queue's version is lost

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low · **Complexity:** medium
**Touches:** oncall-service (com.x.oncall, src/test), shared (the client), docs

### 0-32. No Touches

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low

### 0-33. A Touches with prose after a comma

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low
**Touches:** auth-service (src/test), the test keys, and their names

### 0-37. Not the autopilot's

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** human-only · **Risk:** low

### 0-35. Twice

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Touches:** docs

### 0-35. Twice, again

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Touches:** docs

### 0-50. A design item

**Type:** design · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low
**Touches:** docs

### 0-51. On hold

**Type:** bug · **Priority:** Medium · **Status:** On hold.
**Autopilot:** ready · **Risk:** low
**Touches:** docs

### 0-52. Waits for an open item

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low · **Depends on:** #0-25
**Touches:** docs

### 0-53. Names a protected path

**Type:** ci · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low
**Touches:** ci (`.github/workflows/ci.yml`)

### 0-54. Waits for a done item

**Type:** bug · **Priority:** Medium · **Status:** Open.
**Autopilot:** ready · **Risk:** low · **Depends on:** #0-55
**Touches:** docs
EOF
for n in 0-28 0-29 0-40 0-41 0-42 0-43 0-44 0-45; do
    printf '\n### %s. An item a branch below resumes\n\n**Type:** bug · **Priority:** Medium · **Status:** Open.\n**Autopilot:** ready · **Risk:** low\n**Touches:** docs\n' "$n"
done >> BACKLOG.md
printf '# Done\n\n| # | Title | PR |\n|---|---|---|\n| 0-55 | Shipped | PR #1 |\n' > BACKLOG-DONE.md
git add -A && git commit -qm base
base=$(git rev-parse HEAD)
# A branch an earlier run started (its work directory), and one that holds none.
git switch -q -c fix/0-25-queue-version
mkdir -p .ai/work/0-25 && printf '# #0-25 x\n' > .ai/work/0-25/progress.md
git add -A && git commit -qm start
started=$(git rev-parse HEAD)
git switch -q main
git branch fix/0-26-no-work-dir

run() { plugins/autopilot/scripts/resume-item.sh "$@"; }

# refused <name> <reason text> <args...> — answers ok:false with that reason, and the tree is as it was: on main at base,
# with the same status (a dirty tree stays as dirty as it was).
refused() {
    local name=$1 want=$2 out before; shift 2
    before=$(git status --porcelain --untracked-files=all)
    out=$(run "$@")
    if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e --arg w "$want" '.reasons[0] | contains($w)' <<<"$out" >/dev/null \
       && [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ "$(git rev-parse HEAD)" = "$base" ] \
       && [ "$(git status --porcelain --untracked-files=all)" = "$before" ]; then ok "$name"
    else fail "$name: expected a refusal naming '$want', the tree unchanged on main, got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
}

echo "resume-item (backlog #0-215)"
refused "no arguments"                     "usage: resume-item.sh"
refused "one argument too many"            "usage: resume-item.sh"         "$base" fix/0-25-queue-version extra
refused "a short sha"                      "not a commit sha"              "${base:0:12}" fix/0-25-queue-version
refused "main is not an item's branch"     "not an item's branch"          "$base" main
refused "an option, not a branch"          "not an item's branch"          "$base" -c
refused "a branch without an item"         "not an item's branch"          "$base" fix/queue-version
refused "a branch that does not exist"     "no local branch fix/0-27-x"    "$base" fix/0-27-x
refused "a branch no run started"          "holds no .ai/work/0-26/progress.md" "$base" fix/0-26-no-work-dir

printf 'x\n' > untracked.txt
refused "an untracked file"                "not clean"                     "$base" fix/0-25-queue-version
rm untracked.txt
printf 'changed\n' >> BACKLOG.md
refused "a changed tracked file"           "not clean"                     "$base" fix/0-25-queue-version
git checkout -q -- BACKLOG.md

other=$(git commit-tree "$base^{tree}" -p "$base" -m other)
refused "main not at the base"             "not at the base commit"        "$other" fix/0-25-queue-version

git switch -q fix/0-26-no-work-dir
out=$(run "$base" fix/0-25-queue-version)
if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e '.reasons[0] | contains("not on main")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-26-no-work-dir ]; then ok "not on main: refused, the tree stays"
else fail "not on main: got $out"; fi
git switch -q main

out=$(run "$base" fix/0-25-queue-version)
if [ "$(jq -c . <<<"$out")" = "$(jq -nc --arg h "$started" '{ok: true, branch: "fix/0-25-queue-version", item: "0-25", head: $h,
        modules: ["docs", "oncall-service", "shared"], touchesUnread: null, risk: "low", complexity: "medium"}')" ] \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-25-queue-version ] && [ -z "$(git status --porcelain --untracked-files=all)" ]; then
    ok "the run's branch: switched; item, head and the modules of its Touches answered"
else fail "the run's branch: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi

echo "resume-item: a Touches that cannot be read never stops the resume (backlog #0-226)"
# started <item>: the branch fix/<item>-x an earlier run started, made once from main.
started() {
    git show-ref --verify --quiet "refs/heads/fix/$1-x" && return
    git switch -q -c "fix/$1-x"
    mkdir -p ".ai/work/$1" && printf '# #%s x\n' "$1" > ".ai/work/$1/progress.md"
    git add -A && git commit -qm "start-$1"
    git switch -q main
}
# unread <name> <reason text> <item>: resumed all the same, with no modules and the reason; the risk is still the item's.
unread() {
    local name=$1 want=$2 item=$3 out
    started "$item"
    out=$(run "$base" "fix/$item-x")
    if jq -e --arg w "$want" --arg i "$item" \
          '.ok == true and .item == $i and .risk == "low" and .modules == null and (.touchesUnread | contains($w))' <<<"$out" >/dev/null \
       && [ "$(git rev-parse --abbrev-ref HEAD)" = "fix/$item-x" ]; then ok "$name"
    else fail "$name: expected a resume with no modules, naming '$want', got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
    git switch -q main
}
unread "no Touches line"                       "no **Touches:**"                       0-32
unread "prose after a comma (PR #761's kind)"  'unknown module "the test keys"'        0-33
# The base commit's files, not the branch's: a branch that writes itself a Touches is not believed.
git switch -q fix/0-32-x
awk '{ print } /^### 0-32\./ { f = 1 } f && /^\*\*Autopilot:/ { print "**Touches:** docs"; f = 0 }' BACKLOG.md > "$WORK/b" && cat "$WORK/b" > BACKLOG.md
git commit -qam touches-on-the-branch && git switch -q main
unread "a Touches only the branch has"         "no **Touches:**"                       0-32

echo "resume-item: an item a fresh run would refuse is refused, before the switch (backlog #0-428)"
# unfit <name> <reason text> <item>: next-item.sh's own rule (WHY_JQ), but for the lock, which is the item's own branch.
# Its answer says so in `stop`, by which the workflow does not count it as blocked: ineligible, or the fourth argument.
unfit() {
    local stop
    started "$3"; refused "$1" "$2" "$base" "fix/$3-x"
    stop=$(run "$base" "fix/$3-x" | jq -r '.stop // "none"')
    [ "$stop" = "${4:-ineligible}" ] || fail "$1: stop is $stop, not ${4:-ineligible}"
    git switch -q main
}
unfit "an item that is not ready"              "#0-37 cannot be resumed: not ready (Autopilot: human-only)" 0-37
unfit "a design item"                          "#0-50 cannot be resumed: a design item"                     0-50
unfit "an item on hold"                        "#0-51 cannot be resumed: its status is not Open (Status: On hold.)" 0-51
unfit "an item that waits for an open one"     "#0-52 cannot be resumed: waits for #0-25"                   0-52
unfit "a protected path in its Touches"        "#0-53 cannot be resumed: Touches names .github"             0-53
unfit "an item already done"                   "#0-55 cannot be resumed: done"                              0-55
unfit "an item the backlog does not hold"      "#0-34 cannot be resumed: not in BACKLOG.md on main"         0-34
unfit "an item it holds twice"                 "BACKLOG.md has 2 sections ### 0-35."                        0-35 none
started 0-54
out=$(run "$base" fix/0-54-x)
if [ "$(jq -r .ok <<<"$out")" = true ]; then ok "a dependency that is done holds nothing back"; else fail "a done dependency: got $out"; fi
git switch -q main
# The lock (review round 1 of factory#83): the branch the run resumes and its draft PR hold the item for the run itself;
# any other branch or open PR of the item is someone else's work, as on a fresh run.
started 0-25
printf 'fix/0-25-x\nfeat/0-99-another\n' > "$WORK/open-prs"
git branch -m fix/0-25-queue-version kept/x
out=$(run "$base" fix/0-25-x)
if [ "$(jq -r .ok <<<"$out")" = true ]; then ok "its own branch and its own draft PR hold nothing back"; else fail "its own branch and PR: got $out"; fi
git switch -q main
git branch docs/0-24-0-25-by-hand
unfit "another local branch of the item"       "#0-25 cannot be resumed: in progress or blocked (branch docs/0-24-0-25-by-hand)" 0-25
git branch -q -D docs/0-24-0-25-by-hand
printf 'fix/0-25-x\nfeat/0-25-elsewhere\n' > "$WORK/open-prs"
unfit "another open PR of the item"            "#0-25 cannot be resumed: in progress or blocked (branch feat/0-25-elsewhere)" 0-25
: > "$WORK/open-prs"; touch "$WORK/gh-fails"
unfit "GitHub does not answer"                 "cannot read the locks (gh pr list or git)"                  0-25 unanswered
rm "$WORK/gh-fails"
git branch -m kept/x fix/0-25-queue-version
# A branch that names two items: only the first would be asked about, here with #0-51 on hold.
git branch fix/0-25-0-51-both fix/0-25-queue-version
refused "a branch that names two items" "names more than one item" "$base" fix/0-25-0-51-both
if [ "$(run "$base" fix/0-25-0-51-both | jq -r .stop)" = ineligible ]; then ok "and it is no failure"; else fail "a branch that names two items: no stop"; fi
git switch -q main
git branch -q -D fix/0-25-0-51-both
# The branch's own backlog counts for nothing here either: it cannot make itself ready.
git switch -q fix/0-37-x && sed 's/human-only/ready/' BACKLOG.md > "$WORK/b" && cat "$WORK/b" > BACKLOG.md
git commit -qam ready-on-the-branch && git switch -q main
unfit "a branch that marks its own item ready" "not ready (Autopilot: human-only)"                          0-37
# A base whose files cannot be read: nothing is known of the item, so nothing is resumed. Each branch is made from that
# base, so its plugins and its rules are the base's.
kept=$base
for file in .factory/autopilot.json .ai/rules/protected-paths.md BACKLOG.md; do
    git rm -q "$file" && git commit -qm "no $file"
    base=$(git rev-parse HEAD)
    git branch -q -D fix/0-25-again 2>/dev/null
    git switch -q -c fix/0-25-again && mkdir -p .ai/work/0-25 && printf 'x\n' > .ai/work/0-25/progress.md
    git add -A && git commit -qm again && git switch -q main
    refused "no $file on the base commit" "$file" "$base" fix/0-25-again
    git switch -q main && git revert --no-edit HEAD >/dev/null
done
base=$kept

echo "resume-item: a branch whose factory scripts are not the base's (backlog #0-253)"
# A branch an earlier run started, then main changes a factory script: the branch's copy is the old one.
git switch -q -c fix/0-28-stale-scripts
mkdir -p .ai/work/0-28 && printf '# #0-28 x\n' > .ai/work/0-28/progress.md
git add -A && git commit -qm start-0-28
git switch -q main
printf '# a newer factory script\n' > plugins/autopilot/scripts/newer.sh
git add -A && git commit -qm newer-script
moved=$(git rev-parse HEAD)
out=$(run "$moved" fix/0-28-stale-scripts)
if [ "$(jq -r .ok <<<"$out")" = false ] \
   && jq -e '.reasons[0] | contains("plugins differs from the base commit") and contains("merge main into it, then resume")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ "$(git rev-parse HEAD)" = "$moved" ] \
   && [ -z "$(git status --porcelain --untracked-files=all)" ]; then
    ok "a branch with the old factory scripts: refused before the switch, naming the fix, the tree a clean main"
else fail "a branch with the old factory scripts: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
# The fix the reason names: main merged into the branch, then the resume goes through.
git switch -q fix/0-28-stale-scripts && git merge -q --no-edit main && git switch -q main
out=$(run "$moved" fix/0-28-stale-scripts)
if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(git rev-parse --abbrev-ref HEAD)" = fix/0-28-stale-scripts ]; then
    ok "the same branch with main merged into it: resumed"
else fail "the same branch with main merged into it: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
git switch -q main

# Backlog #0-345: the plugin's directory is compared as plugins/autopilot/scripts is (the gate runs its profile's scripts).
git switch -q -c fix/0-29-stale-plugin
mkdir -p .ai/work/0-29 && printf '# #0-29 x\n' > .ai/work/0-29/progress.md
git add -A && git commit -qm start-0-29
git switch -q main
mkdir -p plugins/autopilot/profiles/p && printf '# a newer profile script\n' > plugins/autopilot/profiles/p/build.sh
git add -A && git commit -qm newer-profile
moved=$(git rev-parse HEAD)
out=$(run "$moved" fix/0-29-stale-plugin)
if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e '.reasons[0] | contains("plugins differs from the base commit")' <<<"$out" >/dev/null \
   && [ "$(git rev-parse --abbrev-ref HEAD)" = main ]; then
    ok "a branch with the old plugin: refused before the switch"
else fail "a branch with the old plugin: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi

echo "resume-item: the rest of what steers the session, with plugins/ equal (backlog #0-398)"
# A CLAUDE.md with an agent-editable block, on main before the branches below start.
git switch -q main
printf '# Rules\nOwner text.\n<!-- agent-editable:start commands -->\nmvn test\n<!-- agent-editable:end commands -->\n' > CLAUDE.md
mkdir -p .claude/skills/s .ai/plan && printf 'skill\n' > .claude/skills/s/SKILL.md && printf 'queue\n' > .ai/plan/queue.md
git add -A && git commit -qm steering-files
# steer <n> <name> <want ok|refused> <reason text> <command that changes main>: a branch an earlier run started, then
# main changes one file; the resume answers as wanted, and a refusal leaves a clean main.
steer() {
    local n=$1 name=$2 want=$3 why=$4 change=$5 moved out
    git switch -q main && git switch -q -c "fix/$n-steer"
    mkdir -p ".ai/work/$n" && printf '# #%s x\n' "$n" > ".ai/work/$n/progress.md"
    git add -A && git commit -qm "start-$n"
    git switch -q main
    eval "$change"
    git add -A && git commit -qm "main-changes-$n"
    moved=$(git rev-parse HEAD)
    out=$(run "$moved" "fix/$n-steer")
    if [ "$want" = refused ]; then
        if [ "$(jq -r .ok <<<"$out")" = false ] && jq -e --arg w "$why" '.reasons[0] | contains($w) and contains("merge main into it, then resume")' <<<"$out" >/dev/null \
           && [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ -z "$(git status --porcelain --untracked-files=all)" ]; then
            ok "$name: refused before the switch"
        else fail "$name: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
    else
        if [ "$(jq -r .ok <<<"$out")" = true ] && [ "$(git rev-parse --abbrev-ref HEAD)" = "fix/$n-steer" ]; then ok "$name: resumed"
        else fail "$name: got $out (on $(git rev-parse --abbrev-ref HEAD))"; fi
    fi
    git switch -q main
}
steer 0-40 "a rule of .ai/rules/ main narrowed"        refused ".ai/rules or .claude differs"  'printf "narrower\n" >> .ai/rules/protected-paths.md'
steer 0-41 "a skill of .claude/skills/ main changed"   refused ".ai/rules or .claude differs"  'printf "newer\n" > .claude/skills/s/SKILL.md'
steer 0-42 "CLAUDE.md outside its blocks"              refused "CLAUDE.md differs"             'sed -i.bak "s/Owner text./Owner text, narrowed./" CLAUDE.md && rm -f CLAUDE.md.bak'
steer 0-43 "a block marker of CLAUDE.md moved"         refused "CLAUDE.md differs"             'sed -i.bak "s/agent-editable:end commands/agent-editable:end cmds/" CLAUDE.md && rm -f CLAUDE.md.bak'
steer 0-44 "CLAUDE.md inside an agent-editable block"  ok      ""                              'sed -i.bak "s/^mvn test$/mvn verify/" CLAUDE.md && rm -f CLAUDE.md.bak'
steer 0-45 ".ai/plan/ alone"                           ok      ""                              'printf "row\n" >> .ai/plan/queue.md'

if [ "$failures" -gt 0 ]; then echo "$failures resume-item test(s) failed."; exit 1; fi
echo "All resume-item tests passed."
