#!/usr/bin/env bash
# ============================================================
# Tests for plugins/autopilot/bin/autopilot-settings (backlog #0-349 step 5a): what it wrote
# passes its own --check; it derives a deny pair for every entry of the protected-path lists and a WebFetch allow for every verifier
# host, puts the base branch into the core's rules, adds the profile's and the product's parts, writes a rule once,
# lets the product's env override the core's, and writes the hash settings-hash.sh gives; --check fails a hand edit,
# an input left unwritten, a stale hash and a missing one, and compares the JSON, not its formatting; a key an input
# may not hold, an env variable of the product beyond the three limits, a core without its denies, dontAsk or env, a
# rule or env value that is not a string, and a missing input, fail and write nothing. Each case runs in a throwaway
# clone holding only the generator's inputs, so no case touches this repository's files.
# Run: plugins/autopilot/tests/test-autopilot-settings.sh   (profitbuild/factory's CI runs it through run.sh)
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
ok() { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }

# A clone with the generator's inputs only: the plugin's scripts, core and profiles, the configuration, the product's
# part, the protected-path list and the project settings.
fresh() {
    root=$WORK/repo
    rm -rf "$root" && mkdir -p "$root"
    for p in plugins/autopilot/bin plugins/autopilot/scripts plugins/autopilot/settings plugins/autopilot/profiles \
             .factory/autopilot.json .factory/settings.extra.json .ai/rules/protected-paths.md .claude/settings.json \
             .claude/settings.autopilot.json; do
        mkdir -p "$root/$(dirname "$p")" && cp -R "$SRC/$p" "$root/$p"
    done
    git -C "$root" init -q
}
gen() { (cd "$root" && plugins/autopilot/bin/autopilot-settings "$@" 2>&1); }
out() { jq -r "$1" "$root/.claude/settings.autopilot.json"; }
has() { jq -e --arg r "$2" ".permissions.$1 | index([\$r])" "$root/.claude/settings.autopilot.json" >/dev/null; }
jqi() { local f=$root/$1; jq "$2" "$f" > "$f.tmp" && mv "$f.tmp" "$f"; }
# add_entry <marker> <line>: a line put before the list's end marker (awk: portable, unlike sed's \n).
add_entry() { local f=$root/.ai/rules/protected-paths.md; awk -v m="$1" -v l="$2" 'index($0, m) { print l } { print }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"; }

echo "the product as made"
if (cd "$SRC" && plugins/autopilot/bin/autopilot-settings --check >/dev/null 2>&1); then ok "its settings.autopilot.json is what the generator writes"
else fail "its settings.autopilot.json is not what the generator writes: $(cd "$SRC" && plugins/autopilot/bin/autopilot-settings --check 2>&1 | head -5)"; fi

echo "what it writes"
fresh; gen >/dev/null
if (cd "$root" && plugins/autopilot/bin/autopilot-settings --check >/dev/null 2>&1); then ok "a file it wrote passes --check"
else fail "a file it wrote fails --check"; fi
if [ "$(out '.env.FACTORY_SETTINGS_SHA256')" = "$("$root/plugins/autopilot/scripts/settings-hash.sh" "$root/.claude/settings.autopilot.json" "$root/.claude/settings.json")" ]; then
    ok "the hash is settings-hash.sh's of the file and settings.json"
else fail "the hash is not settings-hash.sh's"; fi
if out '.permissions.allow[], .permissions.deny[]' | grep -q '{baseBranch}'; then fail "a {baseBranch} is left in a rule"
else ok "no {baseBranch} is left in a rule"; fi
if [ "$(out '.permissions.deny | length')" = "$(out '.permissions.deny | unique | length')" ] \
   && [ "$(out '.permissions.allow | length')" = "$(out '.permissions.allow | unique | length')" ]; then ok "no rule is written twice"
else fail "a rule is written twice"; fi

fresh; add_entry '<!-- protected:end -->' "- \`new-dir/\` — a test entry"; add_entry '<!-- protected:end -->' "- \`new-file.txt\` — a test entry"
if gen --check >/dev/null; then fail "--check passed with a protected-path entry left unwritten"
else ok "--check fails a protected-path entry left unwritten"; fi
gen >/dev/null
if has deny 'Edit(./new-dir/**)' && has deny 'Edit(./new-file.txt)' && ! out '.permissions.deny[]' | grep -q '^Write('; then
    ok "a protected directory and file each get an Edit deny, and no rule is a Write one (#0-210)"
else fail "a protected entry got no Edit deny, or a Write deny was written"; fi

# The hook's patterns (backlog #0-372 AC1): every entry, a directory as itself or under it; an entry the session runs
# (an allow rule `Bash(./<entry> *)`) only in the run pattern; an entry the session does not run never there.
if [ "$(out .env.FACTORY_PROTECTED_RUN_RE)" = "(mvnw)" ] && ! out .env.FACTORY_PROTECTED_RE | grep -qE '(^|[(|])mvnw([|)]|$)' \
    && out .env.FACTORY_PROTECTED_RE | grep -qF 'mvnw\.cmd' && out .env.FACTORY_PROTECTED_RE | grep -qF 'new-file\.txt' \
    && out .env.FACTORY_PROTECTED_RE | grep -qF 'new-dir(/|'; then
    ok "the hook's patterns: each entry, the run wrapper apart, a directory as itself or under it"
else fail "the hook's patterns do not hold the list: $(out .env.FACTORY_PROTECTED_RE) / $(out .env.FACTORY_PROTECTED_RUN_RE)"; fi
# Two forms Claude Code never matches are refused, in any input (backlog #0-210).
fresh; jqi .factory/settings.extra.json '.permissions.deny += ["Bash(gh pr edit *human:*)"]'
said=$(gen)
# shellcheck disable=SC2016 # the backquotes are the generator's message, matched literally, not an expansion
if grep -q 'mixes `\*` with the trailing `:\*` prefix syntax' <<<"$said"; then ok "a rule mixing * with the trailing :* is refused"
else fail "a rule mixing * with the trailing :* was written"; fi
fresh; jqi .factory/settings.extra.json '.permissions.allow += ["Bash(git log:*)"]'
if gen >/dev/null 2>&1; then ok "... the plain :* prefix form passes"; else fail "the plain :* prefix form was refused"; fi
fresh; jqi .factory/settings.extra.json '.permissions.deny += ["Write(./secret.txt)"]'
said=$(gen); if grep -q 'Write(./secret.txt) is never matched' <<<"$said"; then ok "a Write(path) rule is refused"
else fail "a Write(path) rule was written"; fi
fresh; jqi .claude/settings.json '.permissions.deny += ["Write(./x.txt)"]'
said=$(gen)
if grep -q 'Write(./x.txt) is never matched' <<<"$said"; then ok "... in the project's own settings too, which the session loads"
else fail "a Write(path) rule in .claude/settings.json was not refused"; fi
fresh; jqi .claude/settings.json '.permissions.ask += ["Write(./q.txt)"]'
said=$(gen)
if grep -q 'Write(./q.txt) is never matched' <<<"$said"; then ok "... and in an ask list"
else fail "a Write(path) rule in an ask list was not refused"; fi
fresh; add_entry '<!-- build-config:end -->' "- \`gradlew\` — a test wrapper"; jqi .factory/settings.extra.json '.permissions.allow += ["Bash(./gradlew *)"]'; gen >/dev/null
if [ "$(out .env.FACTORY_PROTECTED_RUN_RE)" = "(mvnw|gradlew)" ]; then ok "an entry the product's rules run joins the run pattern"
else fail "an entry the product runs is not in the run pattern: $(out .env.FACTORY_PROTECTED_RUN_RE)"; fi
fresh; jqi .factory/settings.extra.json '.env = {"FACTORY_PROTECTED_RE": "(x)"}'
if gen >/dev/null 2>&1; then fail "the product's part set the hook's pattern"; else ok "the product's part cannot set the hook's pattern"; fi

fresh; add_entry '<!-- runtime:end -->' "- \`.ai/runs/new-state\` — a test entry"; gen >/dev/null
if has deny 'Edit(./.ai/runs/new-state)'; then ok "a runtime entry gets its deny too"; else fail "a runtime entry got no deny"; fi

fresh; jqi .factory/autopilot.json '.baseBranch = "trunk"'; gen >/dev/null
if has deny 'Bash(git push origin trunk *)' && has allow 'Bash(git fetch origin trunk)' && ! has deny 'Bash(git push origin main *)'; then
    ok "the base branch of the configuration is the one the push rules protect"
else fail "the push rules do not follow baseBranch"; fi

fresh; jqi .factory/autopilot.json '.verifierDomains += ["advisories.example.org/path/"]'; gen >/dev/null
if has allow 'WebFetch(domain:advisories.example.org)'; then ok "a verifier host gets its WebFetch allow"
else fail "a verifier host got no WebFetch allow"; fi

fresh; jqi .factory/settings.extra.json '.permissions.deny += ["Read(./secret.txt)", "WebSearch"] | .env = {"FACTORY_MAX_BLOCKED": "1"}'; gen >/dev/null
if has deny 'Read(//run/factory-token/**)'; then ok "the app's token cannot be read (#0-330)"; else fail "the app's token has no Read deny"; fi
if has deny 'Read(./secret.txt)'; then ok "the product's own deny is added"; else fail "the product's own deny is missing"; fi
if [ "$(out '[.permissions.deny[] | select(. == "WebSearch")] | length')" = 1 ]; then ok "a rule the core already has is written once"
else fail "a rule given twice is written twice"; fi
if [ "$(out '.env.FACTORY_MAX_BLOCKED')" = 1 ] && [ "$(out '.env.FACTORY_SESSION')" = autopilot ]; then ok "the product's env overrides the core's, the rest kept"
else fail "the product's env did not override the core's"; fi
if [ "$(out '.extraKnownMarketplaces | keys[0]')" = "$(jq -r '.extraKnownMarketplaces | keys[0]' "$SRC/.factory/settings.extra.json")" ]; then
    ok "the product's other keys (the marketplace) are carried"
else fail "the product's marketplace is not carried"; fi
if has allow 'Bash(./mvnw *)' && has deny 'Read(~/.m2/settings*.xml)'; then ok "the profile's part is added"
else fail "the profile's part is missing"; fi

# With the core's and the profile's denies alone (backlog #0-211): the guard named application-local itself before.
secret() { [[ $1 =~ $(out .env.FACTORY_SECRET_RE) ]]; }
fresh; jqi .factory/settings.extra.json '.permissions.deny = []'
gen >/dev/null
if secret application-local.yml && secret svc/src/main/resources/application-local.properties && ! secret svc/application.yml; then ok "the profile alone covers application-local"
else fail "the profile alone does not cover application-local"; fi
# The shell guard's pattern of the secret files (backlog #0-211): every Read deny, whichever input holds it.
fresh; jqi .factory/settings.extra.json '.permissions.deny += ["Read(./product.key)", "Read(**/deep*.yml)", "Read(./slash-dir/)"]'
jqi .claude/settings.json '.permissions.deny += ["Read(./project/**)"]'
if gen --check >/dev/null; then fail "--check passed a Read deny left out of the guard's pattern"; else ok "--check fails a Read deny not yet in the guard's pattern"; fi
gen >/dev/null
missed=""
for path in run/factory-token/token /home/x/.ssh/id .m2/settings-security.xml product.key ./product.key :/product.key a/b/deep-1.yml project/a/b project slash-dir/pw slash-dir; do secret "$path" || missed+=" $path"; done
if [ -z "$missed" ]; then ok "the core's, the profile's, the product's and the project's Read denies are in the guard's pattern"; else fail "not in the guard's pattern:$missed"; fi
wrong=""
for path in a/product.key product.keys myproject/a a/deep/x.yml README.md; do ! secret "$path" || wrong+=" $path"; done
if [ -z "$wrong" ]; then ok "... and no path beside them"; else fail "the guard's pattern takes:$wrong"; fi
fresh; jqi .factory/settings.extra.json '.permissions.deny += ["Read(./a{b,c})"]'
said=$(gen); if grep -q 'a Read deny names a path the shell guard cannot read' <<<"$said"; then ok "a Read deny the guard cannot read fails"
else fail "a Read deny the guard cannot read was written: $said"; fi
for deny in 'a/**/b' './**/b' 'a**'; do
    fresh; jqi .factory/settings.extra.json ".permissions.deny += [\"Read($deny)\"]"
    said=$(gen); if grep -q 'holds \*\* elsewhere' <<<"$said"; then ok "a Read deny with ** elsewhere than at an end fails: $deny"
    else fail "a Read deny of $deny was written: $said"; fi
done
fresh
for f in plugins/autopilot/settings/core.json plugins/autopilot/profiles/*/settings.json .factory/settings.extra.json .claude/settings.json; do
    for g in "$root"/$f; do jqi "${g#"$root"/}" 'if .permissions.deny then .permissions.deny |= map(select(startswith("Read(") | not)) else . end'; done
done
said=$(gen); if grep -q 'no Read deny in any input' <<<"$said"; then ok "no Read deny at all fails"; else fail "no Read deny at all was written: $said"; fi

echo "--check"
fresh; jqi .claude/settings.autopilot.json '.permissions.deny -= ["Bash(curl *)"]'
if o=$(gen --check); then fail "--check passed a hand edit"
elif grep -q 'run plugins/autopilot/bin/autopilot-settings' <<<"$o" && grep -q 'Bash(curl \*)' <<<"$o"; then ok "--check fails a hand edit, naming the command and showing the diff"
else fail "--check gave an unexpected message: $o"; fi
fresh; jqi .claude/settings.json '.permissions.deny += ["Bash(nc *)"]'
if gen --check >/dev/null; then fail "--check passed a settings.json change that left the hash stale"
else ok "--check fails a settings.json change that leaves the hash stale"; fi

fresh; jqi .claude/settings.autopilot.json 'del(.env.FACTORY_SETTINGS_SHA256)'
if gen --check >/dev/null; then fail "--check passed a file without its hash"
else ok "--check fails a file without its hash (the old check-settings-hash.sh case)"; fi

echo "a key an input may not hold fails, writing nothing (review round 1 of 5a)"
for case in "the product's hooks|.factory/settings.extra.json|.hooks = {}" \
            "the product's disableAllHooks|.factory/settings.extra.json|.disableAllHooks = true" \
            "the product's permissions.ask|.factory/settings.extra.json|.permissions.ask = [\"Bash(x)\"]" \
            "the profile's env|plugins/autopilot/profiles/spring-boot/settings.json|.env = {\"A\": \"1\"}" \
            "the core's enabledPlugins|plugins/autopilot/settings/core.json|.enabledPlugins = {}" \
            "the product's env GIT_CONFIG_COUNT|.factory/settings.extra.json|.env = {\"GIT_CONFIG_COUNT\": \"1\"}"; do
    IFS='|' read -r name file filter <<<"$case"
    fresh; before=$(cat "$root/.claude/settings.autopilot.json"); jqi "$file" "$filter"
    if o=$(gen); then fail "$name: passed"
    elif ! grep -q "is not one this input may" <<<"$o"; then fail "$name: unexpected message: $o"
    elif [ "$(cat "$root/.claude/settings.autopilot.json")" = "$before" ]; then ok "$name: fails, naming the key, writes nothing"
    else fail "$name: changed the file"; fi
done

echo "what the core must hold, of its type, fails when missing (the independent review of 5a)"
for case in "a core without deny|del(.permissions.deny)|permissions.allow and permissions.deny must be" \
            "a core with an empty deny|.permissions.deny = []|permissions.allow and permissions.deny must be" \
            "a core without defaultMode|del(.permissions.defaultMode)|defaultMode must be dontAsk" \
            "a core not in dontAsk|.permissions.defaultMode = \"acceptEdits\"|defaultMode must be dontAsk" \
            "a core without env|del(.env)|env must hold" \
            "a rule that is not a string|.permissions.deny += [42]|not a list of strings" \
            "an env value that is not a string|.env.A = 1|env is not an object of strings"; do
    IFS='|' read -r name filter msg <<<"$case"
    fresh; before=$(cat "$root/.claude/settings.autopilot.json"); jqi plugins/autopilot/settings/core.json "$filter"
    if o=$(gen); then fail "$name: passed"
    elif ! grep -q -- "$msg" <<<"$o"; then fail "$name: unexpected message: $o"
    elif [ "$(cat "$root/.claude/settings.autopilot.json")" = "$before" ]; then ok "$name: fails, naming it, writes nothing"
    else fail "$name: changed the file"; fi
done
fresh; jqi .claude/settings.autopilot.json '.'; jq --indent 4 . "$root/.claude/settings.autopilot.json" > "$root/x" && mv "$root/x" "$root/.claude/settings.autopilot.json"
if gen --check >/dev/null; then ok "--check compares the JSON, not its formatting (another jq's indentation passes)"
else fail "--check failed a file that differs only in formatting"; fi

echo "missing inputs fail, writing nothing"
for case in "the product's part|rm .factory/settings.extra.json" \
            "the core|rm plugins/autopilot/settings/core.json" \
            "the profile's part|rm plugins/autopilot/profiles/spring-boot/settings.json" \
            "a list's markers|sed -i.bak '/build-config:start/d' .ai/rules/protected-paths.md" \
            "the protected-path file|rm .ai/rules/protected-paths.md" \
            "the configuration|rm .factory/autopilot.json"; do
    name=${case%%|*}; cmd=${case#*|}
    fresh; before=$(cat "$root/.claude/settings.autopilot.json"); (cd "$root" && eval "$cmd")
    if gen >/dev/null; then fail "$name missing: passed"
    elif [ "$(cat "$root/.claude/settings.autopilot.json")" = "$before" ]; then ok "$name missing: fails, writes nothing"
    else fail "$name missing: changed the file"; fi
done

# An entry the shell guard cannot read as a path (review round 2 of #0-372 b2): refused, nothing written.
fresh; before=$(cat "$root/.claude/settings.autopilot.json")
# shellcheck disable=SC2016 # the backquotes are the list's Markdown, matched by sed, not a substitution
(cd "$root" && sed -i.bak 's|^- `AGENTS.md`|- `AGENTS x.md`|' .ai/rules/protected-paths.md)
if o=$(gen 2>&1); then fail "an entry with a space: passed"
elif ! grep -q 'cannot read as a path' <<<"$o"; then fail "an entry with a space: unexpected message: $o"
elif [ "$(cat "$root/.claude/settings.autopilot.json")" = "$before" ]; then ok "an entry the guard cannot read (a space) fails, naming it, writes nothing"
else fail "an entry with a space: changed the file"; fi
# An entry the hook could never match, not a plain path from the root (the independent review of #0-372 b2).
for spelt in './AGENTS.md' '/AGENTS.md' 'x//AGENTS.md' 'x/./AGENTS.md' 'x/../AGENTS.md'; do
    fresh; before=$(cat "$root/.claude/settings.autopilot.json")
    # shellcheck disable=SC2016 # the backquotes are the list's Markdown, matched by sed, not a substitution
    (cd "$root" && sed -i.bak "s|^- \`AGENTS.md\`|- \`$spelt\`|" .ai/rules/protected-paths.md)
    if o=$(gen 2>&1); then fail "an entry spelt $spelt: passed"
    elif ! grep -q 'not a plain path from the root' <<<"$o"; then fail "an entry spelt $spelt: unexpected message: $o"
    elif [ "$(cat "$root/.claude/settings.autopilot.json")" = "$before" ]; then ok "an entry spelt $spelt fails, naming it, writes nothing"
    else fail "an entry spelt $spelt: changed the file"; fi
done

if [ "$failures" -gt 0 ]; then echo "$failures autopilot-settings case(s) failed."; exit 1; fi
echo "All autopilot-settings cases passed."
