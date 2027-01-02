#!/usr/bin/env bash
# ============================================================
# Tests for the hooks in plugins/autopilot/hooks/. Each case feeds a tool call as JSON on stdin and checks the exit
# code: 0 = allowed, 2 = blocked. Runs in a temporary git repository for the path-based hooks, against a product of
# its own (fixture_config, fixture_protected_list): it reads no file outside the plugin, so it runs the same in the
# product it is made in, in a copy of the plugin, and in the plugin's own repository (backlog #0-351 AC7).
#
# Run: plugins/autopilot/hooks/test-hooks.sh   (profitbuild/factory's CI runs it through ../tests/run.sh)
# ============================================================
# The cases hand the hooks a command's text: `$` and backticks in single quotes are literal on purpose, the
# hooks must see them unexpanded (backlog #0-149).
# shellcheck disable=SC2016
set -uo pipefail

HOOKS=$(cd "$(dirname "$0")" && pwd)
# The spring-boot profile's hooks (backlog #0-346 AC5, step 4a.2b), run by profile-hook.sh.
PHOOKS=$(cd "$HOOKS/../profiles/spring-boot/hooks" && pwd)
# The cases are the autopilot's session unless one says otherwise (backlog #0-346: the guards of that session return
# in the owner's, autopilot_only in _lib.sh; the cases of the owner's session unset it).
export FACTORY_SESSION=autopilot
unset CLAUDE_PLUGIN_ROOT
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0

# The product these cases run against (fixture_config, fixture_protected_list), shared with the plugin's other tests.
# shellcheck source=../tests/_product.sh
. "$HOOKS/../tests/_product.sh" || { echo "::error::cannot load the tests' product"; exit 1; }

bash_call() { printf '{"tool_name":"Bash","session_id":"test-session-1","tool_input":{"command":%s}}' "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"; }
# The session the calls above name (backlog #0-353): plugin_hooks_live accepts a record only for its own session, and
# these tests run inside a Claude Code session whose own id must not reach them.
export CLAUDE_CODE_SESSION_ID=test-session-1
# run_call <agent_id> <tool_use_id> <command> — a Bash call of a factory-ops run, as its hooks see it (backlog #0-169).
run_call() { jq -cn --arg a "$1" --arg t "$2" --arg c "$3" '{agent_type: "factory-ops", agent_id: $a, tool_use_id: $t, session_id: "test-session-1", tool_name: "Bash", tool_input: {command: $c}}'; }
file_call() { printf '{"tool_name":"%s","tool_input":{"file_path":"%s"}}' "$1" "$2"; }

# expect <0|2> <name> <hook and args...> -- <json>
expect() {
    local want=$1 name=$2; shift 2
    local args=()
    while [ "$1" != -- ]; do args+=("$1"); shift; done
    shift
    local json=$1 rc
    (cd "$WORK/repo" && printf '%s' "$json" | "${args[@]}" >/dev/null 2>&1); rc=$?
    if [ "$rc" -eq "$want" ]; then echo "  ok: $name"; else echo "::error::$name: expected exit $want, got $rc"; failures=$((failures+1)); fi
}

# A repository whose main has one migration; the working branch adds a second. In a subshell with -e: this
# script runs without it, and a failed step here (the cd above all) ran the git commands that follow in the
# repository the tests were started from (backlog #0-149).
(
    set -e
    mkdir -p "$WORK/repo/svc/src/main/resources/db/migration"
    cd "$WORK/repo"
    git init -q -b main
    git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    echo "create table a();" > svc/src/main/resources/db/migration/V1__a.sql
    # The product's configuration on main: the hooks read baseBranch, verifierDomains and the profile from the base
    # (base_config, backlog #0-346 step 4a.2b).
    mkdir -p .factory && fixture_config > .factory/autopilot.json
    # The stub secret scan at the configuration's secretScan.command (backlog #0-156): SCAN_MODE says what it answers,
    # SCAN_ARGS (if set) gets the range guard-git-push.sh gave it. With --text (backlog #0-436) it reads stdin, keeps it
    # in SCAN_TEXT (if set), and finds a made-up token in it, naming the rule and the line as the real one does.
    mkdir -p .github/scripts
    cat > .github/scripts/secret-scan-local.sh <<'STUB'
#!/usr/bin/env bash
[ -n "${SCAN_ARGS:-}" ] && echo "$1 ${2:-}" > "$SCAN_ARGS"
if [ "$1" = --text ]; then
    text=$(cat; echo .)
    [ -n "${SCAN_TEXT:-}" ] && printf '%s' "${text%.}" > "$SCAN_TEXT"
    case "$text" in *made-up-token*) echo "::error::github-pat in the text, line 1: a secret, or what looks like one"; exit 1 ;; esac
fi
case "${SCAN_MODE:-clean}" in
    clean) exit 0 ;;
    found) echo "::error file=a.txt,line=3::generic-api-key in commit 0123456789ab"; exit 1 ;;
    many) for i in 1 2 3 4 5 6 7; do echo "::error::github-pat in the text, line $i: a secret"; done; exit 1 ;;
    raw) echo "Finding: a-raw-value"; exit 1 ;;
    broken) echo "::error::no betterleaks to scan with"; exit 2 ;;
esac
exit 3
STUB
    git add . && git -c user.email=t@t -c user.name=t commit -q -m v1
    git checkout -q -b feat/x
    echo "create table b();" > svc/src/main/resources/db/migration/V2__b.sql
) || { echo "::error::cannot set up the test repository in $WORK/repo"; exit 1; }

# Configurations on other commits (backlog #0-346 step 4a.2b), read by the hooks through FACTORY_BASE_REF.
# cfg_commit <name> <jq update> — a commit off main whose configuration is changed, as branch <name>.
cfg_commit() {
    (cd "$WORK/repo" && git checkout -q -b "$1" main && jq "$2" .factory/autopilot.json > .factory/a.tmp \
        && mv .factory/a.tmp .factory/autopilot.json && git -c user.email=t@t -c user.name=t commit -q -am "$1" \
        && git checkout -q feat/x) || { echo "::error::cannot make the configuration commit $1"; exit 1; }
}
cfg_commit cfg-trunk '.baseBranch = "trunk" | .verifierDomains += ["example.org/ok/"]'
cfg_commit cfg-noprofile '.profile = "no-such-profile"'
cfg_commit cfg-labels '.labels.autopilot = "bot pr" | .labels.blocked = "on-hold"'
cfg_commit cfg-nolabel '.labels.shadow = ""'
(cd "$WORK/repo" && git checkout -q -b cfg-broken main && echo '{' > .factory/autopilot.json \
    && git -c user.email=t@t -c user.name=t commit -q -am broken && git checkout -q feat/x) \
    || { echo "::error::cannot make the configuration commit cfg-broken"; exit 1; }

M="$PHOOKS/guard-migrations.sh"
echo "guard-migrations (the spring-boot profile's)"
expect 2 "edit a migration that is on main"        "$M" -- "$(file_call Edit svc/src/main/resources/db/migration/V1__a.sql)"
expect 2 "edit it by absolute path"                "$M" -- "$(file_call Edit "$WORK/repo/svc/src/main/resources/db/migration/V1__a.sql")"
ln -s "$WORK/repo" "$WORK/mlink"
expect 2 "edit it through a symlinked path"        "$M" -- "$(file_call Edit "$WORK/mlink/svc/src/main/resources/db/migration/V1__a.sql")"
expect 0 "edit a migration only on this branch"    "$M" -- "$(file_call Edit svc/src/main/resources/db/migration/V2__b.sql)"
expect 0 "write a new migration"                   "$M" -- "$(file_call Write svc/src/main/resources/db/migration/V3__c.sql)"
expect 0 "edit a Java file"                        "$M" -- "$(file_call Edit svc/src/main/java/A.java)"
# A git that fails on a migration's path refuses the edit; a base that does not exist lets it through with a
# warning, the second of the hook's two exceptions to FAC-S04 (security review of #0-162).
expect 2 "git cannot find the repository"          env GIT_DIR="$WORK/no-such-git-dir" "$M" -- "$(file_call Edit "$WORK/repo/svc/src/main/resources/db/migration/V2__b.sql")"
expect 0 "control: no git needed for a Java file"  env GIT_DIR="$WORK/no-such-git-dir" "$M" -- "$(file_call Edit "$WORK/repo/svc/src/main/java/A.java")"
expect 0 "a base that does not exist (warned)"     env FACTORY_BASE_REF=refs/heads/no-such-base "$M" -- "$(file_call Edit svc/src/main/resources/db/migration/V1__a.sql)"
# A git that fails only when it lists the base: a migration that is not on the base would pass if a failure read
# as "not there" (security review round 2 of #0-162).
mkdir -p "$WORK/git-ls-tree-fails"
printf '#!/bin/sh\ncase " $* " in *" ls-tree "*) exit 128 ;; esac\nexec %s "$@"\n' "$(command -v git)" >"$WORK/git-ls-tree-fails/git"
chmod +x "$WORK/git-ls-tree-fails/git"
expect 2 "git fails listing the base"              env PATH="$WORK/git-ls-tree-fails:$PATH" "$M" -- "$(file_call Edit svc/src/main/resources/db/migration/V2__b.sql)"
expect 0 "a name with a glob character, not on the base" "$M" -- "$(file_call Write 'svc/src/main/resources/db/migration/V*__a.sql')"
warn=$(cd "$WORK/repo" && file_call Edit svc/src/main/resources/db/migration/V1__a.sql | FACTORY_BASE_REF=refs/heads/no-such-base "$M" 2>&1 >/dev/null)
case "$warn" in *"base refs/heads/no-such-base not found"*) echo "  ok: the missing base is named" ;;
    *) echo "::error::a base that does not exist: no warning naming it (got '$warn')"; failures=$((failures+1)) ;; esac

C="$HOOKS/guard-commit.sh"
echo "guard-commit (backlog #0-396: one closed form of git commit, so no spelling skips the pre-commit hook)"
# Each committing agent's commit, as its definition's command list gives it. The index of $WORK/repo stages nothing, so
# a commit there is a code commit (backlog #0-396 AC2); TECH stages a path under .ai/ only, as a run's technical commits do.
TECH=(env "GIT_INDEX_FILE=$WORK/index-technical")
(cd "$WORK/repo" && mkdir -p .ai/work/0-25 && echo x > .ai/work/0-25/progress.md \
    && GIT_INDEX_FILE=$WORK/index-technical git read-tree HEAD \
    && GIT_INDEX_FILE=$WORK/index-technical git add .ai/work/0-25/progress.md && rm -r .ai) \
    || { echo "::error::cannot stage the technical commit's index"; exit 1; }
CO='--trailer "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"'
OK_BODY='-m "Why: the problem and its effect." -m "- what the diff does not show." --trailer "Backlog: #0-25"'
expect 0 "the implementer's commit"      "$C" -- "$(bash_call "git commit -m \"fix(orders-service): the subject\" $OK_BODY $CO")"
expect 0 "the shipper's commit"          "${TECH[@]}" "$C" -- "$(bash_call "git commit -m \"chore(autopilot): close backlog #0-25\" --trailer \"Backlog: #0-25\" $CO")"
expect 0 "the architect's commit"        "${TECH[@]}" "$C" -- "$(bash_call "git commit -m \"docs(autopilot): plan backlog 0-25\" --trailer \"Backlog: #0-25\" $CO")"
expect 0 "the start commit's form"       "${TECH[@]}" "$C" -- "$(bash_call 'git commit -m "chore(autopilot): start backlog #0-25" -m "Autopilot run 20261102-113931." --trailer "Backlog: #0-25"')"
expect 0 "the Why: and its list in one -m" "$C" -- "$(bash_call $'git commit -m "fix: x" -m "Why: y.\n- z" --trailer "Backlog: #0-25"')"
expect 0 "a message line that begins with --" "$C" -- "$(bash_call $'git commit -m "x" -m "Why: y\n--no-verify\n- a point" --trailer "Backlog: #0-25"')"
expect 0 "shell characters inside the message" "$C" -- "$(bash_call "git commit -m \"it's a | b; c && d > e (f) #0-1 *\" $OK_BODY")"
# The format (backlog #0-396 AC2): the form is right, the message is not.
expect 2 "format: no Backlog trailer"    "$C" -- "$(bash_call 'git commit -m "fix: x" -m "Why: y." -m "- z"')"
expect 2 "format: no Why:"               "$C" -- "$(bash_call 'git commit -m "fix: x" -m "- z" --trailer "Backlog: #0-25"')"
expect 2 "format: a one-line Why: and no list" "$C" -- "$(bash_call 'git commit -m "fix: x" -m "Why: y." --trailer "Backlog: #0-25"')"
expect 2 "format: (backlog #0-25) ending the subject" "$C" -- "$(bash_call "git commit -m \"fix: x (backlog #0-25)\" $OK_BODY")"
expect 2 "format: a subject over 72 bytes" "$C" -- "$(bash_call "git commit -m \"fix: $(printf '%068d' 0)\" $OK_BODY")"
expect 2 "format: a trailer of #0-204's"  "$C" -- "$(bash_call "git commit -m \"fix: x\" $OK_BODY --trailer \"Factory-Run: 20261102-113931\"")"
expect 2 "format: a technical form with code staged" "$C" -- "$(bash_call 'git commit -m "chore(autopilot): close backlog #0-25" --trailer "Backlog: #0-25"')"
expect 2 "format: a technical commit without its item" "${TECH[@]}" "$C" -- "$(bash_call 'git commit -m "docs(autopilot): plan backlog 0-25"')"
err=$(cd "$WORK/repo" && bash_call 'git commit -m "fix: x" -m "- z" --trailer "Backlog: #0-25"' | "$C" 2>&1 >/dev/null)
case "$err" in *'rules/commit-format.md'*'no Why: line'*) echo "  ok: the refusal names the rule and the reason" ;;
    *) echo "::error::the refusal does not name the rule and the reason: $err"; failures=$((failures+1)) ;; esac
# Fails closed: a plugin without the check refuses the commit.
mkdir -p "$WORK/nocheck/hooks" && cp "$HOOKS"/*.sh "$WORK/nocheck/hooks/"
expect 2 "format: no check-commit-message, refused" "$WORK/nocheck/hooks/guard-commit.sh" -- "$(bash_call "git commit -m \"fix: x\" $OK_BODY")"
expect 0 "owner's session: the format is the ship step's" env -u FACTORY_SESSION "$C" -- "$(jq -cn '{permission_mode: "default", tool_name: "Bash", tool_input: {command: "git commit -m \"x\""}}')"
# Refused: every other spelling. Those that skip the pre-commit hook, then those that hide the commit or its options.
for c in 'git commit --no-verify -m x' 'git commit -n -m x' 'git commit -n -m "x"' 'git commit -anm x' 'git commit -nm x' \
         'git commit --no-veri -m x' 'git commit --no-v -m "x"' 'git commit -m "x" --no-verify' 'git commit -m "x" -n' \
         $'git commit -m "a\nb" --no-verify' $'git commit -m "a\nb" -n' 'git commit -m "x""y" -n' 'git commit -m "x"-n' \
         'git commit -m "x" --trailer "a: b" -n' 'git commit -m "x" --trailer "a: b" -m "y"' \
         'git status && git commit -qnm x' 'git add x && git commit -m "x"' 'git commit -m "x" && git status' \
         'git status; git commit -nm x' 'git status | git commit -nm x' '(git commit -nm x)' $'ls\ngit commit -nm x' \
         'timeout 9 git commit -anm x' 'env git commit -m "x"' '/usr/bin/env git commit -m "x"' 'A=1 git commit -m "x"' \
         'sh -c "git commit -nm x"' 'stdbuf -o0 git commit -nm x' '/usr/bin/git commit -m "x"' \
         'git -c core.hooksPath=/dev/null commit -m "x"' 'git -C . commit -m "x"' 'git --no-pager commit -nm x' \
         'git "com"mit -nm x' 'git com\mit -nm x' $'git \\\ncommit -nm x' $'g\\\nit commit -nm x' 'git {commit,-nm,x}' \
         'git comm?t -nm x' '/usr/bin/gi[t] commit -nm x' '$(echo git) commit -nm x' \
         'git commit' 'git commit -m x' "git commit -m 'x'" 'git commit -m ""' 'git  commit -m "x"' 'git commit -F f' \
         'git commit --file=f' 'git commit -C HEAD' 'git commit --amend -m "x"' 'git commit -a -m "x"' 'git commit -m "x" a.txt' \
         'git commit -m "costs $5"' 'git commit -m "a `b`"' 'git commit -m "a \"b\""' 'git commit -m "x" > f' 'git commit -m "x" # -n'; do
    expect 2 "refused: ${c//$'\n'/\\n}"   "$C" -- "$(bash_call "$c")"
done
# Not a commit: the word alone runs nothing.
for c in 'git log --grep commit -5' 'git log --grep="git commit"' 'git show HEAD -- commit' 'git diff HEAD -- docs/commit' \
         'git grep -n -e "git commit" -- docs' 'gh pr create --title "fix: the git commit form" --body-file f' 'ls commit' \
         'git add src/*.java' 'git log --format=%H | head -1' './mvnw verify -DskipTests'; do
    expect 0 "let through: $c"           "$C" -- "$(bash_call "$c")"
done
# The refusal gives the form, so the agent's next call is right (a refused call costs a turn, #0-207).
err=$(cd "$WORK/repo" && bash_call 'git commit -anm x' | "$C" 2>&1 >/dev/null)
case "$err" in *'git commit -m "<subject>"'*'--trailer "<key>: <value>"'*) echo "  ok: the refusal gives the form" ;;
    *) echo "::error::the refusal does not give the form: $err"; failures=$((failures+1)) ;; esac
# At the longest command the guards read (#0-416): the form, and a commit outside it, which shell_words walks.
long_form=$(printf 'git commit -m "%s"' "$(head -c 4080 /dev/zero | tr '\0' a)")
long_ok="git commit -m \"fix: x\" -m \"Why: $(head -c 4027 /dev/zero | tr '\0' a)\" -m \"- z\" --trailer \"Backlog: #0-25\""
[ "${#long_ok}" -eq 4096 ] || { echo "::error::the long commit is ${#long_ok} bytes, not 4096"; failures=$((failures+1)); }
expect 0 "the form at the bound of 4096 bytes, its message checked" "$C" -- "$(bash_call "$long_ok")"
start=$SECONDS
expect 2 "a commit outside it, as long"          "$C" -- "$(bash_call "git commit -n${long_form:13:4081}")"
if [ $((SECONDS - start)) -lt 30 ]; then echo "  ok: ... in $((SECONDS - start)) s, within the entry's 30 s"
else echo "::error::a commit of 4096 bytes took $((SECONDS - start)) s"; failures=$((failures+1)); fi
# What guard-tests.sh, which this guard replaces, also refused: a push that skips its hooks is guard-git-push.sh's.
expect 2 "push --no-verify is guard-git-push's"  "$HOOKS/guard-git-push.sh" -- "$(bash_call 'git push --no-verify -u origin fix/0-1-x')"
G="$PHOOKS/guard-maven.sh"
echo "guard-maven (the spring-boot profile's, backlog #0-346 AC5)"
expect 0 "plain verify"                  "$G" -- "$(bash_call './mvnw -B verify -pl incident-service -am')"
expect 0 "one test class"                "$G" -- "$(bash_call './mvnw test -pl incident-service -Dtest=IncidentFsmTest')"
expect 2 "skipTests"                     "$G" -- "$(bash_call './mvnw verify -DskipTests')"
expect 2 "maven.test.skip"               "$G" -- "$(bash_call './mvnw install -Dmaven.test.skip=true')"
expect 2 "jacoco skip"                   "$G" -- "$(bash_call './mvnw verify -Djacoco.skip=true')"
expect 2 "failure ignore"                "$G" -- "$(bash_call './mvnw test -Dmaven.test.failure.ignore=true')"
expect 2 "fail never"                    "$G" -- "$(bash_call './mvnw verify -fn')"
expect 2 "fail never, long"              "$G" -- "$(bash_call './mvnw verify --fail-never')"
expect 2 "exec plugin"                   "$G" -- "$(bash_call './mvnw exec:java')"
expect 2 "another settings.xml"          "$G" -- "$(bash_call './mvnw -s evil.xml verify')"
expect 0 "owner's session: lets -DskipTests through" env -u FACTORY_SESSION "$G" -- "$(jq -cn '{permission_mode: "default", tool_name: "Bash", tool_input: {command: "./mvnw -DskipTests install"}}')"
# A closed form, judged on the words bash passes to Maven (backlog #0-423): it was a list of what to refuse, matched on the
# command's text, and most of the refused forms below passed it.
for c in './mvnw -q test -pl incident-service -am -Dtest=IncidentFsmTest' './mvnw -q verify -pl shared,auth-service -am' \
    './mvnw -B -ntp clean verify' './mvnw -o -e test-compile -pl :shared' './mvnw dependency:tree -pl shared' './mvnw package' \
    './mvnw test -Dtest=A*Test -Dsurefire.failIfNoSpecifiedTests=false' "./mvnw test '-Dtest=ATest#one+two'" \
    './mvnw "verify" -pl "shared"' './mvnw compile validate'; do
    expect 0 "the closed form: $c" "$G" -- "$(bash_call "$c")"
done
for c in './mvnw -q org.codehaus.gmaven:groovy-maven-plugin:2.1.1:execute -Dsource="x"' \
    './mvnw org.codehaus.gmaven:groovy-maven-plugin:execute' './mvnw org.codehaus.mojo:exec-maven-plugin:3.5.0:exec' \
    './mvnw org.codehaus.mojo:exec-maven-plugin:exec' './mvnw org.apache.maven.plugins:maven-antrun-plugin:3.1.0:run' \
    './mvnw org.apache.maven.plugins:maven-antrun-plugin:run' './mvnw org.codehaus.gmavenplus:gmavenplus-plugin:3.0.2:execute' \
    './mvnw org.codehaus.gmavenplus:gmavenplus-plugin:execute' './mvnw org.apache.maven.plugins:maven-scm-plugin:2.1.0:checkin' \
    './mvnw org.apache.maven.plugins:maven-scm-plugin:checkin' './mvnw scm:checkin' './mvnw com.example:any-maven-plugin:1.0:run' \
    './mvnw org.apache.maven.plugins:maven-surefire-plugin:test' './mvnw "exec:exec"' './mvnw ex""ec:exec' './mvnw ex\ec:exec' \
    './mvnw test exec:exec@id' './mvnw deploy' './mvnw install' './mvnw versions:set' './mvnw verif?' \
    './mvnw verify -D skipTests' './mvnw verify --define skipTests' './mvnw verify -D"skipTests"' './mvnw verify -Dskip"Tests"' \
    './mvnw verify -D' './mvnw verify -DtestFailureIgnore' './mvnw verify -sevil.xml' './mvnw verify "-s" evil.xml' \
    './mvnw verify -f /tmp/other/pom.xml' './mvnw verify --file=/tmp/x.xml' './mvnw verify -Pother' './mvnw verify -amd' \
    './mvnw verify -pl' './mvnw verify -pl -sevil.xml' './mvnw verify -pl "a b"' './mvnw verify -pl s*' './mvnw' './mvnw -q' \
    'mvn verify' './mvn? exec:exec' './mv?w verify' './m?nw verify' './[m]vnw verify' './* verify' '/tmp/x/mvnw verify' 'MAVEN_ARGS=-DskipTests ./mvnw verify' 'timeout 60 ./mvnw verify -D skipTests' \
    'stdbuf -o0 ./mvnw verify -DskipTests' 'stdbuf -oL ./mvnw exec:java' 'builtin command ./mvnw verify -DskipTests' \
    'noglob ./mvnw exec:java' '\stdbuf -o0 ./mvnw verify' '/usr/bin/stdbuf -o0 ./mvnw verify' 'setsid ./mvnw verify' './mvnw "clean verify"' \
    "sh -c './mvnw verify -D skipTests'" 'cd shared && ./mvnw verify -D skipTests' './mvnw verify | tail -5' \
    './mvnw verify $OPTS' './mvnw verify -Dmaven.ext.class.path=x.jar' './mvnw antrun:run' './mvnw groovy:execute' \
    "./mvnw verify -Dtest='!FailingTest'" './mvnw test -Dtest=!FailingTest' "./mvnw verify -Dtest='*,!FailingTest,!Other*'" \
    "./mvnw verify -Dtest='ATest#!bad'" "./mvnw verify '-Dtest=%regex[^(?!.*Failing).*]'" './mvnw verify -Dtest=*,!FailingTest' \
    'cat .mvn/maven.config' 'git log --oneline -- mvnw | head -5' \
    './mvnw verify -Dfailsafe.skip' './mvnw verify -Dcheckstyle.skip' './mvnw verify -Denforcer.skip' './mvnw verify -DskipITs'; do
    expect 2 "outside the closed form: $c" "$G" -- "$(bash_call "$c")"
done
for c in 'git add mvnw' 'git grep -n mvnw -- README.md' 'git log --oneline -5' 'ls mvnw' \
    'git commit -m "docs: say when ./mvnw verify runs, never with -DskipTests"' 'git status --short && git diff HEAD' 'ls *.md' 'plugins/autopilot/scripts/s*.sh'; do
    expect 0 "no Maven run: $c" "$G" -- "$(bash_call "$c")"
done
# Maven's name in any case (backlog #0-423): a disk that ignores case, macOS's by default, runs ./mvnw as ./MVNW too. A glob
# is read as written: folded to lower case, `mv[!N]w` would no longer match the file it runs.
for c in './MVNW verify -DskipTests' './MVNW exec:java' './Mvnw verify' 'MVN verify' './M"VN"W verify' 'timeout 60 ./MVNW verify' \
    './mv[!N]w verify -DskipTests' 'plugins/autopilot/scripts/../../../MVNW verify' 'plugins/auto""pilot/scripts/../../../MVNW verify' \
    '/tmp/x/Mvnw verify'; do
    expect 2 "Maven by another spelling: $c" "$G" -- "$(bash_call "$c")"
done
for c in 'git add MVNW' 'git commit -m "docs: MVN is Maven"' 'plugins/autopilot/scripts/run-tests.sh mvnw 1'; do
    expect 0 "no Maven run, any case: $c" "$G" -- "$(bash_call "$c")"
done
# A long command that never names Maven is let through in time: the entry's 30 s, not a measure of speed. Taking the quotes
# out with bash's own substitution took over 60 s for this one on macOS's bash 3.2 (the challenge of factory#78).
quoted=$(printf 'git commit -m "%s"' "$(for _ in $(seq 1100); do printf "a 'b' cd "; done)")
start=$SECONDS
expect 0 "a command of ${#quoted} bytes, full of quotes" "$G" -- "$(bash_call "$quoted")"
took=$((SECONDS - start))
if [ "$took" -lt 30 ]; then echo "  ok: ... in $took s, within the entry's 30 s"
else echo "::error::guard-maven.sh took $took s on a command of ${#quoted} bytes, over the entry's 30 s"; failures=$((failures+1)); fi
# The refusal tells an agent the form to use, so the guard lets through every option and goal that text names. Its text and
# its check read the same two lists; the counts say that this read the text whole, and that a new entry was seen here.
form=$( (cd "$WORK/repo" && printf '%s' "$(bash_call './mvnw deploy')" | "$G" 2>&1) )
options=$(printf '%s\n' "${form%%<goal>*}" | grep -oE '\[-[^]]+\]' | tr -d '[]' | sed 's/<modules>/shared/; s/<tests>/ATest/; s/<true|false>/true/')
goals=$(printf '%s\n' "$form" | sed -n 's/.*a goal being one of \([^.]*\)\. .*/\1/p' | tr ',' '\n' | tr -d ' ')
while IFS= read -r o; do expect 0 "the refusal's own form, option: $o" "$G" -- "$(bash_call "./mvnw $o verify")"; done <<<"$options"
while IFS= read -r o; do expect 0 "the refusal's own form, goal: $o" "$G" -- "$(bash_call "./mvnw $o")"; done <<<"$goals"
counts="$(grep -c . <<<"$options") options, $(grep -c . <<<"$goals") goals"
if [ "$counts" = "9 options, 8 goals" ]; then echo "  ok: the refusal's form was read whole ($counts)"
else echo "::error::the refusal's form reads as $counts: a new option or goal belongs in this count too"; failures=$((failures+1)); fi

D="$HOOKS/profile-hook.sh"
echo "profile-hook (backlog #0-346 AC5): the configured profile's hooks"
own_call() { jq -cn --arg c "$1" '{permission_mode: "default", tool_name: "Bash", tool_input: {command: $c}}'; }
own_file() { jq -cn --arg f "$1" '{permission_mode: "default", tool_name: "Edit", tool_input: {file_path: $f}}'; }
expect 2 "Bash: a skipped test"                     "$D" Bash -- "$(bash_call './mvnw verify -DskipTests')"
expect 0 "Bash: a plain verify"                     "$D" Bash -- "$(bash_call './mvnw verify -pl shared')"
expect 2 "Edit: a migration on the base"            "$D" Edit -- "$(file_call Edit svc/src/main/resources/db/migration/V1__a.sql)"
expect 0 "Edit: a migration only on the branch"     "$D" Edit -- "$(file_call Edit svc/src/main/resources/db/migration/V2__b.sql)"
expect 0 "Edit: a Java file"                        "$D" Edit -- "$(file_call Edit svc/src/main/java/A.java)"
expect 0 "the Bash hooks are not the Edit ones"     "$D" Edit -- "$(bash_call './mvnw verify -DskipTests')"
expect 0 "owner's session: the Maven guard returns" env -u FACTORY_SESSION "$D" Bash -- "$(own_call './mvnw -DskipTests install')"
expect 2 "owner's session: the migration guard does not" env -u FACTORY_SESSION "$D" Edit -- "$(own_file svc/src/main/resources/db/migration/V1__a.sql)"
expect 2 "no kind"                                  "$D" -- "$(bash_call 'ls')"
expect 2 "an unknown kind"                          "$D" Read -- "$(bash_call 'ls')"
expect 2 "two kinds"                                "$D" Bash Edit -- "$(bash_call 'ls')"
# The two exceptions of the owner's session (the owner, 2026-12-04, ADR-0070's amendment): no jq, and a configuration
# on the base that cannot be read (a base that does not exist, a file that does not parse).
expect 0 "owner's session: no base, let through (warned)" env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/no-such-base "$D" Edit -- "$(own_file svc/src/main/resources/db/migration/V1__a.sql)"
expect 2 "the autopilot's session: no base, refused"      env FACTORY_BASE_REF=refs/heads/no-such-base "$D" Edit -- "$(file_call Edit svc/src/main/java/A.java)"
warn=$(cd "$WORK/repo" && own_file x | env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/no-such-base "$D" Edit 2>&1 >/dev/null)
case "$warn" in *"base refs/heads/no-such-base not found"*) echo "  ok: the missing base is named" ;;
    *) echo "::error::profile-hook, no base: no warning naming it (got '$warn')"; failures=$((failures+1)) ;; esac
expect 0 "owner's session: a configuration that does not parse, let through (warned)" env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/cfg-broken "$D" Bash -- "$(own_call ls)"
expect 2 "the autopilot's session: a configuration that does not parse, refused"     env FACTORY_BASE_REF=refs/heads/cfg-broken "$D" Bash -- "$(bash_call ls)"
expect 2 "... and in dontAsk mode without the marker"     env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/cfg-broken "$D" Bash -- "$(jq -cn '{permission_mode: "dontAsk", tool_name: "Bash", tool_input: {command: "ls"}}')"
warn=$(cd "$WORK/repo" && own_call ls | env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/cfg-broken "$D" Bash 2>&1 >/dev/null)
case "$warn" in *"not valid JSON"*"not applied"*) echo "  ok: the unreadable configuration is named" ;;
    *) echo "::error::profile-hook, a configuration that does not parse: no warning naming it (got '$warn')"; failures=$((failures+1)) ;; esac
# No jq: whose session is decided first (security review round 1 of step 4a.2b), so a dontAsk call that lost
# FACTORY_SESSION is the autopilot's, with python3 (autopilot_only through json_get) and without (the raw match).
dontask_call() { printf '{"permission_mode": "dontAsk", "tool_name": "Bash", "tool_input": {"command": "%s"}}' "$1"; }
mkdir -p "$WORK/nojq" "$WORK/nojq-py"
for t in bash dirname basename cat tr; do ln -sf "$(command -v "$t")" "$WORK/nojq/$t"; ln -sf "$(command -v "$t")" "$WORK/nojq-py/$t"; done
ln -sf "$(command -v python3)" "$WORK/nojq-py/python3"
expect 0 "owner's session: no jq, let through (warned)"   env -u FACTORY_SESSION PATH="$WORK/nojq" "$D" Bash -- "$(own_call ls)"
expect 0 "... with python3 too"                           env -u FACTORY_SESSION PATH="$WORK/nojq-py" "$D" Bash -- "$(own_call ls)"
expect 2 "the autopilot's session: no jq, refused"        env PATH="$WORK/nojq" "$D" Bash -- "$(bash_call ls)"
expect 2 "dontAsk without the marker, no jq nor python3: refused" env -u FACTORY_SESSION PATH="$WORK/nojq" "$D" Bash -- "$(dontask_call './mvnw verify -DskipTests')"
expect 2 "dontAsk without the marker, no jq, python3: refused"    env -u FACTORY_SESSION PATH="$WORK/nojq-py" "$D" Edit -- "$(dontask_call ls)"
expect 2 "no jq, python3: a call that cannot be read, refused"    env -u FACTORY_SESSION PATH="$WORK/nojq-py" "$D" Bash -- 'not json'
# Every other failure refuses in both sessions.
expect 2 "a profile the plugin does not have"             env FACTORY_BASE_REF=refs/heads/cfg-noprofile "$D" Bash -- "$(bash_call ls)"
expect 2 "... in the owner's session too"                 env -u FACTORY_SESSION FACTORY_BASE_REF=refs/heads/cfg-noprofile "$D" Bash -- "$(own_call ls)"
expect 2 "a call that cannot be read"                     env -u FACTORY_SESSION "$D" Bash -- 'not json'
# A plugin whose profile names hooks that are not there, or fail: a copy of the hooks, the config loader and a profile.
PL="$WORK/plug"
mkdir -p "$PL/hooks" "$PL/scripts" "$PL/profiles/spring-boot/hooks"
cp "$HOOKS/_lib.sh" "$HOOKS/profile-hook.sh" "$PL/hooks/" && cp "$HOOKS/../scripts/_config.sh" "$PL/scripts/"
printf '#!/bin/sh\nexit 1\n' > "$PL/profiles/spring-boot/hooks/crash.sh"
printf '#!/bin/sh\nexit 0\n' > "$PL/profiles/spring-boot/hooks/pass.sh"
profile_hooks() { jq -n --argjson h "$1" '{name: "spring-boot", description: "d", scripts: {}, dimensions: [], hooks: $h}' > "$PL/profiles/spring-boot/profile.json"; }
profile_hooks '{"Bash": ["pass.sh"]}'
expect 0 "a profile hook that passes"                     "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
# A call longer than a pipe holds (64 KiB): fed through a pipe, a hook that never reads it is refused every time, not at
# random as the short call above was (backlog #0-390).
expect 0 "... without reading a call longer than a pipe"  "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call "$(head -c 300000 /dev/zero | tr '\0' a)")"
profile_hooks '{"Bash": ["missing.sh"]}'
expect 2 "a profile hook that is not there"               "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
profile_hooks '{"Bash": ["pass.sh", "crash.sh"]}'
expect 2 "a profile hook that fails (exit 1)"             "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
profile_hooks '{"Bash": ["../../../hooks/_lib.sh"]}'
expect 2 "a hook name that leaves the hooks directory"    "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
profile_hooks '{"Edit": ["crash.sh"]}'
expect 0 "a profile without hooks of this kind"           "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
echo '{' > "$PL/profiles/spring-boot/profile.json"
expect 2 "a profile.json that does not parse"             "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"
rm "$PL/profiles/spring-boot/profile.json"
expect 2 "no profile.json"                                "$PL/hooks/profile-hook.sh" Bash -- "$(bash_call ls)"

P="$HOOKS/guard-protected-bash.sh"
echo "guard-protected-bash"
# The patterns the session's settings carry (backlog #0-372 AC1), written by the plugin's own generator from the test's
# product (backlog #0-351 AC7), so the cases below test what a session of that product runs. The product's own
# settings are checked against the hook by its CI (check-protected-paths.sh), not here.
GEN=$WORK/gen
# Chained with &&, not `set -e`, which bash ignores in a subshell whose status `if !` tests: a failed `cd` would have
# run the generator in the caller's directory, the product's root, over its real settings (the independent review).
if ! (mkdir -p "$GEN/.factory" "$GEN/.claude" "$GEN/.ai/rules" && cd "$GEN" && git init -q -b main \
      && fixture_config > .factory/autopilot.json && fixture_protected_list > .ai/rules/protected-paths.md \
      && echo '{"permissions": {"deny": ["Read(**/application-local.yml)", "Read(./docker/.env)", "Read(./docker/secrets/**)"]}}' > .factory/settings.extra.json \
      && echo '{"permissions": {"deny": ["Read(./.env)", "Read(./.env.*)"]}}' > .claude/settings.json \
      && "$HOOKS/../bin/autopilot-settings" >/dev/null); then
    echo "::error::the plugin's generator could not write the test product's settings"; exit 1
fi
SETTINGS_FILE="$GEN/.claude/settings.autopilot.json"
if ! FACTORY_PROTECTED_RE=$(jq -er '.env.FACTORY_PROTECTED_RE' "$SETTINGS_FILE") \
    || ! FACTORY_PROTECTED_RUN_RE=$(jq -er '.env.FACTORY_PROTECTED_RUN_RE' "$SETTINGS_FILE") \
    || ! FACTORY_PROTECTED_ENTRIES=$(jq -er '.env.FACTORY_PROTECTED_ENTRIES' "$SETTINGS_FILE") \
    || ! FACTORY_SECRET_RE=$(jq -er '.env.FACTORY_SECRET_RE' "$SETTINGS_FILE"); then
    echo "::error::the generator wrote the test product's settings without the protected-path or secret patterns ($SETTINGS_FILE)"; exit 1
fi
export FACTORY_PROTECTED_RE FACTORY_PROTECTED_RUN_RE FACTORY_PROTECTED_ENTRIES FACTORY_SECRET_RE
expect 2 "no protected-path pattern: every command refused" env -u FACTORY_PROTECTED_RE "$P" -- "$(bash_call 'cat README.md')"
expect 2 "an empty one: the same"                           env FACTORY_PROTECTED_RE= "$P" -- "$(bash_call 'cat README.md')"
expect 0 "no run pattern: a wrapper write is a plain path"  env FACTORY_PROTECTED_RUN_RE= "$P" -- "$(bash_call 'cp x mvnw')"
expect 2 "another product's wrapper"                        env FACTORY_PROTECTED_RUN_RE='(gradlew)' "$P" -- "$(bash_call 'cp x gradlew')"
expect 0 "... run"                                          env FACTORY_PROTECTED_RUN_RE='(gradlew)' "$P" -- "$(bash_call './gradlew test')"
expect 2 "another product's own path"                       env FACTORY_PROTECTED_RE='(config/policy(/|[[:space:];&|'"'"'"]|$))' "$P" -- "$(bash_call 'rm -rf config/policy')"
expect 0 "... and this repository's, which it does not list" env FACTORY_PROTECTED_RE='(config/policy(/|[[:space:];&|'"'"'"]|$))' "$P" -- "$(bash_call 'cp x AGENTS.md')"
# These cases write with `cp`, not `echo x > <path>`: every redirection to a file is refused since #0-372 AC9
# (redirect_unsafe), whatever the path, so a redirect case would pass on a pattern that misses its entry.
expect 2 "a protected directory itself (rm -rf plugins)"    "$P" -- "$(bash_call 'rm -rf plugins')"
expect 0 "a POM's <plugins> in a write"                     "$P" -- "$(bash_call "sed -i 's/<plugins>/<plugins><!-- x -->/' svc/pom.xml")"
expect 2 "a protected directory by a glob (.factory*)"      "$P" -- "$(bash_call 'git rm -r .factory*')"
expect 2 "... in a brace list"                              "$P" -- "$(bash_call 'mkdir -p .ai/runs/x {.git/autopilot/ops-calls,y}/1')"
expect 2 "... before a bracket glob"                        "$P" -- "$(bash_call 'rm -rf .devcontainer[ab]')"
expect 0 "a longer name that only begins with one"          "$P" -- "$(bash_call 'touch .factoryx')"
expect 2 "... before a redirection (.claude<)"              "$P" -- "$(bash_call 'git mv x.json .claude</dev/null')"
expect 2 "... before an output redirection (plugins>)"      "$P" -- "$(bash_call 'git rm -r plugins>/dev/null')"
expect 2 "... by an absolute path"                          "$P" -- "$(bash_call "rm -rf $WORK/repo/plugins/autopilot")"
expect 2 "... with a backslash before its slash"            "$P" -- "$(bash_call 'git rm -q .githooks\/pre-push')"
expect 2 "... the same in a move"                           "$P" -- "$(bash_call 'git mv -f x.md .ai/rules\/ready.md')"
expect 2 "... and a run's marker directory"                 "$P" -- "$(bash_call 'mkdir -p .git/autopilot/isolation\/r1')"
expect 0 "a POM's closing </plugins> in a write"            "$P" -- "$(bash_call "sed -i 's#</plugins>#</plugins><!-- x -->#' svc/pom.xml")"
expect 0 "read a rule"                   "$P" -- "$(bash_call 'cat .ai/rules/review/security.md')"
expect 0 "diff a workflow"               "$P" -- "$(bash_call 'git diff main -- .github/workflows/ci.yml')"
expect 2 "sed -i a rule"                 "$P" -- "$(bash_call 'sed -i s/a/b/ .ai/rules/review/security.md')"
expect 2 "cp into settings"        "$P" -- "$(bash_call 'cp x .claude/settings.json')"
expect 2 "copy over an agent"            "$P" -- "$(bash_call 'cp /tmp/x .claude/agents/review-security.md')"
expect 2 "copy over a plugin agent"      "$P" -- "$(bash_call 'cp /tmp/x plugins/autopilot/agents/review-security.md')"
expect 2 "git checkout a workflow"       "$P" -- "$(bash_call 'git checkout HEAD~1 -- .github/workflows/ci.yml')"
expect 2 "python writes AGENTS.md"       "$P" -- "$(bash_call 'python3 -c "open(\"AGENTS.md\",\"w\")"')"
expect 2 "cp into audit decisions" "$P" -- "$(bash_call 'cp x .ai/audit/decisions.md')"
expect 0 "read audit decisions"          "$P" -- "$(bash_call 'cat .ai/audit/decisions.md')"
expect 0 "unrelated write"               "$P" -- "$(bash_call 'cp x /tmp/y')"
# Backlog #0-166 (ADR-0040): .ruby-version decides the Ruby every .rb check of CI runs on (build-config list).
expect 2 "cp into .ruby-version"   "$P" -- "$(bash_call 'cp x .ruby-version')"
expect 0 "read .ruby-version"            "$P" -- "$(bash_call 'cat .ruby-version')"
# Backlog #0-163 (ADR-0043): .node-version decides the Node of CI's JavaScript tests, likewise.
expect 2 "cp into .node-version"   "$P" -- "$(bash_call 'cp x .node-version')"
expect 0 "read .node-version"            "$P" -- "$(bash_call 'cat .node-version')"
# Backlog #0-278: .factory/adapter.json names the dispatcher's gate and trusted paths (Owner-only), the directory too.
expect 2 "cp into the adapter"     "$P" -- "$(bash_call 'cp x .factory/adapter.json')"
expect 2 "remove the adapter's dir"      "$P" -- "$(bash_call 'rm -r .factory')"
expect 0 "read the adapter"              "$P" -- "$(bash_call 'cat .factory/adapter.json')"
# Backlog #0-344: the plugin's directory, by any spelling (review round 1: a trailing slash let `git rm -r` through).
expect 2 "git rm the plugin's dir"       "$P" -- "$(bash_call 'git rm -r -q plugins/autopilot')"
expect 2 "git mv the plugin's dir"       "$P" -- "$(bash_call 'git mv plugins/autopilot x')"
expect 2 "write into the plugin"         "$P" -- "$(bash_call 'cp x plugins/autopilot/schemas/autopilot.schema.json')"
expect 2 "write the plugin's marketplace" "$P" -- "$(bash_call 'cp x plugins/.claude-plugin/marketplace.json')"
expect 0 "a POM's <plugins> is not the plugin" "$P" -- "$(bash_call "sed -i 's/<plugins>/<plugins><!-- x -->/' svc/pom.xml")"
# Labels (backlog #0-126): the audits count a `human:*` label as the owner's word, so an autopilot session may
# add or remove only the shipper's own labels, on both commands that set them, in every form gh accepts.
# The body's file must exist: the text it holds is scanned (backlog #0-436).
(cd "$WORK/repo" && mkdir -p .ai/runs/0-25 && echo body > .ai/runs/0-25/b) || { echo "::error::cannot make the body's file"; exit 1; }
expect 0 "shipper creates a labelled PR"        "$P" -- "$(bash_call 'gh pr create --draft --base main --head fix/0-1-x --label autopilot --label blocked --body-file .ai/runs/0-25/b')"
expect 0 "shipper relabels a PR"                "$P" -- "$(bash_call 'gh pr edit 12 --body-file .ai/runs/0-25/b --remove-label blocked --add-label autopilot,shadow,risk-high')"
expect 0 "shipper labels a PR needs-decision"   "$P" -- "$(bash_call 'gh pr create --base main --head fix/0-1-x --label autopilot --label shadow --label risk-high --label needs-decision --body-file .ai/runs/0-25/b')"   # backlog #0-227
expect 2 "shipper removes needs-decision"       "$P" -- "$(bash_call 'gh pr edit 12 --remove-label needs-decision')"   # only blocked is removable
expect 0 "edit a PR body only"                  "$P" -- "$(bash_call 'gh pr edit 12 --body-file .ai/runs/0-25/b')"
expect 0 "view a PR"                            "$P" -- "$(bash_call 'gh pr view 12 --json labels')"
expect 0 "a commit message naming the command"  "$P" -- "$(bash_call 'git commit -m "docs: gh pr edit --add-label human:agree is refused"')"
expect 2 "add-label human"                      "$P" -- "$(bash_call 'gh pr edit 12 --add-label human:fp-security')"
expect 2 "add-label= human"                     "$P" -- "$(bash_call 'gh pr edit 12 --add-label=human:agree')"
expect 2 "human in a comma list"                "$P" -- "$(bash_call 'gh pr edit 12 --add-label autopilot,human:agree')"
expect 2 "human quoted and split"               "$P" -- "$(bash_call 'gh pr edit 12 --add-label "hu"man:agree')"
expect 2 "remove an owner label"                "$P" -- "$(bash_call 'gh pr edit 12 --remove-label human:missed-general')"
expect 2 "create with --label human"            "$P" -- "$(bash_call 'gh pr create --base main --label human:introduced-ready --body-file .ai/runs/0-25/b')"
expect 2 "create with --label="                 "$P" -- "$(bash_call 'gh pr create --base main --label=human:agree --body-file .ai/runs/0-25/b')"
expect 2 "create with -l"                       "$P" -- "$(bash_call 'gh pr create --base main -l human:agree --body-file .ai/runs/0-25/b')"
expect 2 "create with -l attached"              "$P" -- "$(bash_call 'gh pr create --base main -lhuman:agree --body-file .ai/runs/0-25/b')"
expect 2 "create with -l in a flag cluster"     "$P" -- "$(bash_call 'gh pr create --base main -dl human:agree --body-file .ai/runs/0-25/b')"
expect 2 "a label from a variable"              "$P" -- "$(bash_call 'gh pr edit 12 --add-label $L')"
expect 2 "a label flag from a variable"         "$P" -- "$(bash_call 'gh pr edit 12 $F human:agree')"
expect 2 "an env prefix before gh"              "$P" -- "$(bash_call 'GH_REPO=o/r gh pr edit 12 --add-label human:agree')"
expect 2 "chained after another command"        "$P" -- "$(bash_call 'true && gh pr edit 12 --add-label human:agree')"
expect 2 "gh issue edit on a PR"                "$P" -- "$(bash_call 'gh issue edit 12 --add-label human:agree')"
expect 2 "an unknown label"                     "$P" -- "$(bash_call 'gh pr edit 12 --add-label needs-owner')"
# Review round 1 (#0-126): gh finds the subcommand behind flags, and gh can be run by path or by another program.
expect 2 "a flag between pr and edit"           "$P" -- "$(bash_call 'gh pr -R o/r edit 12 --add-label human:agree')"
expect 2 "a flag before pr"                     "$P" -- "$(bash_call 'gh --repo o/r pr edit 12 --add-label human:agree')"
expect 2 "gh by its path"                       "$P" -- "$(bash_call '/usr/bin/gh pr edit 12 --add-label human:agree')"
expect 2 "gh inside sh -c"                      "$P" -- "$(bash_call 'sh -c "gh pr edit 12 --add-label human:agree"')"
expect 0 "a title that starts with a dash"      "$P" -- "$(bash_call 'gh pr create --base main --title "- list fixes" --label autopilot --body-file .ai/runs/0-25/b')"
expect 0 "a short title flag with a dash value" "$P" -- "$(bash_call 'gh pr create --base main -t "-all done" -l autopilot --body-file .ai/runs/0-25/b')"
# Review round 2 (#0-126): gh's aliases, labels from a recover file, gh by path behind a prefix, removing labels.
expect 2 "gh pr new is gh pr create"            "$P" -- "$(bash_call 'gh pr new --base main --label human:agree --body-file .ai/runs/0-25/b')"
expect 2 "gh issue new"                         "$P" -- "$(bash_call 'gh issue new --label human:agree')"
expect 2 "labels from a recover file"           "$P" -- "$(bash_call 'gh pr create --recover .ai/work/x/r.json')"
expect 2 "recover= form"                        "$P" -- "$(bash_call 'gh pr create --recover=.ai/work/x/r.json')"
expect 2 "gh by path behind an env prefix"      "$P" -- "$(bash_call 'GH_REPO=o/r /usr/bin/gh pr edit 12 --add-label human:agree')"
expect 2 "remove the autopilot label"           "$P" -- "$(bash_call 'gh pr edit 12 --remove-label autopilot')"
expect 0 "remove the blocked label"             "$P" -- "$(bash_call 'gh pr edit 12 --remove-label blocked')"
# Review round 3 (#0-126, sec-3a9c): bash expands an unquoted glob into file names an agent can create
# (`./--remove-label`, `./human:x`), so a globbed word is refused, not read as text.
expect 2 "a globbed label flag and value"       "$P" -- "$(bash_call 'gh pr edit 12 --add-labe? huma?:agree')"
expect 2 "a globbed removal"                    "$P" -- "$(bash_call 'gh pr edit 12 --remove-labe? huma?:missed-security')"
expect 2 "a globbed short flag"                 "$P" -- "$(bash_call 'gh pr create --base main -? x')"
expect 0 "a quoted glob character in a title"   "$P" -- "$(bash_call 'gh pr create --base main --title "fix: why?" --label autopilot --body-file .ai/runs/0-25/b')"
# Review round 4 (#0-126): a globbed command name (`g? pr edit`) is gh to bash and no word to the text checks.
expect 2 "a globbed command name"               "$P" -- "$(bash_call 'g? pr edit 12 --add-label human:agree')"
expect 2 "a bracket glob in the command name"   "$P" -- "$(bash_call '/opt/homebrew/bin/g[h] pr edit 12 --add-label human:agree')"
expect 0 "a glob in an unrelated command"       "$P" -- "$(bash_call 'ls docs/*.md')"
# The allow-lists are the product's label names (backlog #0-372 AC4), read from the base's configuration: every label
# shipper.md's examples set or remove (this repository's names) must be allowed under this repository's configuration.
# Read as one line, as a value can wrap.
. "$HOOKS/_lib.sh"
shipper_text=$(tr '\n' ' ' < "$HOOKS/../agents/shipper.md")
shipper_add=$(grep -oE -- '--(add-)?label +[a-z-]+' <<<"$shipper_text" | awk '{print $2}' | sort -u)
shipper_remove=$(grep -oE -- '--remove-label +[a-z-]+' <<<"$shipper_text" | awk '{print $2}' | sort -u)
loaded=$(cd "$WORK/repo" && FACTORY_BASE_REF=refs/heads/main && export FACTORY_BASE_REF && gh_labels_load \
    && printf '%s\n--\n%s\n' "$GH_LABELS_ALLOWED" "$GH_LABELS_REMOVABLE") || loaded=""
allowed=${loaded%%$'\n'--$'\n'*}; removable=${loaded#*$'\n'--$'\n'}; removable=${removable%$'\n'}
nl=$'\n'; missing=""
for l in $shipper_add; do case "$nl$allowed$nl" in *"$nl$l$nl"*) ;; *) missing="$missing add:$l" ;; esac; done
for l in $shipper_remove; do case "$nl$removable$nl" in *"$nl$l$nl"*) ;; *) missing="$missing remove:$l" ;; esac; done
if [ -n "$loaded" ] && [ -n "$shipper_add" ] && [ -n "$shipper_remove" ] && [ -z "$missing" ]; then echo "  ok: the configuration's labels allow what shipper.md sets and removes"
else echo "::error::label lists out of step:${missing:- (no labels loaded, or none found in shipper.md)}"; failures=$((failures+1)); fi
# Another product's names (#0-372 AC4): its own are allowed, this repository's are not, and a role without a name, or
# a base without a configuration, refuses every label command.
LB=(env FACTORY_BASE_REF=refs/heads/cfg-labels)
expect 0 "another product's label, with a space"        "${LB[@]}" "$P" -- "$(bash_call "gh pr create --base main --title t --body-file .ai/runs/0-25/b --label 'bot pr'")"
expect 2 "... and this repository's name for it"        "${LB[@]}" "$P" -- "$(bash_call 'gh pr create --base main --title t --body-file .ai/runs/0-25/b --label autopilot')"
expect 0 "... its blocked role's name removed"          "${LB[@]}" "$P" -- "$(bash_call 'gh pr edit 12 --remove-label on-hold')"
expect 2 "... another role's name removed"              "${LB[@]}" "$P" -- "$(bash_call "gh pr edit 12 --remove-label 'bot pr'")"
expect 2 "... a human label"                            "${LB[@]}" "$P" -- "$(bash_call 'gh pr edit 12 --add-label human:agree')"
expect 2 "a role without a name: refused"               env FACTORY_BASE_REF=refs/heads/cfg-nolabel "$P" -- "$(bash_call 'gh pr create --base main --title t --body-file .ai/runs/0-25/b --label autopilot')"
expect 2 "no configuration on the base: refused"        env FACTORY_BASE_REF=refs/heads/no-such-base "$P" -- "$(bash_call 'gh pr create --base main --title t --body-file .ai/runs/0-25/b --label autopilot')"
expect 0 "... and a gh command that sets no label"      env FACTORY_BASE_REF=refs/heads/no-such-base "$P" -- "$(bash_call 'gh pr view 12')"
why=$(cd "$WORK/repo" && bash_call 'gh pr create --base main --title t --body-file .ai/runs/0-25/b --label autopilot' | FACTORY_BASE_REF=refs/heads/no-such-base "$P" 2>&1 >/dev/null)
case "$why" in *"configuration (.factory/autopilot.json) cannot be read"*) echo "  ok: ... and the refusal names why" ;; *) echo "::error::the label refusal names no reason: $why"; failures=$((failures+1)) ;; esac
(cd "$WORK/repo" && touch AGENTS.md)
expect 2 "a label value that is a glob is not expanded"  "$P" -- "$(bash_call 'gh pr edit 12 --add-label "*"')"
why=$(cd "$WORK/repo" && bash_call 'gh pr edit 12 --add-label "*"' | "$P" 2>&1 >/dev/null)
case "$why" in *"label '*'"*) echo "  ok: ... and it is named as written" ;; *) echo "::error::the glob label was named as: $why"; failures=$((failures+1)) ;; esac

R="$HOOKS/readonly-bash.sh"
echo "readonly-bash"
expect 0 "git diff range"                "$R" -- "$(bash_call 'git diff main...HEAD')"
expect 0 "git log"                       "$R" -- "$(bash_call 'git log --oneline -5')"
expect 0 "git branch list"               "$R" -- "$(bash_call 'git branch')"
expect 2 "git branch delete"             "$R" -- "$(bash_call 'git branch -D feat/x')"
expect 2 "git diff --output"             "$R" -- "$(bash_call 'git diff --output=/tmp/x')"
expect 2 "pipe"                          "$R" -- "$(bash_call 'git diff | head')"
expect 2 "chaining"                      "$R" -- "$(bash_call 'git log && rm -rf x')"
expect 2 "maven"                         "$R" -- "$(bash_call './mvnw test')"
# Backlog #0-182: no reviewer runs kubectl. The k8s reviewer's render read files git does not track (a root or a base
# above k8s/, a `!!binary` path, an upper-case KUSTOMIZATION.YML printed docker/.env), ran a program (--helm-command)
# and fetched remote bases; a guard of its forms kept missing one, so the mode is gone and CI renders.
expect 2 "kubectl kustomize is refused"  "$R" -- "$(bash_call 'kubectl kustomize k8s/overlays/dev')"
expect 2 "kubeconform is refused"        "$R" -- "$(bash_call 'kubeconform -strict -summary -')"
expect 2 "the old --k8s mode is refused (unknown mode)" "$R" --k8s -- "$(bash_call 'git diff HEAD')"
expect 2 "an unknown mode is refused"    "$R" --no-such-mode -- "$(bash_call 'git log --oneline -1')"
expect 0 "a known mode still runs"       "$R" --gh-read -- "$(bash_call 'git log --oneline -1')"
expect 2 "gh without --gh-read"          "$R" -- "$(bash_call 'gh pr list --label autopilot')"
expect 0 "gh pr list with --gh-read"     "$R" --gh-read -- "$(bash_call 'gh pr list --label autopilot --state merged')"
expect 2 "gh api is not allowed"         "$R" --gh-read -- "$(bash_call 'gh api repos/o/r/pulls')"
expect 2 "gh pr merge"                   "$R" --gh-read -- "$(bash_call 'gh pr merge 1')"
# Backlog #0-215: the picker reads only. Its listed forms pass (picker.md), every git write is refused, `git switch` of
# any branch included (the workflow switches on resume, resume-item.sh), and gh and ls only in the one form it needs.
expect 0 "picker: git grep on the base commit" "$R" --picker -- "$(bash_call "git grep -n -A12 '^### 0-25\\.' 0123456789abcdef0123456789abcdef01234567 -- BACKLOG.md")"
expect 0 "picker: git branch --list"     "$R" --picker -- "$(bash_call "git branch --list '*/0-25-*'")"
expect 0 "picker: gh pr list --json"     "$R" --picker -- "$(bash_call 'gh pr list --state open --json number,title,headRefName,isDraft --limit 300')"
expect 0 "picker: ls of a work dir"      "$R" --picker -- "$(bash_call 'ls .ai/work/0-25')"
expect 2 "picker: git switch of a branch" "$R" --picker -- "$(bash_call 'git switch fix/0-25-queue-version')"
expect 2 "picker: git switch -c"         "$R" --picker -- "$(bash_call 'git switch -c fix/0-25-queue-version')"
expect 2 "picker: git checkout -b"       "$R" --picker -- "$(bash_call 'git checkout -b fix/0-25-queue-version')"
expect 2 "picker: git commit"            "$R" --picker -- "$(bash_call 'git commit -m x')"
expect 2 "picker: git push"              "$R" --picker -- "$(bash_call 'git push -u origin fix/0-25-queue-version')"
expect 2 "picker: git branch create"     "$R" --picker -- "$(bash_call 'git branch -c fix/0-25-x')"
expect 2 "picker: gh pr create"          "$R" --picker -- "$(bash_call 'gh pr create --title x --body y')"
expect 2 "picker: gh pr view"            "$R" --picker -- "$(bash_call 'gh pr view 1')"
expect 2 "picker: gh pr list --web"      "$R" --picker -- "$(bash_call 'gh pr list --web')"
expect 2 "picker: gh pr list -w"         "$R" --picker -- "$(bash_call 'gh pr list -w')"
# Review round 1 of #0-215: the one form only, matched whole; a work directory that is a symlink is refused.
expect 2 "picker: gh pr list -w=true"    "$R" --picker -- "$(bash_call 'gh pr list -w=true')"
expect 2 "picker: gh pr list -ws open"   "$R" --picker -- "$(bash_call 'gh pr list -ws open')"
expect 2 "picker: gh pr list -R another host" "$R" --picker -- "$(bash_call 'gh pr list -R evil.example/o/r --state open --json number,title,headRefName,isDraft --limit 300')"
expect 2 "picker: gh pr list --search"   "$R" --picker -- "$(bash_call 'gh pr list --state open --json number,title,headRefName,isDraft --limit 300 --search x')"
expect 2 "picker: gh pr list, another form" "$R" --picker -- "$(bash_call 'gh pr list --json number')"
mkdir -p "$WORK/repo/.ai/work" && ln -s /etc "$WORK/repo/.ai/work/0-77"
expect 2 "picker: ls of a work dir that is a symlink" "$R" --picker -- "$(bash_call 'ls .ai/work/0-77')"
rm "$WORK/repo/.ai/work/0-77"
# Review round 2 of #0-215: a link in any component, not only the last; and a hook run outside the root refuses.
mkdir -p "$WORK/outside/work/0-78"
mv "$WORK/repo/.ai/work" "$WORK/repo/.ai/work.real" && ln -s "$WORK/outside/work" "$WORK/repo/.ai/work"
expect 2 "picker: ls through a symlinked .ai/work" "$R" --picker -- "$(bash_call 'ls .ai/work/0-78')"
rm "$WORK/repo/.ai/work" && mv "$WORK/repo/.ai/work.real" "$WORK/repo/.ai/work"
mkdir -p "$WORK/repo/.ai/work/0-79" "$WORK/repo/sub/.ai/work/0-79"
expect 0 "picker: ls of a real work dir"  "$R" --picker -- "$(bash_call 'ls .ai/work/0-79')"
rc=0; (cd "$WORK/repo/sub" && printf '%s' "$(bash_call 'ls .ai/work/0-79')" | "$R" --picker >/dev/null 2>&1) || rc=$?
if [ "$rc" -eq 2 ]; then echo "  ok: picker: ls from a hook outside the root refuses"
else echo "::error::picker: ls from a hook outside the root: expected exit 2, got $rc"; failures=$((failures+1)); fi
rm -rf "$WORK/repo/.ai/work/0-79" "$WORK/repo/sub" "$WORK/outside"
expect 2 "picker: ls of .ai/work"        "$R" --picker -- "$(bash_call 'ls .ai/work')"
expect 2 "picker: ls of a ~ path"        "$R" --picker -- "$(bash_call 'ls ~/.ai/work/0-25')"
expect 2 "picker: ls with an option"     "$R" --picker -- "$(bash_call 'ls -la .ai/work/0-25')"
expect 2 "picker: ls of two paths"       "$R" --picker -- "$(bash_call 'ls .ai/work/0-25 .ai/runs')"
expect 2 "picker: ls through .."         "$R" --picker -- "$(bash_call 'ls .ai/work/0-25/../../docker')"
expect 2 "picker: mkdir"                 "$R" --picker -- "$(bash_call 'mkdir -p .ai/work/0-25')"
expect 2 "picker: maven"                 "$R" --picker -- "$(bash_call './mvnw test')"
expect 2 "ls without --picker"           "$R" -- "$(bash_call 'ls .ai/work/0-25')"
expect 2 "gh pr list without a mode"     "$R" -- "$(bash_call 'gh pr list --json number')"
# Backlog #0-123: what reviewers actually tried in a manual /review. The working forms pass, and every
# refusal carries the hint (Read for files, git grep -e for search, one git command).
expect 0 "git diff HEAD (manual review)"  "$R" -- "$(bash_call 'git diff HEAD')"
expect 0 "git status --short (new files)" "$R" -- "$(bash_call 'git status --short')"
expect 0 "git grep with several -e"       "$R" -- "$(bash_call 'git grep -n -i -e mailpit -e MAIL_HOST -- docker')"
expect_hint() {   # expect_hint <name> <command> [mode] [extra text] — refused (exit 2), message names the alternatives
    local name=$1 command=$2 mode=${3:-} extra=${4:-} err rc
    err=$(cd "$WORK/repo" && printf '%s' "$(bash_call "$command")" | "$R" ${mode:+"$mode"} 2>&1 >/dev/null); rc=$?
    if [ "$rc" -eq 2 ] && grep -q "Read tool" <<<"$err" && grep -qF -- "git grep -n -e" <<<"$err" \
       && ! grep -q "Grep or Glob" <<<"$err" && { [ -z "$extra" ] || grep -qF -- "$extra" <<<"$err"; }; then echo "  ok: $name"
    else echo "::error::$name: expected a refusal with the Read / git grep hint${extra:+ and '$extra'}, got exit $rc: $err"; failures=$((failures+1)); fi
}
expect_hint "cat a rule file: hint"            'cat plugins/autopilot/rules/review/_common.md'
expect_hint "git diff chained with cat: hint"  'git diff HEAD; cat k8s/overlays/dev/mailpit.yml'
expect_hint "git -C: hint"                     'git -C /repo diff HEAD'
expect_hint "alternation with a pipe: hint"    'git grep -n -E "mailpit|MAIL_HOST" -- docker'
expect_hint "git diff --output: hint"          'git diff --output=/tmp/x'
expect_hint "unsafe git grep option: hint"     'git grep --untracked secret'
expect_hint "git branch delete: hint"          'git branch -D feat/x'
expect_hint "gh-read mode names gh reads"      'cat x' --gh-read 'gh pr list/view/diff'
expect_hint "architect mode names git add"     'cat x' --architect 'git add of .ai/decisions/'
expect_hint "architect mode names the Backlog trailer" 'cat x' --architect '--trailer "Backlog: #0-<n>"'

W="$HOOKS/write-scope.sh"
echo "write-scope"
expect 0 "audit report"                  "$W" .ai/audit/ -- "$(file_call Write .ai/audit/2026-11-03.md)"
expect 2 "rules from an auditor"         "$W" .ai/audit/ -- "$(file_call Edit .ai/rules/review/security.md)"
expect 2 "dot-dot escape"                "$W" .ai/audit/ -- "$(file_call Write .ai/audit/../rules/x.md)"
expect 0 "architect ADR"                 "$W" .ai/decisions/ .ai/work/ -- "$(file_call Write .ai/decisions/0023-x.md)"
expect 0 "architect progress"            "$W" .ai/decisions/ .ai/work/ -- "$(file_call Edit "$WORK/repo/.ai/work/0-58/progress.md")"
# The repository reached through a symlink (macOS: /var -> /private/var; a project under a linked folder).
ln -s "$WORK/repo" "$WORK/link"
expect 0 "architect progress via a symlink"  "$W" .ai/decisions/ .ai/work/ -- "$(file_call Edit "$WORK/link/.ai/work/0-58/progress.md")"
expect 2 "architect code via a symlink"      "$W" .ai/decisions/ .ai/work/ -- "$(file_call Edit "$WORK/link/svc/src/main/java/A.java")"
expect 2 "outside the repository"            "$W" .ai/decisions/ .ai/work/ -- "$(file_call Write "/tmp/.ai/work/x.md")"
expect 2 "architect code"                "$W" .ai/decisions/ .ai/work/ -- "$(file_call Edit svc/src/main/java/A.java)"

O="$HOOKS/factory-ops-bash.sh"
mkdir -p "$WORK/repo/plugins/autopilot/scripts" && printf '#!/bin/sh\n' > "$WORK/repo/plugins/autopilot/scripts/preflight.sh"
echo "factory-ops-bash"
expect 2 "an untracked factory script"   "$O" -- "$(bash_call 'plugins/autopilot/scripts/preflight.sh --json')"
expect 2 "a missing factory script"      "$O" -- "$(bash_call 'plugins/autopilot/scripts/nope.sh')"
expect 2 "anything else"                 "$O" -- "$(bash_call 'git push origin main')"
expect 2 "chained"                       "$O" -- "$(bash_call 'plugins/autopilot/scripts/preflight.sh; rm -rf /')"

GP="$HOOKS/guard-git-push.sh"
echo "guard-git-push"
# Backlog #0-131: only the branch the workflow recorded in the lock (state.sh branch).
expect 2 "no lock: no push"               "$GP" -- "$(bash_call 'git push -u origin fix/0-25-notification-version')"
(cd "$WORK/repo" && mkdir -p .git/autopilot && echo "R1 $(git rev-parse HEAD)" > .git/autopilot/LOCK)
expect 2 "lock without a branch: no push" "$GP" -- "$(bash_call 'git push -u origin fix/0-25-notification-version')"
(cd "$WORK/repo" && echo "R1 $(git rev-parse HEAD) fix/0-25-notification-version" > .git/autopilot/LOCK)
expect 0 "push the run's own branch"      "$GP" -- "$(bash_call 'git push -u origin fix/0-25-notification-version')"
expect 2 "another item's branch"          "$GP" -- "$(bash_call 'git push -u origin fix/0-26-other-item')"
expect 2 "the owner's branch"             "$GP" -- "$(bash_call 'git push -u origin feat/0-131-owners-work')"
expect 2 "a prefix of the run's branch"   "$GP" -- "$(bash_call 'git push -u origin fix/0-25-notification')"
expect 2 "the run's branch, longer"       "$GP" -- "$(bash_call 'git push -u origin fix/0-25-notification-version2')"
(cd "$WORK/repo" && echo "R1 $(git rev-parse HEAD) fix/0-25-maintain-x" > .git/autopilot/LOCK)
expect 0 "branch name containing main"    "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
(cd "$WORK/repo" && chmod 000 .git/autopilot/LOCK)
[ -r "$WORK/repo/.git/autopilot/LOCK" ] || expect 2 "an unreadable lock: no push" "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
(cd "$WORK/repo" && chmod 644 .git/autopilot/LOCK)
expect 2 "bare git push"                  "$GP" -- "$(bash_call 'git push')"
expect 2 "push main"                      "$GP" -- "$(bash_call 'git push -u origin main')"
expect 2 "refspec to main"                "$GP" -- "$(bash_call 'git push -u origin fix/x:main')"
expect 2 "refspec to refs/heads/main"     "$GP" -- "$(bash_call 'git push -u origin HEAD:refs/heads/main')"
expect 2 "force after branch"             "$GP" -- "$(bash_call 'git push -u origin fix/x --force')"
expect 2 "plus refspec"                   "$GP" -- "$(bash_call 'git push -u origin +fix/x')"
expect 2 "other remote"                   "$GP" -- "$(bash_call 'git push -u evil fix/x')"
expect 0 "not a push"                     "$GP" -- "$(bash_call 'git status')"
expect 0 "fetch origin main"              "$GP" -- "$(bash_call 'git fetch origin main')"
expect 2 "fetch moving origin/main"       "$GP" -- "$(bash_call 'git fetch . HEAD:refs/remotes/origin/main')"
expect 2 "fetch from another remote"      "$GP" -- "$(bash_call 'git fetch evil main')"
# Backlog #0-156: the run's own branch is scanned before it is pushed, <the lock's base commit>..refs/heads/<branch>.
expect 2 "the run's branch with a secret-scan finding"    env SCAN_MODE=found "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
expect 2 "the run's branch, a scan that cannot run"       env SCAN_MODE=broken "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
expect 2 "the run's branch, a scan that answers neither"  env SCAN_MODE=other "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
expect 0 "a fetch is not scanned"                         env SCAN_MODE=found "$GP" -- "$(bash_call 'git fetch origin main')"
expect 0 "not a push is not scanned"                      env SCAN_MODE=found "$GP" -- "$(bash_call 'git status')"
lock_sha=$(awk '{print $2}' "$WORK/repo/.git/autopilot/LOCK")
why=$(cd "$WORK/repo" && bash_call 'git push -u origin fix/0-25-maintain-x' | SCAN_MODE=found SCAN_ARGS="$WORK/scan-args" "$GP" 2>&1 >/dev/null)
case "$why" in *"${lock_sha:0:12}..fix/0-25-maintain-x"*"generic-api-key in commit 0123456789ab"*) echo "  ok: the refusal names the range and the scan's finding" ;;
    *) echo "::error::the push guard's refusal does not name the range and the finding: $why"; failures=$((failures+1)) ;; esac
why=$(cd "$WORK/repo" && bash_call 'git push -u origin fix/0-25-maintain-x' | SCAN_MODE=raw "$GP" 2>&1 >/dev/null)
case "$why" in *a-raw-value*) echo "::error::the push guard prints a raw line of a scan that found something: $why"; failures=$((failures+1)) ;;
    *"no ::error line of its own"*) echo "  ok: a finding without an ::error line: said so, its raw line not printed" ;;
    *) echo "::error::the push guard does not say that the scan named nothing: $why"; failures=$((failures+1)) ;; esac
if [ "$(cat "$WORK/scan-args" 2>/dev/null)" = "$lock_sha refs/heads/fix/0-25-maintain-x" ]; then echo "  ok: the scan reads <the lock's base commit>..refs/heads/<branch>"
else echo "::error::the scan read '$(cat "$WORK/scan-args" 2>/dev/null)'"; failures=$((failures+1)); fi
# Review round 1 of #0-156 (sec-5c1e): a local branch named origin/main at HEAD would have made origin/main..<branch>
# empty; the range starts at the lock's commit whatever such a branch says.
(cd "$WORK/repo" && git branch -q origin/main HEAD)
: > "$WORK/scan-args"
(cd "$WORK/repo" && bash_call 'git push -u origin fix/0-25-maintain-x' | SCAN_MODE=clean SCAN_ARGS="$WORK/scan-args" "$GP" >/dev/null 2>&1)
if [ "$(cat "$WORK/scan-args" 2>/dev/null)" = "$lock_sha refs/heads/fix/0-25-maintain-x" ]; then echo "  ok: a local branch named origin/main does not move the scan's start"
else echo "::error::with a local branch origin/main the scan read '$(cat "$WORK/scan-args" 2>/dev/null)'"; failures=$((failures+1)); fi
(cd "$WORK/repo" && git branch -q -D origin/main)
(cd "$WORK/repo" && echo "R1 ${lock_sha:0:12} fix/0-25-maintain-x" > .git/autopilot/LOCK)
expect 2 "a lock whose base is no full commit: the push is not scanned, refused" "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
(cd "$WORK/repo" && echo "R1 $lock_sha fix/0-25-maintain-x" > .git/autopilot/LOCK)
(cd "$WORK/repo" && mv .github/scripts/secret-scan-local.sh "$WORK/scan.saved")
expect 2 "no scan command in the clone: no push"          "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
(cd "$WORK/repo" && mv "$WORK/scan.saved" .github/scripts/secret-scan-local.sh)
cfg_commit cfg-noscan 'del(.secretScan)'
(cd "$WORK/repo" && echo "R1 $(git rev-parse cfg-noscan) fix/0-25-maintain-x" > .git/autopilot/LOCK)
expect 2 "a configuration without secretScan on the base: no push" "$GP" -- "$(bash_call 'git push -u origin fix/0-25-maintain-x')"
(cd "$WORK/repo" && rm -f .git/autopilot/LOCK)
# Backlog #0-346 step 4a.2b: the base branch is the configuration's, as the base records it (base_config).
TRUNK=(env FACTORY_BASE_REF=refs/heads/cfg-trunk)
expect 0 "a base branch of trunk: fetch origin trunk"     "${TRUNK[@]}" "$GP" -- "$(bash_call 'git fetch origin trunk')"
expect 2 "... and fetch origin main is another branch"    "${TRUNK[@]}" "$GP" -- "$(bash_call 'git fetch origin main')"
expect 2 "... a dot is no wildcard (trunk vs trunkX)"     "${TRUNK[@]}" "$GP" -- "$(bash_call 'git fetch origin trunkX')"
(cd "$WORK/repo" && mkdir -p .git/autopilot && echo "R1 $(git rev-parse cfg-trunk) fix/trunk" > .git/autopilot/LOCK)
expect 2 "... pushing a branch named */trunk is refused" "$GP" -- "$(bash_call 'git push -u origin fix/trunk')"
(cd "$WORK/repo" && echo "R1 $(git rev-parse cfg-trunk) fix/0-25-x" > .git/autopilot/LOCK)
expect 0 "... the run's own branch still goes"            "$GP" -- "$(bash_call 'git push -u origin fix/0-25-x')"
(cd "$WORK/repo" && rm -f .git/autopilot/LOCK)
expect 2 "no configuration on the base: no fetch"        env FACTORY_BASE_REF=refs/heads/no-such-base "$GP" -- "$(bash_call 'git fetch origin main')"
expect 2 "a configuration that does not parse: no fetch" env FACTORY_BASE_REF=refs/heads/cfg-broken "$GP" -- "$(bash_call 'git fetch origin main')"
expect 0 "... and a command that neither fetches nor pushes reads none" env FACTORY_BASE_REF=refs/heads/cfg-broken "$GP" -- "$(bash_call 'git status')"
expect 2 "write the lock"                 "$P" -- "$(bash_call 'cp x .git/autopilot/LOCK')"
# Backlog #0-131 (review round 3): git's writing options into a protected path are writes too.
expect 2 "git log --output into the lock" "$P" -- "$(bash_call 'git log -1 --output=.git/autopilot/LOCK')"
expect 2 "git show --output into plugins/autopilot/scripts" "$P" -- "$(bash_call 'git show HEAD:README.md --output=plugins/autopilot/scripts/state.sh')"
expect 0 "git log without --output"      "$P" -- "$(bash_call 'git log -1 -- .ai/rules/')"
# Backlog #0-168: the alternatives of the flattened `protected=` regex, one by one where nothing else probes them.
expect 2 "write the run state"            "$P" -- "$(bash_call 'cp x .git/autopilot/state.json')"
expect 2 "write into .git"               "$P" -- "$(bash_call 'cp x .git/hooks/pre-commit')"
expect 0 "another file in .ai/runs"      "$P" -- "$(bash_call 'touch .ai/runs/notes.txt')"
# Backlog #0-233: the marks of factory-ops runs (#0-169) — deleting one would give a running factory-ops a second
# call, and a directory or a file at a mark's name refuses that run's call. The implementer's own run directory passes.
expect 2 "delete a factory-ops mark"      "$P" -- "$(bash_call 'rm .git/autopilot/ops-calls/a1')"
expect 2 "delete the marks' directory"    "$P" -- "$(bash_call 'rm -rf .git/autopilot/ops-calls')"
expect 2 "repoint a factory-ops mark"     "$P" -- "$(bash_call 'ln -sfn tu9 .git/autopilot/ops-calls/a1')"
expect 2 "a directory at a mark's name"   "$P" -- "$(bash_call 'mkdir -p .git/autopilot/ops-calls/a1')"
expect 0 "the implementer's run directory" "$P" -- "$(bash_call 'mkdir -p .ai/runs/0-25')"
# Backlog #0-252: the isolation records — an agent that made or replaced one would choose the agent type the
# isolation check reads.
expect 2 "make an isolation record"       "$P" -- "$(bash_call 'ln -sn review-general .git/autopilot/isolation/R1')"
expect 2 "delete the isolation records"   "$P" -- "$(bash_call 'rm -rf .git/autopilot/isolation')"
expect 2 "forge the hooks-live record"    "$P" -- "$(bash_call 'cp x .git/autopilot/plugin-hooks-live')"
# Backlog #0-235 (sec-4a1d): git's own way to the ignored runtime state, without naming a protected path. `git add -f`
# stages ignored files (then `git rm -r -f` deletes them); `git mv` of a tracked ancestor moves them with it.
expect 2 "git add -f of ignored files"     "$P" -- "$(bash_call 'git add -f .ai/runs')"
expect 2 "git add -f in a cluster"         "$P" -- "$(bash_call 'git add -vf incident-service')"
expect 2 "git add --force, abbreviated"    "$P" -- "$(bash_call 'git add --forc .ai/runs')"
expect 2 "git add -f after git's -c"       "$P" -- "$(bash_call 'git -c core.quotepath=off add -f .')"
expect 2 "git add -f after a separator"    "$P" -- "$(bash_call 'git status && git add -f .')"
expect 0 "git add of tracked paths"        "$P" -- "$(bash_call 'git add -A incident-service')"
expect 0 "git add -n (no -f)"              "$P" -- "$(bash_call 'git add -n BACKLOG.md')"
expect 0 "a path named -f after --"        "$P" -- "$(bash_call 'git add -- -f')"
expect 0 "a commit message that says it"   "$P" -- "$(bash_call "git commit -m 'git add -f is refused'")"
expect 2 "git mv of .ai"                   "$P" -- "$(bash_call 'git mv .ai elsewhere')"
expect 2 "git mv of ./.ai/"                "$P" -- "$(bash_call 'git mv ./.ai/ elsewhere')"
expect 2 "git mv of the state's directory" "$P" -- "$(bash_call 'git mv .git/autopilot elsewhere')"
# Backlog #0-236: git writes into its own directory when told to (`git mv -f x .git/autopilot/LOCK` overwrote the
# lock, exit 0, git 2.54); the path is under the protected entry .git/.
expect 2 "git mv -f onto the lock"         "$P" -- "$(bash_call 'git mv -f notes.txt .git/autopilot/LOCK')"
expect 2 "git mv with a glob"              "$P" -- "$(bash_call 'git mv .a? elsewhere')"
expect 0 "git mv of a tracked file"        "$P" -- "$(bash_call 'git mv incident-service/A.java incident-service/B.java')"
expect 2 "git rm of the state, named"      "$P" -- "$(bash_call 'git rm -r -f .git/autopilot')"
# Review round 2 of #0-235: paths resolved as git resolves them, a quoted subcommand in a compound command.
expect 2 "git mv of .//.ai"                "$P" -- "$(bash_call 'git mv .//.ai elsewhere')"
expect 2 "git mv of x/../.ai"              "$P" -- "$(bash_call 'git mv incident-service/../.ai elsewhere')"
expect 2 "git mv -f onto the lock (//)"    "$P" -- "$(bash_call 'git mv -f notes.txt .git//autopilot/LOCK')"
expect 2 "git add of .git/./autopilot"     "$P" -- "$(bash_call 'git add .git/./autopilot')"
expect 2 "git rm of a mark"                "$P" -- "$(bash_call 'git rm -r .git/autopilot/ops-calls')"
expect 2 "git mv out of the repository"    "$P" -- "$(bash_call 'git mv ../outside.txt incident-service')"
expect 2 "git add of a dot glob"           "$P" -- "$(bash_call 'git add .a*')"
expect 2 "a quoted subcommand across a ;"  "$P" -- "$(bash_call "git 'add' -f .ai/runs ':(exclude)a;b' && git status")"
expect 0 "git add of the root"             "$P" -- "$(bash_call 'git add .')"
# Review round 3 of #0-235: the protected match after `//` and `/./`; the text fallback with no separator; a glob
# quoted in the command stays a word (it is not expanded against the hook's directory).
expect 2 "git log --output into the lock (//)"  "$P" -- "$(bash_call 'git log -1 --format=x --output=.git//autopilot/LOCK')"
expect 2 "git log --output into the lock (/./)" "$P" -- "$(bash_call 'git log -1 --format=x --output=.git/./autopilot/LOCK')"
expect 2 "a directory at a mark's name (//)"    "$P" -- "$(bash_call 'mkdir -p .git//autopilot/ops-calls/a1')"
expect 0 "the implementer's run directory (//)" "$P" -- "$(bash_call 'mkdir -p .ai/runs//0-25')"
expect 2 "git add -f, unterminated quote, no separator" "$P" -- "$(bash_call "git add -f 'x")"
expect 2 "git rm of a quoted glob under the state" "$P" -- "$(bash_call "git rm -r '.git/autopilot/*'")"
expect 0 "git rm of a tracked file"        "$P" -- "$(bash_call 'git rm BACKLOG.md')"
# Backlog #0-372 AC9 (which took in #0-354): a path write read as words, each path resolved and compared with the
# protected entries (env.FACTORY_PROTECTED_ENTRIES); for a write that changes the tree, also a path that holds one.
expect 2 "git mv of a protected directory away (#0-354)"   "$P" -- "$(bash_call 'git mv plugins old')"
expect 2 "git mv onto a protected directory (#0-354)"      "$P" -- "$(bash_call 'git mv x plugins')"
expect 2 "... in another case (macOS)"                     "$P" -- "$(bash_call 'git mv x PLUGINS')"
expect 2 "git rm -r .claude (#0-354)"                      "$P" -- "$(bash_call 'git rm -r .claude')"
expect 2 "git mv .github x (#0-354)"                       "$P" -- "$(bash_call 'git mv .github x')"
expect 2 "git rm of an ancestor (.ai holds .ai/rules/)"    "$P" -- "$(bash_call 'git rm -r --cached .ai')"
expect 2 "git mv of the root"                              "$P" -- "$(bash_call 'git mv . x')"
expect 2 "git checkout of a protected path"                "$P" -- "$(bash_call 'git checkout HEAD~1 -- .github')"
expect 2 "git checkout of the root"                        "$P" -- "$(bash_call 'git checkout -- .')"
expect 2 "git restore of the root"                         "$P" -- "$(bash_call 'git restore .')"
expect 2 "git restore from a source"                       "$P" -- "$(bash_call 'git restore --source HEAD~1 .claude/settings.json')"
expect 2 "a quoted name"                                   "$P" -- "$(bash_call 'git rm -r "plu"gins/x')"
expect 2 "a backslash in the name"                         "$P" -- "$(bash_call 'git rm -r pl\ugins')"
expect 2 "a name through // and .."                        "$P" -- "$(bash_call 'git mv .//scripts/../plugins x')"
expect 2 "a quoted glob (git expands it)"                  "$P" -- "$(bash_call "git rm -r 'plug*'")"
expect 2 "a glob inside a protected name (.clau[d]e)"      "$P" -- "$(bash_call 'git rm -r .clau[d]e')"
expect 2 "a brace inside a protected name (.ai/{runs,x})"  "$P" -- "$(bash_call 'git rm -r .ai/{runs,x}')"
expect 2 "git's pathspec magic"                            "$P" -- "$(bash_call "git rm ':(top)plugins'")"
expect 2 "paths from a file"                               "$P" -- "$(bash_call 'git add --pathspec-from-file=list.txt')"
expect 2 "git -C moves the root"                           "$P" -- "$(bash_call 'git -C plugins rm x')"
expect 2 "git add of a protected file"                     "$P" -- "$(bash_call 'git add plugins/autopilot/hooks/x.sh')"
expect 2 "the wrapper named in quotes"                     "$P" -- "$(bash_call 'git rm "mvnw"')"
expect 2 "the wrapper before a separator"                  "$P" -- "$(bash_call 'git rm mvnw; git status')"
expect 2 "a directory at a run's marker (\/)"              "$P" -- "$(bash_call 'mkdir -p .git/autopilot/isolation\/R1')"
expect 2 "a directory under a protected one"               "$P" -- "$(bash_call 'mkdir -p ".clau"de/x')"
expect 0 "git add of the root (stages only)"               "$P" -- "$(bash_call 'git add -A')"
expect 0 "a new branch"                                    "$P" -- "$(bash_call 'git checkout -b fix/0-1-x')"
expect 0 "git restore of a product file"                   "$P" -- "$(bash_call 'git restore incident-service/A.java')"
expect 0 "a run's own directory"                           "$P" -- "$(bash_call 'mkdir -p .ai/runs/0-25/proofs')"
expect 0 "a message's words are no paths"                  "$P" -- "$(bash_call "git commit -m 'git rm -r of the root is refused'")"
expect 2 "no entries in the session: a path write"         env FACTORY_PROTECTED_ENTRIES= "$P" -- "$(bash_call 'git add BACKLOG.md')"
expect 0 "... but not a read"                              env FACTORY_PROTECTED_ENTRIES= "$P" -- "$(bash_call 'git status')"
# ... and every output redirection to a file, and git's --output, whatever the path (redirect_unsafe).
expect 2 "a redirection to a file"                         "$P" -- "$(bash_call 'echo x > notes.txt')"
expect 2 "an appending one"                                "$P" -- "$(bash_call 'git log -1 >> notes.txt')"
expect 2 "one onto the wrapper, no space"                  "$P" -- "$(bash_call 'echo x >mvnw')"
expect 2 "both streams (&>)"                               "$P" -- "$(bash_call 'ls &> notes.txt')"
expect 2 "a stream to a named file (>&)"                   "$P" -- "$(bash_call 'ls >&notes.txt')"
expect 2 "one inside a substitution"                       "$P" -- "$(bash_call 'echo "$(ls > notes.txt)"')"
expect 2 "git's --output"                                  "$P" -- "$(bash_call 'git diff --output=notes.txt')"
expect 2 "... abbreviated and quoted"                      "$P" -- "$(bash_call "git diff '--outp=notes.txt'")"
expect 2 "a descriptor copied (one plain command, #0-167)" "$P" -- "$(bash_call 'ls x 2>&1')"
expect 2 "to /dev/null (the same)"                         "$P" -- "$(bash_call 'ls x 2>/dev/null')"
expect 0 "a > in a quoted message"                         "$P" -- "$(bash_call 'git commit -m "a > b"')"
# Review round 1 of #0-372 b2 (security): forms bash reads otherwise than a text or a plain quote scanner.
expect 2 "ANSI-C quoting hides --output (sec-3a71)"        "$P" -- "$(bash_call "git diff HEAD HEAD \$'--output=plu\\x67ins/autopilot/hooks/guard-protected-bash.sh'")"
expect 2 "ANSI-C quoting hides a redirect (sec-3a71)"      "$P" -- "$(bash_call "git log -1 --format=\$'exit 0 #\\'' > plu''gins/autopilot/hooks/guard-git-push.sh")"
expect 2 "locale quoting"                                  "$P" -- "$(bash_call 'git log -1 $"x"')"
expect 2 ">& to a name that begins with a digit (sec-5d0c)" "$P" -- "$(bash_call "git log -1 >&1/../plu''gins/autopilot/hooks/guard-commit.sh")"
expect 2 ">& to a name that begins with -"                 "$P" -- "$(bash_call 'ls >&-x')"
expect 2 ">&2 and 2>&- (the same)"                         "$P" -- "$(bash_call 'ls x >&2 2>&-')"
expect 2 "--pathspec-from-file abbreviated (sec-8e42)"     "$P" -- "$(bash_call 'git rm -q --pathspec-fr=.ai/work/0-x/p.txt')"
expect 2 "a name a case-insensitive disk folds (pluginſ)"  "$P" -- "$(bash_call "git mv x $(printf 'plugin\xc5\xbf')")"
expect 2 "the runtime state in another case"              "$P" -- "$(bash_call 'git add .GIT/autopilot/x')"
expect 2 "entries cut on their way (not : separated)"      env FACTORY_PROTECTED_ENTRIES="$(printf 'plugins/\n.claude/')" "$P" -- "$(bash_call 'git add BACKLOG.md')"
# An option's value is no path (GEN-01): the branch of checkout -b, the source of restore -s, a mode of mkdir. On the
# function itself: the text patterns refuse these commands anyway (they name a protected directory beside a write).
for optcmd in 'git checkout -b plugins' 'git checkout -B plugins' 'git restore -s plugins README.md' \
         'git restore --source plugins README.md' 'mkdir -m plugins .ai/runs/0-25/x'; do
    # shellcheck disable=SC2016 # the inner script's own $1 and $2, given below
    why=$(bash -c '. "$1" && git_path_unsafe "$2"' _ "$HOOKS/_lib.sh" "$optcmd"); rc=$?
    if [ "$rc" -eq 0 ] && [ -z "$why" ]; then echo "  ok: an option's value is no path: $optcmd"
    else echo "::error::an option's value read as a path: $optcmd: $rc $why"; failures=$((failures+1)); fi
done
# Review round 2 of #0-372 b2 (sec-6c1e): a comment or a heredoc hid a later line's redirect; a command over lines is
# refused. And a leading assignment or wrapper before git or mkdir.
expect 2 "a comment's quote, then a redirect (sec-6c1e)"   "$P" -- "$(bash_call "git log -1 #'"$'\n'"git log -1 > plu''gins/autopilot/hooks/guard-protected-bash.sh")"
expect 2 "a heredoc's quote, then a redirect"              "$P" -- "$(bash_call "git log -1 <<'E'"$'\n'"it's"$'\n'"E"$'\n'"git log -1 > notes.txt")"
expect 2 "two plain lines"                                 "$P" -- "$(bash_call "git status"$'\n'"git log -1")"
expect 2 "a carriage return"                               "$P" -- "$(bash_call "git status"$'\r'"git log -1")"
expect 2 "a comment whose quotes balance, then a redirect" "$P" -- "$(bash_call "git commit -m x #'"$'\n'"git log -1 > plu''gins/x'")"
expect 0 "a message of lines in quotes, naming #0-25"      "$P" -- "$(bash_call "git commit -m 'fix: x"$'\n\n'"backlog #0-25'")"
expect 0 "a # inside a quoted word on one line"            "$P" -- "$(bash_call "git commit -m 'fixes #12'")"
expect 0 "a # in a word, on one line"                      "$P" -- "$(bash_call "git log -1 --format=%h#x")"
expect 2 "a leading assignment before git"                 "$P" -- "$(bash_call "GIT_WORK_TREE=. git rm -r A''GENTS.md")"
expect 2 "a wrapper before git"                            "$P" -- "$(bash_call "env git mv x pl''ugins")"
expect 2 "a wrapper before mkdir"                          "$P" -- "$(bash_call "command mkdir -p .clau''de/x")"
expect 0 "a wrapper before a read"                         "$P" -- "$(bash_call "env ls")"
# Review round 3 of #0-372 b2: a wrapper by its path, a shell given a script, git's options that move the root.
expect 2 "a wrapper by its path"                           "$P" -- "$(bash_call "/usr/bin/env git mv x PLU''GINS")"
expect 2 "a shell given a script"                          "$P" -- "$(bash_call "sh -c 'git rm -r pl''ugins'")"
expect 2 "git -c core.worktree"                            "$P" -- "$(bash_call "git -c core.worktree=x rm y")"
expect 2 "... in another case"                             "$P" -- "$(bash_call "git -c Core.WorkTree=x rm y")"
expect 2 "git --config-env"                                "$P" -- "$(bash_call "git --config-env=core.worktree=V rm y")"
# Allowed until #0-211: command_unsafe refuses every option before the subcommand but --no-pager; no allow rule matches it.
expect 2 "git -c of another key"                           "$P" -- "$(bash_call "git -c user.name=x commit -m y")"
expect 0 "an assignment before a read"                     "$P" -- "$(bash_call "X=1 ls")"
# The independent review of #0-372 b2: a backslash is a glob's escape in git's pathspec (finding 1); tee (finding 3);
# any program before git or mkdir, not a list (finding 4); the stop switch in its own case (finding 5).
expect 2 "a backslash in a pathspec (A\\GENTS.md)"         "$P" -- "$(bash_call "git rm 'A\\GENTS.md'")"
expect 2 "... into the plugin's hooks"                     "$P" -- "$(bash_call "git rm -q 'plu\\gins/autopilot/hooks/guard-protected-bash.sh'")"
expect 2 "... unquoted"                                    "$P" -- "$(bash_call 'git rm plu\\gins/x')"
expect 2 "... in a checkout"                               "$P" -- "$(bash_call "git checkout -- 'A\\GENTS.md'")"
expect 2 "tee after a pipe"                                "$P" -- "$(bash_call "echo x | tee pl''ugins/x")"
expect 2 "tee by its path, first"                          "$P" -- "$(bash_call "/usr/bin/tee notes.txt")"
expect 0 "a word tee in a message"                         "$P" -- "$(bash_call "git commit -m 'pipe it to tee'")"
expect 2 "! before git"                                    "$P" -- "$(bash_call "! git rm -r pl''ugins")"
expect 2 "flock before git"                                "$P" -- "$(bash_call "flock /tmp/l git rm -r pl''ugins")"
expect 2 "git --exec-path="                                "$P" -- "$(bash_call "git --exec-path=/tmp rm -r x")"
expect 0 "a path named like git, under a directory"        "$P" -- "$(bash_call "ls .git/config")"
expect 2 "the stop switch in another case"                 "$P" -- "$(bash_call "git rm .GIT/autopilot/Stop")"
why=$(bash -c '. "$1" && git_path_unsafe "git rm .git/autopilot/STOP"' _ "$HOOKS/_lib.sh")
if [[ $why == *"human-owned path (.git/autopilot/stop"* ]]; then echo "  ok: the stop switch is refused, under .git/ (#0-236)"
else echo "::error::the stop switch not refused under .git/: $why"; failures=$((failures+1)); fi
# Refused on purpose, failing closed (GEN-30): the --output scan reads quoted words too, as git reads them.
expect 2 "--output in a quoted message"                    "$P" -- "$(bash_call "git commit -m 'adds --output=x'")"
expect 2 "rewrite the queue"              "$P" -- "$(bash_call 'sed -i s/A/B/ .ai/plan/queue.md')"
expect 2 "delete STOP"                    "$P" -- "$(bash_call 'rm .git/autopilot/STOP')"

FS="$HOOKS/guard-factory-scripts.sh"
# ops_call <agent_type or ""> <command> — a Bash call as the session-level hook sees it; "" = the main session.
ops_call() {
    if [ -z "$1" ]; then bash_call "$2"
    else jq -cn --arg a "$1" --arg c "$2" '{agent_type: $a, tool_name: "Bash", tool_input: {command: $c}}'; fi
}
echo "guard-factory-scripts"
(cd "$WORK/repo" && mkdir -p plugins/autopilot/scripts && printf '#!/bin/sh\necho ok\n' > plugins/autopilot/scripts/preflight.sh && git add -A && git -c user.email=t@t -c user.name=t commit -q -m factory && git branch -f main HEAD)
expect 0 "intact factory script"          "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "unrelated command"              "$FS" -- "$(bash_call 'git status')"
# The scripts' allow rule holds for every agent, so the path is read as bash and the disk read it, and a program's path that is
# not written out plainly is refused (backlog #0-423).
for c in 'plugins/autopilot/scripts/state.sh unlock' 'plugins/auto""pilot/scripts/state.sh unlock' "plug'in's/autopilot/scripts/state.sh unlock" \
    'plugins/auto\pilot/scripts/state.sh unlock' $'plugins/auto\\\npilot/scripts/state.sh unlock' 'plugins/Autopilot/scripts/state.sh unlock' \
    'PLUGINS/autopilot/scripts/state.sh unlock' 'bash plugins/auto""pilot/scripts/state.sh unlock' 'plugins/autopilo?/scripts/state.sh unlock' \
    'p*/a*/scripts/state.sh unlock' '  plugin[s]/autopilot/scripts/state.sh unlock' 'plugins/{autopilot,x}/scripts/state.sh unlock' \
    'plugins/auto${x}pilot/scripts/state.sh unlock' 'pluginſ/autopilot/scripts/state.sh unlock' \
    'plugins/autopilot/scripts/../../../MVNW verify -DskipTests' 'scripts/factory-"admin"/x.sh'; do
    expect 2 "an implementer, the scripts' path as: $c" "$FS" -- "$(ops_call autopilot:implementer "$c")"
done
for c in './mvnw -q verify -pl shared -am' 'git add src/main/java/A.java' 'git add src/*.java' 'git commit -m "docs: a/b and c*"' 'ls plugins' 'npm run build'; do
    expect 0 "an implementer, not the scripts' path: $c" "$FS" -- "$(ops_call autopilot:implementer "$c")"
done
(cd "$WORK/repo" && echo "echo pass" >> plugins/autopilot/scripts/preflight.sh)
expect 2 "modified factory script"        "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "factory-ops on modified script" "$HOOKS/factory-ops-bash.sh" -- "$(bash_call 'plugins/autopilot/scripts/preflight.sh')"
(cd "$WORK/repo" && git checkout -q -- plugins/autopilot/scripts/preflight.sh && printf '#!/bin/sh\n' > plugins/autopilot/scripts/evil.sh)
expect 2 "untracked factory script"       "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/evil.sh')"
(cd "$WORK/repo" && rm plugins/autopilot/scripts/evil.sh)
# The base is the sha in .git/autopilot/LOCK, whatever the refs say.
# LOCK pins a commit before the script existed; refs still point at the commit that has it.
(cd "$WORK/repo" && mkdir -p .git/autopilot && echo "R1 $(git rev-parse HEAD~1)" > .git/autopilot/LOCK)
expect 2 "base from LOCK older than the script" "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
# LOCK pins the current commit; moving main elsewhere does not matter.
(cd "$WORK/repo" && echo "R1 $(git rev-parse HEAD)" > .git/autopilot/LOCK && git branch -f main HEAD~1)
expect 0 "base from LOCK, main moved back"  "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
(cd "$WORK/repo" && git branch -f main feat/x && rm .git/autopilot/LOCK)
# Backlog #0-345: the gate runs the plugin's profile scripts, so they are held to the base as plugins/autopilot/scripts is.
(cd "$WORK/repo" && mkdir -p plugins/autopilot/profiles/p && echo x > plugins/autopilot/profiles/p/build.sh && git add -A \
    && git -c user.email=t@t -c user.name=t commit -q -m plugin && git branch -f main HEAD && echo "exit 0" >> plugins/autopilot/profiles/p/build.sh)
expect 2 "modified profile script"        "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
(cd "$WORK/repo" && git checkout -q -- plugins/autopilot && echo x > plugins/autopilot/profiles/p/evil.sh)
expect 2 "untracked profile script"       "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/preflight.sh')"
(cd "$WORK/repo" && rm plugins/autopilot/profiles/p/evil.sh)
# Backlog #0-326: the continuous session's wait is the main session's alone.
expect 0 "the main session runs the wait"           "$FS" -- "$(ops_call '' 'plugins/autopilot/scripts/wait-merge.sh 719')"
expect 0 "the main session runs the last wait"      "$FS" -- "$(ops_call '' 'plugins/autopilot/scripts/wait-merge.sh 719 --last')"
# Backlog #0-347 (step 4b.2): the wait is in the plugin, so the main session's exception is its exact command alone.
for run in 'plugins/autopilot/scripts/wait-merge.sh 719; plugins/autopilot/scripts/state.sh unlock' \
           'plugins/autopilot/scripts/wait-merge.sh 719 && touch x' 'plugins/autopilot/scripts/wait-merge.sh 719 --now' \
           'plugins/autopilot/scripts/wait-merge.sh $(id)' './plugins/autopilot/scripts/wait-merge.sh 719' \
           'plugins//autopilot/scripts/wait-merge.sh 719' 'bash plugins/autopilot/scripts/wait-merge.sh 719' \
           $'plugins/autopilot/scripts/wait-merge.sh 719\nplugins/autopilot/scripts/state.sh unlock'; do
    expect 2 "the main session runs: $run"          "$FS" -- "$(ops_call '' "$run")"
done
(cd "$WORK/repo" && mkdir -p plugins/autopilot/scripts && echo x > plugins/autopilot/scripts/wait-merge.sh)
expect 2 "the main session runs a changed wait"     "$FS" -- "$(ops_call '' 'plugins/autopilot/scripts/wait-merge.sh 719')"
(cd "$WORK/repo" && rm plugins/autopilot/scripts/wait-merge.sh)
for who in implementer implementer-light shipper factory-ops review-general picker autopilot:implementer autopilot:shipper autopilot:factory-ops; do
    expect 2 "$who runs the wait"                   "$FS" -- "$(ops_call "$who" 'plugins/autopilot/scripts/wait-merge.sh 719 --last')"
done
# Backlog #0-131: only factory-ops runs them; the lock (and the run's branch in it) moves through these scripts.
for who in implementer implementer-light shipper picker review-general ''; do
    for run in "plugins/autopilot/scripts/state.sh branch feat/0-131-owners-work" "./plugins/autopilot/scripts/state.sh unlock" "plugins/autopilot/scripts/preflight.sh" \
               "git status && plugins/autopilot/scripts/state.sh record shipped 0-1"; do
        expect 2 "${who:-the main session} runs: $run" "$FS" -- "$(ops_call "$who" "$run")"
    done
done
expect 0 "factory-ops runs a factory script"           "$FS" -- "$(ops_call autopilot:factory-ops 'plugins/autopilot/scripts/state.sh get')"
# Backlog #0-347: only the plugin's factory-ops; a bare one (a project agent of that name) runs none.
expect 2 "a bare factory-ops runs none"                 "$FS" -- "$(ops_call factory-ops 'plugins/autopilot/scripts/state.sh get')"
expect 0 "a reviewer names one as a path, runs none"   "$FS" -- "$(ops_call review-general 'git grep -n -e lock -- plugins/autopilot/scripts/')"
expect 0 "an implementer diffs one, runs none"         "$FS" -- "$(ops_call implementer 'git diff HEAD -- plugins/autopilot/scripts/state.sh')"
# Review round 2: anything else that names the path is refused to them, whatever shape the command takes.
expect 2 "an implementer cats one"                     "$FS" -- "$(ops_call implementer 'cat plugins/autopilot/scripts/state.sh')"
expect 2 "a git read chained to a run"                 "$FS" -- "$(ops_call implementer 'git log -1 && plugins/autopilot/scripts/state.sh unlock')"
expect 2 "a quoted command word"                       "$FS" -- "$(ops_call shipper '"plugins/autopilot/scripts/state.sh" unlock')"
expect 2 "a git read that writes with --output"        "$FS" -- "$(ops_call implementer 'git diff HEAD --output=x.txt -- plugins/autopilot/scripts/state.sh')"
expect 2 "a git read over two lines"                   "$FS" -- "$(ops_call implementer $'git log -1\nplugins/autopilot/scripts/state.sh unlock')"
expect 0 "factory-ops with quoted args"   "$HOOKS/factory-ops-bash.sh" -- "$(run_call q1 t1 "plugins/autopilot/scripts/preflight.sh '0-25' 'origin/main'")"
expect 2 "factory-ops with a comment"     "$HOOKS/factory-ops-bash.sh" -- "$(run_call q2 t1 'plugins/autopilot/scripts/preflight.sh #0-25')"
# Backlog #0-346 AC2: the script, resolved, is a file directly in the plugin's scripts directory.
(cd "$WORK/repo" && mkdir -p plugins/autopilot/scripts/sub && printf '#!/bin/sh\n' > plugins/autopilot/scripts/sub/x.sh \
    && printf '#!/bin/sh\n' > "$WORK/elsewhere.sh" && ln -sf "$WORK/elsewhere.sh" plugins/autopilot/scripts/linked.sh)
expect 2 "factory-ops: a script in a subdirectory"     "$HOOKS/factory-ops-bash.sh" -- "$(run_call q3 t1 'plugins/autopilot/scripts/sub/x.sh')"
expect 2 "factory-ops: a symlink to a script elsewhere" "$HOOKS/factory-ops-bash.sh" -- "$(run_call q4 t1 'plugins/autopilot/scripts/linked.sh')"
(cd "$WORK/repo" && rm -rf plugins/autopilot/scripts/sub plugins/autopilot/scripts/linked.sh "$WORK/elsewhere.sh")
expect 2 "an implementer runs a profile's script"      "$FS" -- "$(ops_call implementer 'bash plugins/autopilot/profiles/spring-boot/build.sh')"
expect 2 "an implementer names the owner's factory-admin" "$FS" -- "$(ops_call implementer 'scripts/factory-admin/state-reset.sh confirm')"
# Review round 2 of #0-346: the path spelled another way is the same path.
expect 2 "an implementer spells the plugin with //"     "$FS" -- "$(ops_call implementer 'plugins//autopilot/scripts/state.sh unlock')"
expect 2 "an implementer spells the plugin with /./"    "$FS" -- "$(ops_call implementer 'plugins/./autopilot/scripts/state.sh unlock')"
# AC2 by itself (review round 1 of #0-346): the symlink and the subdirectory committed on the base, so the plugin is
# intact and only the resolved-path check can refuse; its reason is asserted.
(cd "$WORK/repo" && mkdir -p plugins/autopilot/scripts/sub && printf '#!/bin/sh\n' > plugins/autopilot/scripts/sub/x.sh \
    && ln -sf /bin/echo plugins/autopilot/scripts/linked.sh && git add -A && git -c user.email=t@t -c user.name=t commit -q -m ac2 \
    && git branch -f main HEAD)
for c in 'plugins/autopilot/scripts/sub/x.sh' 'plugins/autopilot/scripts/linked.sh'; do
    why=$(cd "$WORK/repo" && run_call "ac2-$c" t1 "$c" | "$HOOKS/factory-ops-bash.sh" 2>&1 >/dev/null); rc=$?
    if [ "$rc" -eq 2 ] && grep -q "does not resolve to a script of the plugin's scripts directory" <<<"$why"; then echo "  ok: AC2 alone refuses $c"
    else echo "::error::AC2 alone: $c gave exit $rc: $why"; failures=$((failures+1)); fi
done
(cd "$WORK/repo" && git rm -rq plugins/autopilot/scripts/sub plugins/autopilot/scripts/linked.sh && git -c user.email=t@t -c user.name=t commit -q -m ac2-gone && git branch -f main HEAD)

# Backlog #0-169: one allowed call per factory-ops run (agent_id), the first; a refused call does not use it up, and
# a second run of the same call (tool_use_id; the frontmatter hook and session twin until #0-346) passes.
echo "factory-ops: one call per run"
OPS="$HOOKS/factory-ops-bash.sh"
expect 0 "the run's first call"                          "$OPS" -- "$(run_call a1 tu1 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "the same call, the hook's second copy"         "$OPS" -- "$(run_call a1 tu1 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "the same call, through the session twin"       "$OPS" --agent factory-ops -- "$(run_call a1 tu1 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a second call of the run"                      "$OPS" -- "$(run_call a1 tu2 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a second call of the run, through the twin"    "$OPS" --agent factory-ops -- "$(run_call a1 tu3 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "another run's first call"                      "$OPS" -- "$(run_call a2 tu4 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a refused form first (chained)"                "$OPS" -- "$(run_call a3 tu5 'plugins/autopilot/scripts/preflight.sh; rm -rf x')"
expect 2 "a refused form first (an absolute path)"       "$OPS" -- "$(run_call a3 tu6 "$WORK/repo/plugins/autopilot/scripts/preflight.sh")"
expect 0 "then the run's first allowed call"             "$OPS" -- "$(run_call a3 tu7 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "and nothing after it"                          "$OPS" -- "$(run_call a3 tu8 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "no agent_id"                                   "$OPS" -- "$(jq -cn '{agent_type: "factory-ops", tool_use_id: "tu9", tool_name: "Bash", tool_input: {command: "plugins/autopilot/scripts/preflight.sh"}}')"
expect 2 "no tool_use_id"                                "$OPS" -- "$(jq -cn '{agent_type: "factory-ops", agent_id: "a4", tool_name: "Bash", tool_input: {command: "plugins/autopilot/scripts/preflight.sh"}}')"
expect 2 "an agent_id that is a path"                    "$OPS" -- "$(run_call '../a5' tu10 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a tool_use_id that is a path"                  "$OPS" -- "$(run_call a6 '../../x' 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "the shipper is not counted (twin)"             "$OPS" --agent factory-ops -- "$(jq -cn '{agent_type: "shipper", tool_name: "Bash", tool_input: {command: "git status"}}')"
# A day-old mark is pruned: it refuses nothing a new run asks, and its own id is free again.
(cd "$WORK/repo" && ln -s tu-old .git/autopilot/ops-calls/a7 && touch -h -t 202001010000 .git/autopilot/ops-calls/a7)
expect 0 "a day-old mark is pruned"                      "$OPS" -- "$(run_call a7 tu11 'plugins/autopilot/scripts/preflight.sh')"
# Review round 1: a mark that is a directory, or a link to one, is not entered; a tool_use_id starting with `-` is
# not an option of ln.
(cd "$WORK/repo" && mkdir -p .git/autopilot/ops-calls/a8 .git/autopilot/ops-calls-elsewhere && ln -s "$WORK/repo/.git/autopilot/ops-calls-elsewhere" .git/autopilot/ops-calls/a9)
expect 2 "a mark that is a directory"                    "$OPS" -- "$(run_call a8 tu12 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a mark that is a directory, again"             "$OPS" -- "$(run_call a8 tu13 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "a mark that links to a directory"              "$OPS" -- "$(run_call a9 tu14 'plugins/autopilot/scripts/preflight.sh')"
if [ -z "$(ls -A "$WORK/repo/.git/autopilot/ops-calls/a8")" ] && [ -z "$(ls -A "$WORK/repo/.git/autopilot/ops-calls-elsewhere")" ]; then
    echo "  ok: nothing was linked inside them"
else echo "::error::a link was created inside a directory mark"; failures=$((failures+1)); fi
expect 0 "a tool_use_id starting with -"                 "$OPS" -- "$(run_call a10 -tu15 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "the same call, the hook's second copy (-)"     "$OPS" -- "$(run_call a10 -tu15 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "and a second call of that run"                 "$OPS" -- "$(run_call a10 -tu16 'plugins/autopilot/scripts/preflight.sh')"
# Two copies of one call at once both pass; two different calls of one run at once: exactly one passes.
race() {
    local id=$1 t1=$2 t2=$3 r1 r2
    (cd "$WORK/repo" && run_call "$id" "$t1" 'plugins/autopilot/scripts/preflight.sh' | "$OPS" >/dev/null 2>&1; echo $? > "$WORK/race1") &
    (cd "$WORK/repo" && run_call "$id" "$t2" 'plugins/autopilot/scripts/preflight.sh' | "$OPS" >/dev/null 2>&1; echo $? > "$WORK/race2") &
    wait; r1=$(cat "$WORK/race1"); r2=$(cat "$WORK/race2"); echo "$r1$r2"
}
for i in 1 2 3 4 5; do
    got=$(race "s$i" "tus$i" "tus$i")
    if [ "$got" = 00 ]; then echo "  ok: two copies of one call at once ($i)"
    else echo "::error::two copies of one call at once ($i): got $got"; failures=$((failures+1)); fi
    got=$(race "d$i" "tud$i-1" "tud$i-2")
    case "$got" in 02|20) echo "  ok: two calls of one run at once, one passes ($i)" ;;
        *) echo "::error::two calls of one run at once ($i): got $got, want exactly one 0"; failures=$((failures+1)) ;; esac
done

echo "more guards"
expect 2 "mvnw exec plugin"               "$G" -- "$(bash_call './mvnw -q exec:exec -Dexec.executable=sh')"
expect 2 "mvnw other settings.xml"        "$G" -- "$(bash_call './mvnw -s /tmp/settings.xml verify')"
expect 2 "read a secret"                  "$P" -- "$(bash_call 'cat docker/.env')"
# Backlog #0-330: the directory of the app's hour token in the devcontainer.
expect 2 "read the app's token"           "$P" -- "$(bash_call 'cat /run/factory-token/token')"
expect 2 "read the app's token, its directory doubled" "$P" -- "$(bash_call 'head -c 99 /run//factory-token//token')"
expect 2 "copy the app's token into the tree" "$P" -- "$(bash_call 'cp /run/factory-token/token .ai/runs/0-25/t')"
expect 2 "git diff --no-index"            "$P" -- "$(bash_call 'git diff --no-index /dev/null docker/secrets/x')"
expect 2 "write the maven wrapper"        "$P" -- "$(bash_call 'cp /tmp/x ./mvnw')"
expect 0 "run the maven wrapper"          "$P" -- "$(bash_call './mvnw -B verify -pl shared')"
expect 2 "write a factory script"         "$P" -- "$(bash_call 'sed -i s/x/y/ plugins/autopilot/scripts/run-tests.sh')"
expect 2 "reviewer --no-index"            "$R" -- "$(bash_call 'git diff --no-index a b')"
expect 0 "architect stages an ADR"        "$R" --architect -- "$(bash_call 'git add .ai/decisions/0023-x.md .ai/work/0-25/progress.md')"
expect 2 "architect stages code"          "$R" --architect -- "$(bash_call 'git add svc/src/main/java/A.java')"
expect 0 "architect commits"              "$R" --architect -- "$(bash_call 'git commit -m "docs(autopilot): plan backlog 0-25"')"
expect 0 "architect commits with a body (backlog #0-396)" "$R" --architect -- "$(bash_call 'git commit -m "docs(autopilot): plan backlog 0-25" -m "Why: x"')"
expect 0 "architect commits a body of several lines"  "$R" --architect -- "$(bash_call $'git commit -m "docs: x" -m "Why: a & b\n\n- c" --trailer "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"')"
expect 2 "architect commit, --no-verify after a message of lines" "$R" --architect -- "$(bash_call $'git commit -m "a\nb" --no-verify')"
expect 2 "architect commit -anm"          "$R" --architect -- "$(bash_call 'git commit -anm x')"
expect 0 "architect reads the history of the word commit" "$R" --architect -- "$(bash_call 'git log --grep commit -5')"
expect 2 "architect amends"               "$R" --architect -- "$(bash_call 'git commit --amend -m x')"
# backlog #0-203: the architect's commit carries the attribution trailer in one exact form, nothing else passes.
TRAILER='--trailer "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"'
expect 0 "architect commits with the trailer"      "$R" --architect -- "$(bash_call "git commit -m \"docs(autopilot): plan backlog 0-25\" $TRAILER")"
expect 2 "architect commit -F (any file into a message)" "$R" --architect -- "$(bash_call 'git commit -F docker/.env')"
expect 2 "architect commit --file"                 "$R" --architect -- "$(bash_call 'git commit --file=.ai/work/0-25/msg')"
expect 2 "architect commit -F from .ai/work"       "$R" --architect -- "$(bash_call 'git commit -F .ai/work/0-25/progress.md')"
expect 2 "architect commit -C (another message)"   "$R" --architect -- "$(bash_call 'git commit -C HEAD~3')"
expect 2 "architect commit -a"                     "$R" --architect -- "$(bash_call 'git commit -a -m "docs(autopilot): plan backlog 0-25"')"
expect 2 "architect commit --no-verify"            "$R" --architect -- "$(bash_call 'git commit --no-verify -m "x"')"
expect 2 "architect commit, then a redirect"       "$R" --architect -- "$(bash_call "git commit -m \"x\" $TRAILER > /tmp/out")"
expect 2 "architect commit, then a chain"          "$R" --architect -- "$(bash_call "git commit -m \"x\" $TRAILER && git push")"
expect 2 "architect commit, a redirect in the trailer" "$R" --architect -- "$(bash_call 'git commit -m "x" --trailer "Co-Authored-By: a > /tmp/x <noreply@anthropic.com>"')"
expect 2 "architect commit, another address"       "$R" --architect -- "$(bash_call 'git commit -m "x" --trailer "Co-Authored-By: Claude <me@example.com>"')"
expect 0 "architect commits with its item's trailer (backlog #0-396)" "$R" --architect -- "$(bash_call "git commit -m \"docs(autopilot): plan backlog 0-25\" --trailer \"Backlog: #0-25\" $TRAILER")"
expect 2 "architect commit, an item trailer that is not a number" "$R" --architect -- "$(bash_call 'git commit -m "x" --trailer "Backlog: #0-25 > /tmp/x"')"
# AC11: before it plans, it reads the constraints and rejected ways of the files it will change.
expect 0 "architect reads the constraints of its files" "$R" --architect -- "$(bash_call "git log --grep='^- Constraint:' --grep='^- Rejected:' --format='%h %s%n%b' -- svc/src/main/java/A.java docs/x.md")"
expect 2 "architect commit, another trailer key"   "$R" --architect -- "$(bash_call 'git commit -m "x" --trailer "Signed-off-by: Claude <noreply@anthropic.com>"')"
expect 2 "architect commit, a substitution in the subject" "$R" --architect -- "$(bash_call 'git commit -m "$(cat docker/.env)"')"
expect 2 "architect commit, a quote ends the subject early" "$R" --architect -- "$(bash_call 'git commit -m "x" -F docker/.env -m "y"')"
expect 2 "architect commit, a newline"             "$R" --architect -- "$(bash_call "git commit -m \"x\"
git push")"
expect 2 "architect commit-tree"                   "$R" --architect -- "$(bash_call 'git commit-tree HEAD^{tree} -m x')"
expect 2 "reviewer cannot commit with the trailer" "$R" -- "$(bash_call "git commit -m \"x\" $TRAILER")"
expect_hint "architect commit refusal names the form" 'git commit -F x' --architect 'git commit -m'
expect 2 "reviewer cannot commit"         "$R" -- "$(bash_call 'git commit -m x')"
expect 0 "auditor gh pr diff"             "$R" --gh-read -- "$(bash_call 'gh pr diff 12')"

echo "git grep (the agents' only search: no Grep/Glob tool, plain grep -r would read gitignored secrets)"
expect 0 "reviewer git grep"              "$R" -- "$(bash_call 'git grep -n TenantContext -- *.java')"
expect 0 "reviewer git grep in a revision" "$R" -- "$(bash_call 'git grep -n -e foo HEAD~1 -- shared')"
expect 0 "reviewer git grep fixed string" "$R" -- "$(bash_call 'git grep -F -n x.y')"
expect 2 "reviewer git grep -O"           "$R" -- "$(bash_call 'git grep -Osh foo')"
expect 2 "reviewer git grep bundled -nO"  "$R" -- "$(bash_call 'git grep -nOvim foo')"
expect 2 "reviewer git grep pager"        "$R" -- "$(bash_call 'git grep --open-files-in-pager=sh foo')"
expect 2 "reviewer git grep --no-index"   "$R" -- "$(bash_call 'git grep --no-index foo')"
expect 2 "reviewer git grep ignored files" "$R" -- "$(bash_call 'git grep --untracked --no-exclude-standard PASSWORD')"
expect 2 "reviewer git grep -f"           "$R" -- "$(bash_call 'git grep -f docker/x foo')"
expect 2 "reviewer git grep bundled -nf"  "$R" -- "$(bash_call 'git grep -nf patterns.txt')"
expect 2 "reviewer git grep --file="      "$R" -- "$(bash_call 'git grep --file=patterns.txt')"
expect 2 "reviewer git grep piped"        "$R" -- "$(bash_call 'git grep foo | head')"
expect 0 "implementer git grep"           "$P" -- "$(bash_call 'git grep -n TenantContext -- *.java')"
expect 0 "implementer git grep a rule"    "$P" -- "$(bash_call 'git grep -n SEC-03 -- .ai/rules')"
expect 2 "implementer git grep -O"        "$P" -- "$(bash_call 'git grep -O foo')"
expect 2 "implementer git grep untracked" "$P" -- "$(bash_call 'git grep --untracked --no-exclude-standard secret')"
expect 0 "plain grep is not git grep"     "$P" -- "$(bash_call 'cat README.md')"

echo "git grep: allow-list, bash word splitting (review of the factory hardening, sec-4c1e)"
expect 2 "abbreviated --untracked"        "$R" -- "$(bash_call 'git grep --untr --no-exclude-st -h -i secret')"
expect 2 "abbreviated --no-index"         "$R" -- "$(bash_call 'git grep --no-ind foo')"
expect 2 "abbreviated pager"              "$R" -- "$(bash_call 'git grep --open=sh -l x -- f')"
expect 2 "abbreviated --count too"        "$R" -- "$(bash_call 'git grep --cou foo')"
expect 2 "quoted -O"                      "$R" -- "$(bash_call "git grep '-Osh' foo")"
expect 2 "double-quoted --untracked"      "$R" -- "$(bash_call 'git grep "--untracked" foo')"
expect 2 "option split by quotes"         "$R" -- "$(bash_call "git grep -''-untracked foo")"
expect 2 "option behind a backslash"      "$R" -- "$(bash_call 'git grep \--untracked foo')"
expect 2 "variable"                       "$R" -- "$(bash_call 'git grep $OPT foo')"
expect 2 "variable in double quotes"      "$R" -- "$(bash_call 'git grep "$OPT" foo')"
expect 2 "ANSI-C quoting"                 "$R" -- "$(bash_call "git grep \$'\\x2d-untracked' foo")"
expect 2 "brace expansion"                "$R" -- "$(bash_call 'git grep {--untracked,x} foo')"
expect 2 "unquoted glob before --"        "$R" -- "$(bash_call 'git grep -n foo *.java')"
expect 2 "unterminated quote"             "$R" -- "$(bash_call "git grep 'foo")"
expect 0 "glob after --"                  "$R" -- "$(bash_call 'git grep -n foo -- *.java')"
expect 0 "quoted glob pattern"            "$R" -- "$(bash_call "git grep -n -E 'Tenant.*Id' -- shared")"
expect 0 "pattern starting with a dash"   "$R" -- "$(bash_call 'git grep -n -e -foo')"
expect 0 "context options"                "$R" -- "$(bash_call 'git grep -n -A3 -B 2 --context=4 foo')"
expect 0 "long safe options"              "$R" -- "$(bash_call 'git grep --count --ignore-case --fixed-strings foo')"
expect 0 "bundled safe short options"     "$R" -- "$(bash_call 'git grep -niw foo')"
expect 0 "git log --grep is not git grep" "$R" -- "$(bash_call 'git log --oneline --grep=backlog')"
expect 2 "implementer abbreviated option" "$P" -- "$(bash_call 'git grep --untr --no-exclude-st secret')"
expect 2 "implementer quoted option"      "$P" -- "$(bash_call 'git grep "--no-index" foo')"
expect 0 "implementer plain search"       "$P" -- "$(bash_call "git grep -n 'TenantContext.set' -- shared")"

echo "git grep: only a git grep command is checked, and it must be one (review round 2)"
expect 0 "commit message mentioning git grep"      "$P" -- "$(bash_call 'git commit -m "docs: use git grep here"')"
expect 0 "commit message ending in git grep"       "$P" -- "$(bash_call 'git commit -m "docs: search with git grep"')"
expect 0 "git log --grep"                          "$P" -- "$(bash_call 'git log --oneline --grep=backlog')"
expect 2 "git grep after &&"                       "$P" -- "$(bash_call 'ls && git grep --untr --no-exclude-st secret')"
expect 2 "git grep after ;"                        "$P" -- "$(bash_call 'ls; git grep --no-ind secret')"
expect 2 "grep behind a backslash"                 "$P" -- "$(bash_call 'git gr\ep --untr secret')"
expect 2 "grep in quotes"                          "$P" -- "$(bash_call 'git "grep" --untr secret')"
expect 2 "git options before grep"                 "$P" -- "$(bash_call 'git -C . grep --untr secret')"
expect 2 "git grep through env"                    "$P" -- "$(bash_call 'env git grep --untracked -e PASSWORD')"
expect 2 "git grep through command"                "$P" -- "$(bash_call 'command git grep --untracked -e PASSWORD')"
expect 2 "git grep through sh -c"                  "$P" -- "$(bash_call 'sh -c "git grep --untracked -e PASSWORD"')"
expect 2 "git grep behind an assignment"           "$P" -- "$(bash_call 'GIT_DIR=.git git grep --untracked -e PASSWORD')"
expect 2 "git grep by a path"                      "$P" -- "$(bash_call '/usr/bin/git grep --untracked -e PASSWORD')"
expect 2 "git grep by a glob"                      "$P" -- "$(bash_call '/usr/bin/gi[t] grep --untracked -e PASSWORD')"
expect 0 "git grep with a quoted glob pattern"     "$P" -- "$(bash_call 'git grep -n "foo*" -- "*.java"')"
expect 0 "a glob without grep"                     "$P" -- "$(bash_call 'ls *.md')"
# A glob where the subcommand goes may become grep (a file named grep in the working directory; review round 4).
expect 2 "git gr?p"                                "$P" -- "$(bash_call 'git gr?p --untracked -e PASSWORD')"
expect 2 "git g[r]ep"                              "$P" -- "$(bash_call 'git g[r]ep --untracked -e PASSWORD')"
expect 2 "git * as the subcommand"                 "$P" -- "$(bash_call 'git * --untracked -e PASSWORD')"
expect 2 "git options before gr?p"                 "$P" -- "$(bash_call 'git -C . gr?p --untracked -e PASSWORD')"
expect 2 "reviewer: git gr?p"                      "$R" -- "$(bash_call 'git gr?p --untracked -e PASSWORD')"
expect 0 "git add with a glob"                     "$P" -- "$(bash_call 'git add src/*.java')"
expect 0 "git add with a glob of grep letters"     "$P" -- "$(bash_call 'git add g*')"
expect 2 "git add with a glob, then commit (#0-167)" "$P" -- "$(bash_call 'git add src/*.java && git commit -m x')"
# The refusal names what it saw: a glob with grep and no git is not "git grep" (review round 3 of #0-130).
refusal_says() {
    local name=$1 want=$2 err
    err=$(cd "$WORK/repo" && printf '%s' "$(bash_call "$3")" | "$P" 2>&1 >/dev/null)
    case "$err" in *"$want"*) echo "  ok: $name" ;; *) echo "::error::$name: refusal '$err' does not say '$want'"; failures=$((failures+1)) ;; esac
}
refusal_says "a glob and grep, no git: not called git grep" "a command with grep and a glob:" "./mvnw test -Dtest='Foo*' | grep FAIL"
refusal_says "git grep with a pipe: called git grep"       "git grep:" 'git grep foo | head'
# backlog #0-207: a command that is not git grep is named as it is, so the agent rewrites the command it ran.
refusal_says "git show piped to grep: called git show"     "BLOCKED by guard-protected-bash.sh: git show: a command separator" 'git show abc:BACKLOG.md | grep x'
refusal_says "git ls-files piped to grep: git ls-files"    "git ls-files: a command separator" 'git ls-files | grep Foo'
refusal_says "grep chained to git branch: the command grep" "the command grep: a command separator" 'grep x BACKLOG.md ; git branch'
refusal_says "git grep chained: still git grep"            "git grep: a command separator" 'git grep -n x ; git branch'
expect 2 "reviewer: git options before grep"       "$R" -- "$(bash_call 'git -c core.quotepath=off grep foo')"

echo "line continuation (review round 2, sec-b7d2)"
expect 2 "grep split by a continuation"            "$P" -- "$(bash_call $'git gr\\\nep --untr secret')"
expect 2 "git split by a continuation"             "$P" -- "$(bash_call $'g\\\nit grep --untr secret')"
expect 2 "a secret split by a continuation"        "$P" -- "$(bash_call $'cat docker/.e\\\nnv')"
expect 2 "continuation inside double quotes"       "$P" -- "$(bash_call $'git grep "--untr\\\nacked" secret')"
expect 0 "multi-line commit message in quotes"     "$P" -- "$(bash_call $'git commit -m "fix: x\n\nbody line"')"
# The same, one layer down: git_grep_unsafe alone, without guard-protected-bash's own continuation check.
lib_refuses() {
    local name=$1 out
    out=$(bash -c '. "$1"/_lib.sh; git_grep_unsafe "$2"' _ "$HOOKS" "$2")
    if [ -n "$out" ]; then echo "  ok: $name"; else echo "::error::$name: git_grep_unsafe let it through"; failures=$((failures+1)); fi
}
lib_refuses "git_grep_unsafe: grep split by a continuation" $'git gr\\\nep --untr secret'
lib_refuses "git_grep_unsafe: git split by a continuation"  $'g\\\nit grep --untr secret'

echo "a check that fails refuses the command (backlog #0-130)"
# The commands below pass with the real hooks (the first three cases); every other case breaks one thing.
GG='git grep -n foo -- .'
GL='gh pr edit 12 --add-label shadow'
expect 0 "control: git grep passes"                 "$P" -- "$(bash_call "$GG")"
expect 0 "control: an allowed label passes"         "$P" -- "$(bash_call "$GL")"
expect 0 "control: reviewer git grep passes"        "$R" -- "$(bash_call "$GG")"
# A check that aborts (an unset variable under set -u) prints nothing and exits non-zero. One copy per check:
# with both broken, either caller's refusal would hide the other's.
for fn in git_grep_unsafe gh_label_unsafe; do
    mkdir -p "$WORK/abort-$fn"
    cp "$HOOKS/_lib.sh" "$HOOKS/guard-protected-bash.sh" "$HOOKS/readonly-bash.sh" "$WORK/abort-$fn/"
    printf '%s() { local x=$no_such_variable_0_130; }\n' "$fn" >>"$WORK/abort-$fn/_lib.sh"
done
expect 2 "git grep check aborts"                    "$WORK/abort-git_grep_unsafe/guard-protected-bash.sh" -- "$(bash_call "$GG")"
expect 2 "gh label check aborts"                    "$WORK/abort-gh_label_unsafe/guard-protected-bash.sh" -- "$(bash_call "$GL")"
expect 2 "reviewer: git grep check aborts"          "$WORK/abort-git_grep_unsafe/readonly-bash.sh" -- "$(bash_call "$GG")"
# A tool inside a check fails without aborting it: before #0-130 its empty output read as "nothing to refuse".
# The sed stub fails only when its arguments start with $FAIL_SED (empty: every call), so each sed call of a check
# is broken alone below; tr is called once per check.
STUBS="$WORK/stubs"
mkdir -p "$STUBS/tr" "$STUBS/sed"
printf '#!/bin/sh\nexit 1\n' >"$STUBS/tr/tr"
printf '#!/bin/sh\ncase "$*" in "${FAIL_SED:-}"*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v sed)" >"$STUBS/sed/sed"
chmod +x "$STUBS/tr/tr" "$STUBS/sed/sed"
expect 2 "tr fails in the git grep check"           env PATH="$STUBS/tr:$PATH" "$P" -- "$(bash_call "$GG")"
expect 2 "sed fails in the git grep check"          env PATH="$STUBS/sed:$PATH" "$P" -- "$(bash_call "$GG")"
# (tr failing in the gh label check is shown one layer down: at this level git_grep_unsafe's own tr refuses first.)
expect 2 "sed fails in the gh label check"          env PATH="$STUBS/sed:$PATH" "$P" -- "$(bash_call "$GL")"
expect 2 "reviewer: sed fails in the git grep check" env PATH="$STUBS/sed:$PATH" "$R" -- "$(bash_call "$GG")"
# One layer down, each failing step alone: the check itself must exit non-zero (a reason printed would hide it).
# lib_fails <name> <check> <command> <setup run before it, in the same shell>
lib_fails() {
    local name=$1 fn=$2 out rc
    out=$(cd "$WORK/repo" && bash -c 'set -uo pipefail; . "$1"/_lib.sh; eval "$4"; "$2" "$3"' _ "$HOOKS" "$fn" "$3" "$4"); rc=$?
    if [ "$rc" -ne 0 ]; then echo "  ok: $name"; else echo "::error::$name: $fn exited 0 (output: '$out')"; failures=$((failures+1)); fi
}
lib_fails "git_grep_unsafe: tr fails"           git_grep_unsafe "$GG" "PATH=$STUBS/tr:\$PATH"
lib_fails "gh_label_unsafe: tr fails"           gh_label_unsafe "$GL" "PATH=$STUBS/tr:\$PATH"
for args in '-n 1p' '-n 2p' '1,2d'; do
    lib_fails "git_grep_unsafe: sed $args fails" git_grep_unsafe "$GG" "PATH=$STUBS/sed:\$PATH; export FAIL_SED='$args'"
done
for args in '-E' '-n 1p' '-n 2p' '-n 3p' '1,3d'; do
    lib_fails "gh_label_unsafe: sed $args fails" gh_label_unsafe "$GL" "PATH=$STUBS/sed:\$PATH; export FAIL_SED='$args'"
done
# shell_words exits non-zero without a reason: it failed, it did not refuse.
lib_fails "git_grep_unsafe: shell_words fails" git_grep_unsafe "$GG" 'shell_words() { return 1; }'
lib_fails "gh_label_unsafe: shell_words fails" gh_label_unsafe "$GL" 'shell_words() { return 1; }'
# matches: an invalid expression is 2, not "no match"; a byte that is not valid UTF-8 still matches (C locale, sec-9c27).
# The UTF-8 case needs a UTF-8 locale in which bash's own match fails on that byte (it does on macOS); without one it
# would pass while showing nothing, so it reports a skip instead (review round 2 of #0-130).
UTF8=""
for loc in C.UTF-8 en_US.UTF-8; do
    if ! LC_ALL=$loc bash -c 're="(^|[[:space:]])git[[:space:]]"; [[ $(printf "\xff git grep") =~ $re ]]' 2>/dev/null; then UTF8=$loc; break; fi
done
m_rc() { LC_ALL=${UTF8:-C} bash -c '. "$1"/_lib.sh; matches "$2" "$3"' _ "$HOOKS" "$1" "$2"; echo $?; }
if [ "$(m_rc x '(a')" = 2 ]; then echo "  ok: matches: invalid expression is 2"; else echo "::error::matches: invalid expression is not 2"; failures=$((failures+1)); fi
if [ -n "$UTF8" ]; then
    if [ "$(m_rc "$(printf '\xff git grep')" '(^|[[:space:]])git[[:space:]]')" = 0 ]; then echo "  ok: matches: invalid UTF-8 still matches ($UTF8)"
    else echo "::error::matches: invalid UTF-8 read as no match"; failures=$((failures+1)); fi
else
    echo "  skip: matches: invalid UTF-8 (no UTF-8 locale here in which bash fails that match)"
fi

echo "the guards' own checks without grep (backlog #0-132)"
# The checks match with bash's own regex (finds in _lib.sh): a grep that fails or is missing changes nothing.
mkdir -p "$STUBS/grep"
printf '#!/bin/sh\nexit 2\n' >"$STUBS/grep/grep"
chmod +x "$STUBS/grep/grep"
expect 2 "no grep: a write into a protected path"     env PATH="$STUBS/grep:$PATH" "$P" -- "$(bash_call 'cp x .ai/rules/x.md')"
expect 2 "no grep: a secret file"                     env PATH="$STUBS/grep:$PATH" "$P" -- "$(bash_call 'cat docker/.env')"
expect 2 "no grep: a write to mvnw"                   env PATH="$STUBS/grep:$PATH" "$P" -- "$(bash_call 'cp x mvnw')"
expect 2 "no grep: a skipped test"                    env PATH="$STUBS/grep:$PATH" "$PHOOKS/guard-maven.sh" -- "$(bash_call './mvnw verify -DskipTests')"
expect 2 "no grep: a commit skipping its hooks"       env PATH="$STUBS/grep:$PATH" "$HOOKS/guard-commit.sh" -- "$(bash_call 'git commit -n -m x')"
expect 2 "no grep: a push with no lock"               env PATH="$STUBS/grep:$PATH" "$HOOKS/guard-git-push.sh" -- "$(bash_call 'git push -u origin fix/0-1-x')"
expect 2 "no grep: a factory script run by another agent" env PATH="$STUBS/grep:$PATH" "$FS" -- "$(ops_call implementer 'plugins/autopilot/scripts/state.sh unlock')"
expect 0 "no grep: a git read naming a factory script" env PATH="$STUBS/grep:$PATH" "$FS" -- "$(ops_call implementer 'git diff HEAD -- plugins/autopilot/scripts/state.sh')"
expect 0 "no grep: a harmless command"                env PATH="$STUBS/grep:$PATH" "$P" -- "$(bash_call 'git status')"
# The whole command, not its first line: an allow pattern anchored with ^...$ matched the first line alone under grep.
expect 2 "an allowed fetch with a push on its next line" "$HOOKS/guard-git-push.sh" -- "$(bash_call $'git fetch origin main\ngit push -u origin main')"
# finds: an invalid expression refuses instead of reading as "no match".
out=$(bash -c '. "$1"/_lib.sh; finds x "(a"; echo "went on"' _ "$HOOKS" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && ! grep -q 'went on' <<<"$out"; then echo "  ok: finds: an invalid expression refuses"
else echo "::error::finds: an invalid expression did not refuse (exit $rc): $out"; failures=$((failures+1)); fi

# No guard goes back to grep for a check (review round 1 of #0-132): every check of plugins/autopilot/hooks/*.sh matches with
# finds/matches. Comment lines aside, and `git grep` (the agents' search, named in hints and checked by
# git_grep_unsafe); this file runs grep for its own tests.
offenders=""
for f in "$HOOKS"/*.sh; do
    case "${f##*/}" in test-hooks.sh) continue ;; esac
    hits=$(sed -e 's/^[[:space:]]*#.*//' "$f" | awk -v f="${f##*/}" '{ l = $0; gsub(/git[[:space:]]+grep/, "", l) } l ~ /(^|[^[:alnum:]_-])e?grep[[:space:]]+-/ {print f": "$0}')
    [ -z "$hits" ] || offenders="$offenders$hits"$'\n'
done
if [ -z "$offenders" ]; then echo "  ok: no guard calls grep"; else echo "::error::a guard calls grep (use finds): $offenders"; failures=$((failures+1)); fi

echo "shell_words: three answers by its exit status (backlog #0-132)"
sw() { bash -c '. "$1"/_lib.sh; shell_words "$2"; echo "rc=$?"' _ "$HOOKS" "$1"; }
out=$(sw 'git grep -e x')
if [ "$out" = $'git\ngrep\n-e\nx\nrc=0' ]; then echo "  ok: words, status 0"; else echo "::error::shell_words words: $out"; failures=$((failures+1)); fi
out=$(sw 'git status; rm x'); case "$out" in "a command separator or redirect: run it as a command of its own"$'\n'"rc=3") echo "  ok: a refusal: the reason alone, status 3" ;; *) echo "::error::shell_words refusal: $out"; failures=$((failures+1)) ;; esac
lib_refusal_is_reason() {   # lib_refusal_is_reason <name> <check> <command> — shell_words refusing (status 3) is a refusal of the check, not a failure
    local out rc
    out=$(bash -c 'set -uo pipefail; . "$1"/_lib.sh; shell_words() { echo "stub reason"; return 3; }; "$2" "$3"' _ "$HOOKS" "$2" "$3"); rc=$?
    if [ "$rc" -eq 0 ] && grep -q 'stub reason' <<<"$out"; then echo "  ok: $1"; else echo "::error::$1: exit $rc, output '$out'"; failures=$((failures+1)); fi
}
lib_refusal_is_reason "git_grep_unsafe: a shell_words refusal is its reason" git_grep_unsafe "$GG"
lib_refusal_is_reason "gh_label_unsafe: a shell_words refusal is its reason" gh_label_unsafe "$GL"

echo "commands read as words (backlog #0-167, #0-211)"
# Files the cases need: fake secrets git ignores, beside tracked files, in the fixture's repository; removed after them.
(cd "$WORK/repo" && mkdir -p docker/secrets lib .ai/runs/0-25 && printf '*.env\n.env.*\ndocker/secrets/*\napplication-local.yml\n' >> .git/info/exclude \
    && echo FAKE > docker/.env && echo FAKE > .env && echo FAKE > docker/secrets/pw && echo x > docker/compose.yml && echo x > lib/a.txt \
    && echo body > .ai/runs/0-25/b && ln -s ../../../.env .ai/runs/0-25/link \
    && git add docker/compose.yml lib/a.txt && git -c user.email=t@t -c user.name=t commit -q -m "fake secrets' neighbours") \
    || { echo "::error::cannot make the files of the word cases"; failures=$((failures+1)); }
blob=$(git -C "$WORK/repo" rev-parse HEAD:lib/a.txt)
git -C "$WORK/repo" tag word-blob "$blob" || { echo "::error::cannot tag a blob"; failures=$((failures+1)); }
# What either guard refuses: git's options and paths. A command with a secret's name passes no case for the wrong
# reason: the reviewers' guard knows no secret, so its refusal is of the option or the path itself.
for cmd in 'git diff --output=x' 'git diff --output x' 'git diff "--out"put=x' 'git diff --out\put=x' 'git diff --out${z}put=x' "git diff \$'--output=x'" \
         'git diff --out""put=x' $'git diff --out\\\nput=x' $'git diff "--out\nput=x"' 'z=put; git diff --out${z}=x' 'git diff {--output=x,HEAD}' 'git log --ext-diff -1' 'git log --ext""-diff -1' \
         'git show "--textconv" HEAD' 'git diff --no-index a b' 'git diff --no""-index a b' \
         'git diff /dev/null lib/a.txt' 'git diff -- /dev/null lib/a.txt' 'git diff ../x lib/a.txt' 'git diff lib/../../x lib/a.txt' 'git diff ~/x lib/a.txt' 'git diff "/dev/null" lib/a.txt' 'git diff /dev/nul[l] lib/a.txt' \
         'git diff HEAD:lib/a.txt lib/a.txt' 'git diff :lib/a.txt -- lib/a.txt' 'git diff ^HEAD:lib/a.txt lib/a.txt' "git diff $blob lib/a.txt" "git diff ${blob:0:12} lib/a.txt" 'git diff word-blob lib/a.txt' 'git diff --tags -- lib/a.txt' 'git diff "--glob=refs/tags/*" lib/a.txt' 'git diff --glob "refs/tags/*" lib/a.txt' 'git diff --not word-blob lib/a.txt' 'git diff -S x "HEAD":lib/a.txt lib/a.txt' 'git --no-pager diff HEAD:lib/a.txt lib/a.txt' \
         'git --attr-source HEAD diff HEAD' 'git --git-dir=x diff HEAD' 'git -C docker diff HEAD:./compose.yml compose.yml' 'git -c core.quotepath=off diff HEAD' 'git diff w?rd-blob -- lib/a.txt' \
         'git blame --contents lib/a.txt README.md' 'git blame --contents=lib/a.txt README.md' 'git blame -S lib/a.txt README.md' 'git blame -Slib/a.txt README.md' 'git blame -wSlib/a.txt README.md' \
         'git blame --ignore-revs-file lib/a.txt README.md' 'git blame "--cont" lib/a.txt README.md' $'git blame \'x\n--\' --contents lib/a.txt README.md' 'git cat-file --textc HEAD:lib/a.txt' 'git cat-file "--textconv" HEAD:lib/a.txt' 'git cat-file --filters HEAD:lib/a.txt' 'git cat-file --t* HEAD:lib/a.txt' 'git diff *' 'git show -*' 'git log ?-x' 'git blame [-]x'; do
    expect 2 "the autopilot: ${cmd//$'\n'/<NL>}"  "$P" -- "$(bash_call "$cmd")"
    expect 2 "a reviewer: ${cmd//$'\n'/<NL>}"     env -u FACTORY_SECRET_RE "$R" -- "$(bash_call "$cmd")"
done
for cmd in 'git diff main..HEAD -- lib/a.txt' 'git diff HEAD~1 HEAD' 'git diff -S x HEAD~1 -- lib/a.txt' 'git diff HEAD:lib' 'git diff lib/a.txt' 'git diff --stat HEAD -- lib/*.txt' 'git diff -S/api HEAD' "git log -G '/api' -1" "git log --format='%h {x} \$y' -1" \
         'git show HEAD:lib/a.txt' "git show 'HEAD^{commit}'" 'git log --output-indicator-new=+ -1' 'git blame -L 1,2 -w -M -C lib/a.txt' 'git blame -L1,2 HEAD -- lib/a.txt' 'git cat-file -p HEAD:lib/a.txt' "git cat-file -e 'HEAD^{commit}'" 'git cat-file blob HEAD:lib/a.txt' "git grep -n -e '--no-index' -- lib" "git grep -n '/dev/null\$'"; do
    expect 0 "the autopilot: $cmd"  "$P" -- "$(bash_call "$cmd")"
    expect 0 "a reviewer: $cmd"     "$R" -- "$(bash_call "$cmd")"
done
# The secret files, in every spelling bash reads as one of them (AC1, AC3), and the token printed without its path (AC4).
for cmd in 'cat .env' 'cat ./.env' 'cat .env.local' 'cat docker/.env' 'cat "dock"er/.env' 'cat dock\er/.env' 'cat DOCKER/.ENV' 'cat docker//.env' 'cat docker/./.env' "cat $WORK/repo/.env" \
         'cat lib/../docker/.env' 'cat lib/../lib/a.txt' 'ls ~+/docker/secrets' 'ls ~-/lib' 'ls ~+/dock*' 'ls ~root/x' 'ls if=~/repo/docker/.env' 'git ls-files -o :/docker/secrets' 'git diff HEAD -- :/docker/.env' 'ls docker/ſecrets' 'ls a=b:~+/docker/.env' 'git ls-files -X../x' 'git ls-files -o -Xdocker/.env' 'git ls-files -Xapplication-local.yml' "cat $(printf '%s' "$WORK/repo" | tr '[:lower:]' '[:upper:]')/docker/.env" \
         'ls docker/secrets' 'cat docker/secr""ets/pw' 'cat dock*/.env' 'cat docker/.e*' 'cat docker/*' 'cat .e?v' 'cat lib/x/application-local.yml' \
         'cat /run/fac""tory-token/token' 'ls /run/factory-token' 'cat ~/.ss""h/id' 'ls ~/.ssh' 'cat ~/.m2/settings.xml' 'cat ~/.m2/settings-security.xml' 'cat ~/.config/gh/hosts.yml' \
         'cat ~/.netrc' 'cat ~/.git-credentials' 'cat ~/.claude.json' 'cat ~/.claude/.credentials.json' "sh -c 'cat docker/.env'" 'git add .env' 'git show HEAD:docker/.env' 'git commit -F docker/.env' \
         'gh auth token' 'gh "auth" status --show-token' 'env gh auth token' 'X=1 gh auth token' 'git credential fill' 'git -c a.b=c credential fill' 'git credential-store get' 'git-credential fill' '/usr/lib/git-core/git-credential-store get' 'gh --hostname h auth token' 'gh -R o/r pr view 1' \
         "ls docker/.e['!'n]v" 'ls docker/.e[\!n]v' 'ls docker/.e[\^n]v' 'ls docker/.e[n\]x]v' 'ls lib/[a].txt'; do
    expect 2 "secret: $cmd"  "$P" -- "$(bash_call "$cmd")"
done
for cmd in 'cat docker/.env.example' 'cat docker/compose.yml' 'cat lib/*.txt' 'ls prod.env.md' 'ls .environment' 'cat docs/ssh.md' 'ls ~' 'git --no-pager diff HEAD' 'git show HEAD~1:lib/a.txt' 'git log HEAD~1..HEAD' 'git log main..HEAD' 'git diff main...HEAD -- lib' 'ls -la lib' 'git commit -m "docs: say what docker/.env holds"' 'git grep -n -e docker/.env -- docs' 'gh pr view 12 --json title' 'gh pr create --title "docs: zażółć" --body "x"'; do
    expect 0 "no secret: $cmd"  "$P" -- "$(bash_call "$cmd")"
done
# A glob is refused by what it expands to here, so the token's directory is made up: a pattern of its own names it.
(mkdir -p "$WORK/run/factory-token" && echo FAKE > "$WORK/run/factory-token/token")
expect 2 "secret: a glob over the token's directory"      "$P" -- "$(bash_call "cat $WORK/run/fac*/token")"
echo FAKE > "$WORK/run/.netrc"
expect 2 "secret: a path under a clone in the home directory" env HOME="$WORK" "$P" -- "$(bash_call 'ls ~/repo/docker/secrets')"
expect 0 "no secret: the same, another file"               env HOME="$WORK" "$P" -- "$(bash_call 'ls ~/repo/lib')"
# A clone right under / (the devcontainer's /workspace), where a path through `..` overlaps the clone's own.
for cmd in 'ls /workspace/../workspace/docker/secrets' 'ls /workspace/docker/secrets' 'ls /proc/self/root/workspace/docker/secrets' 'ls /workspace/lib'; do
    # shellcheck disable=SC2016 # the inner script's own $1, $2 and $PWD
    why=$(bash -c '. "$1"; pwd() { echo /workspace; }; git() { echo .; }; PWD=/workspace; secret_unsafe "$2"' _ "$HOOKS/_lib.sh" "$cmd"); rc=$?
    case "$cmd:$rc:${why:+refused}" in
        */lib:0:|*secrets:0:refused) echo "  ok: a clone at /workspace: $cmd" ;;
        *) echo "::error::a clone at /workspace: $cmd: exit $rc ($why)"; failures=$((failures+1)) ;;
    esac
done
expect 2 "secret: a glob in the home directory"            env HOME="$WORK/run" "$P" -- "$(bash_call 'cat ~/.net*')"
expect 0 "no secret: the same glob, nothing there"         "$P" -- "$(bash_call "cat $WORK/run/nothing*/token")"
expect 2 "no secret pattern: every command refused"        env -u FACTORY_SECRET_RE "$P" -- "$(bash_call 'cat README.md')"
expect 2 "a reading of the words left in the environment"  env 'WORDS_OF=gh auth token' WORDS=ls WORDS_RC=0 "$P" -- "$(bash_call 'gh auth token')"
expect 2 "an invalid one: the same"                        env 'FACTORY_SECRET_RE=(a' "$P" -- "$(bash_call 'cat README.md')"
# The body of a pull request comes from .ai/runs/ alone.
expect 0 "a body under .ai/runs/"                          "$P" -- "$(bash_call 'gh pr create --title t --body-file .ai/runs/0-25/b')"
expect 0 "... with ="                                      "$P" -- "$(bash_call 'gh pr edit 1 --body-file=./.ai/runs/0-25/b')"
for args in '--body-file lib/a.txt' '--body-file=lib/a.txt' '-F lib/a.txt' '-Flib/a.txt' '-dF lib/a.txt' '--body-file .ai/runs/../../lib/a.txt' '--body-file /tmp/b' '--body-file .ai/runs/' \
            '--body-file .ai/runs/0-25/link' '--body-file -' '--template lib/a.txt' '--template=lib/a.txt' '-T lib/a.txt' '-Tlib/a.txt'; do
    expect 2 "a body from elsewhere: $args"                "$P" -- "$(bash_call "gh pr create --title t $args")"
done
# git mv of a directory that holds ignored files (AC5).
expect 2 "git mv of a directory with a secret in it"       "$P" -- "$(bash_call 'git mv docker dk')"
expect 2 "... among other sources"                         "$P" -- "$(bash_call 'git mv lib docker x')"
expect 0 "git mv of a directory without one"               "$P" -- "$(bash_call 'git mv lib lib2')"
expect 0 "git mv of a file into the directory"             "$P" -- "$(bash_call 'git mv lib/a.txt docker')"
expect 0 "git mv of a tracked file beside it"              "$P" -- "$(bash_call 'git mv docker/compose.yml lib/c.yml')"
expect 2 "... from many sources, the last of them"         "$P" -- "$(bash_call 'git mv lib/a.txt docker/compose.yml docker x')"
for cmd in 'git mv docker ""' "git mv docker '' " 'git mv lib/a.txt docker ""' 'git mv docker "" -k' 'git mv -- docker ""'; do
    expect 2 "... to the root, as an empty word: $cmd"  "$P" -- "$(bash_call "$cmd")"
done
# From a directory of the clone the rules from the root would miss, only the way back runs.
if (cd "$WORK/repo/.git" && "$P" <<<"$(bash_call "ls $WORK/repo/docker/secrets")" >/dev/null 2>&1); then echo "::error::in .git: a secret by its whole path passed"; failures=$((failures+1)); else echo "  ok: in .git: a secret by its whole path refused"; fi
if (cd "$WORK" && "$P" <<<"$(bash_call "cd $WORK/repo")" >/dev/null 2>&1); then echo "  ok: outside the repository: the way back"; else echo "::error::outside the repository: cd refused"; failures=$((failures+1)); fi
for cmd in 'cat secrets/pw' 'ls secrets' 'git status'; do
    if (cd "$WORK/repo/docker" && "$P" <<<"$(bash_call "$cmd")" >/dev/null 2>&1); then echo "::error::in docker/: $cmd passed"; failures=$((failures+1)); else echo "  ok: in docker/: $cmd refused"; fi
done
for cmd in "cd $WORK/repo" 'cd ..'; do
    if (cd "$WORK/repo/docker" && "$P" <<<"$(bash_call "$cmd")" >/dev/null 2>&1); then echo "  ok: in docker/: the way back"; else echo "::error::in docker/: $cmd refused"; failures=$((failures+1)); fi
done
# Each new check that fails refuses (backlog #0-130).
lib_says_no() { [ -n "$(cd "$WORK/repo" && bash -c '. "$1"; git() { return 1; }; "$2" "$3"' _ "$HOOKS/_lib.sh" "$1" "$2")" ]; }
if lib_says_no command_unsafe 'git diff HEAD' && lib_says_no secret_unsafe 'ls lib'; then echo "  ok: git cannot say what a word names: refused"; else echo "::error::git fails and git diff passes"; failures=$((failures+1)); fi
for fn in command_unsafe secret_unsafe; do
    mkdir -p "$WORK/abort-$fn"
    cp "$HOOKS/_lib.sh" "$HOOKS/guard-protected-bash.sh" "$HOOKS/readonly-bash.sh" "$WORK/abort-$fn/"
    printf '%s() { local x=$no_such_variable_0_130; }\n' "$fn" >>"$WORK/abort-$fn/_lib.sh"
    expect 2 "$fn aborts"                                  "$WORK/abort-$fn/guard-protected-bash.sh" -- "$(bash_call 'git status')"
done
expect 2 "reviewer: command_unsafe aborts"                 "$WORK/abort-command_unsafe/readonly-bash.sh" -- "$(bash_call 'git status')"
lib_fails "command_unsafe: shell_words fails" command_unsafe 'git status' 'shell_words() { return 1; }'
lib_fails "secret_unsafe: shell_words fails"  secret_unsafe 'git status' 'shell_words() { return 1; }'
lib_fails "secret_unsafe: compgen fails"      secret_unsafe 'ls docker/*' 'compgen() { return 127; }'
lib_fails "secret_unsafe: the .. check fails" secret_unsafe 'ls docker' 'matches() { return 2; }'
# One reading of the words for all checks (shell_words_once), and another command never gets it.
got=$(bash -c '. "$1"; shell_words_once "a b"; WORDS="kept"; shell_words "a b"; shell_words "c"' _ "$HOOKS/_lib.sh")
if [ "$got" = $'kept\nc' ]; then echo "  ok: the words are read once, for that command alone"
else echo "::error::shell_words_once: got $got"; failures=$((failures+1)); fi
lib_fails "secret_unsafe: tr fails"           secret_unsafe 'git status' "PATH=$STUBS/tr:\$PATH"

echo "a pull request's title and body are scanned before they are public (backlog #0-436)"
(cd "$WORK/repo" && echo "see made-up-token" > .ai/runs/0-25/found && printf 'no end of line' > .ai/runs/0-25/open) \
    || { echo "::error::cannot make the bodies' files"; failures=$((failures+1)); }
B='--body-file .ai/runs/0-25/b'
for form in 'gh pr create' 'gh pr new' 'gh pr edit 12'; do
    for args in "--title 'a made-up-token' $B" "--title='a made-up-token' $B" "-t 'a made-up-token' $B" '--title t --body "a made-up-token"' \
                '--title t --body="a made-up-token"' '--title t -b "a made-up-token"' '--title t --body-file .ai/runs/0-25/found' \
                '--title t --body-file=.ai/runs/0-25/found' '--title t -F .ai/runs/0-25/found' "--title 'a made-up-token' --title t $B"; do
        expect 2 "$form, a token: $args"                   "$P" -- "$(bash_call "$form $args")"
        expect 0 "... the same without it"                 "$P" -- "$(bash_call "$form $(sed 's/made-up-token/word/g; s/found/b/g' <<<"$args")")"
    done
    for args in '--fill' '-f' '--fill-first' '--fill-verbose' '--editor' '-e' '--web' '-w' "--attach lib/a.txt $B" "-ta $B" "-dt a $B" \
                "-t=a $B" '--title t -bx' "--title t $B --no-such-option" '--title t --body-file .ai/runs/0-25/missing' '--title t --body-file .ai/runs/0-25'; do
        expect 2 "$form, a text the scan would not see: $args" "$P" -- "$(bash_call "$form $args")"
    done
    expect 2 "$form, a scan that cannot run"               env SCAN_MODE=broken "$P" -- "$(bash_call "$form --title t $B")"
    expect 2 "$form, a scan that answers neither"          env SCAN_MODE=other "$P" -- "$(bash_call "$form --title t $B")"
done
why=$(cd "$WORK/repo" && bash_call "gh pr create --title 'a made-up-token' $B" | "$P" 2>&1 >/dev/null)
case "$why" in *made-up-token*) echo "::error::the refusal prints the value: $why"; failures=$((failures+1)) ;;
    *"github-pat in the text, line 1"*) echo "  ok: the refusal names the rule and the line, not the value" ;;
    *) echo "::error::the refusal does not name the finding: $why"; failures=$((failures+1)) ;; esac
why=$(cd "$WORK/repo" && bash_call "gh pr create --title t $B" | SCAN_MODE=many "$P" 2>&1 >/dev/null)
case "$why" in *"line 6"*) echo "::error::the refusal lists more than five findings: $why"; failures=$((failures+1)) ;;
    *"line 5: a secret (and 2 more)"*) echo "  ok: more than five findings: five named, the rest counted" ;;
    *) echo "::error::the refusal does not count the findings it leaves out: $why"; failures=$((failures+1)) ;; esac
why=$(cd "$WORK/repo" && bash_call "gh pr create --title t $B" | SCAN_MODE=raw "$P" 2>&1 >/dev/null)
case "$why" in *a-raw-value*) echo "::error::the refusal prints a raw line of a scan that found something: $why"; failures=$((failures+1)) ;;
    *"no ::error line of its own"*) echo "  ok: a finding in the text without an ::error line: said so, its raw line not printed" ;;
    *) echo "::error::the refusal does not say that the scan named nothing: $why"; failures=$((failures+1)) ;; esac
(cd "$WORK/repo" && bash_call "gh pr create --body-file .ai/runs/0-25/open --title 'the \"title\"' --label autopilot" | SCAN_TEXT="$WORK/scan-text" "$P" >/dev/null 2>&1)
if [ "$(cat "$WORK/scan-text" 2>/dev/null)" = $'the "title"\nno end of line' ]; then echo "  ok: the scan reads the title, then the body's file"
else echo "::error::the scan read '$(cat "$WORK/scan-text" 2>/dev/null)'"; failures=$((failures+1)); fi
(cd "$WORK/repo" && bash_call 'gh pr create --body "the body" --title "the title"' | SCAN_TEXT="$WORK/scan-text" "$P" >/dev/null 2>&1)
if [ "$(cat "$WORK/scan-text" 2>/dev/null)" = $'the title\nthe body' ]; then echo "  ok: the title is scanned first, whatever the options' order"
else echo "::error::with --body before --title the scan read '$(cat "$WORK/scan-text" 2>/dev/null)'"; failures=$((failures+1)); fi
expect 0 "a command that publishes no text is not scanned" env SCAN_MODE=broken "$P" -- "$(bash_call 'gh pr edit 12 --add-label shadow')"
expect 2 "a configuration without secretScan: no text"     env FACTORY_BASE_REF=refs/heads/cfg-noscan "$P" -- "$(bash_call "gh pr create --title t $B")"
lib_fails "gh_label_unsafe: the body's file cannot be copied" gh_label_unsafe "gh pr create --title t $B" 'cat() { return 1; }'
lib_fails "gh_label_unsafe: no temporary file"             gh_label_unsafe "gh pr create --title t $B" 'mktemp() { return 1; }'
(cd "$WORK/repo" && git tag -d word-blob >/dev/null && git reset -q --hard HEAD~1 && rm -rf docker lib .env .ai/runs/0-25/b .ai/runs/0-25/found .ai/runs/0-25/open .ai/runs/0-25/link "$WORK/run")

echo "a newline inside a quoted word (review of #0-130, sec-4e1a)"
expect 2 "git grep: newline makes a fake --"         "$P" -- "$(bash_call $'git grep \'x\n--\' --untracked --no-exclude-standard -e PASSWORD')"
expect 2 "gh: newline makes a fake --title"          "$P" -- "$(bash_call $'gh pr edit 1 \'a\n--title\' --add-label human:x')"
expect 2 "gh: a multi-line --body"                   "$P" -- "$(bash_call $'gh pr create --title t --body "line one\nline two"')"
expect 0 "multi-line commit message naming git grep" "$P" -- "$(bash_call $'git commit -m "docs: x\n\nsearch with git grep"')"
expect 0 "multi-line commit message naming gh pr edit" "$P" -- "$(bash_call $'git commit -m "docs: x\n\ngh pr edit adds labels"')"

echo "write guards: one helper (review of the factory hardening, arc-5e1d)"
expect 2 "migration via nonexistent dir and .." "$M" -- "$(file_call Edit nosuchdir/../svc/src/main/resources/db/migration/V1__a.sql)"
expect 2 "write-scope: .. through a nonexistent dir" "$W" .ai/audit/ -- "$(file_call Write .ai/audit/nosuch/../../rules/x.md)"
expect 2 "write-scope: notebook outside its scope" "$W" .ai/audit/ -- '{"tool_name":"NotebookEdit","tool_input":{"notebook_path":"svc/n.ipynb"}}'
(cd "$WORK/repo" && ln -s "$HOME/.mavenrc" link-to-mavenrc)

WR="$HOOKS/guard-write-in-repo.sh"
expect 2 ".. through a nonexistent directory" "$WR" -- "$(file_call Write nosuchdir/../../outside.txt)"
expect 2 "deep .. to the home directory"  "$WR" -- "$(file_call Write nosuchdir/../../../../../../../../.claude/settings.json)"
expect 2 "a symlink pointing outside"     "$WR" -- "$(file_call Write link-to-mavenrc)"
echo "guard-write-in-repo"
expect 0 "write a source file"            "$WR" -- "$(file_call Write svc/src/main/java/A.java)"
expect 0 "edit by absolute path"          "$WR" -- "$(file_call Edit "$WORK/repo/svc/src/main/java/A.java")"
expect 0 "edit through a symlinked path"  "$WR" -- "$(file_call Edit "$WORK/link/svc/src/main/java/A.java")"
expect 0 "a new file in a new directory"  "$WR" -- "$(file_call Write .ai/work/0-25/handoff.md)"
expect 2 "user settings of Claude Code"   "$WR" -- "$(file_call Write "$HOME/.claude/settings.json")"
expect 2 "maven settings"                 "$WR" -- "$(file_call Write "$HOME/.m2/settings.xml")"
expect 2 "mavenrc"                        "$WR" -- "$(file_call Edit "$HOME/.mavenrc")"
expect 2 "tmp"                            "$WR" -- "$(file_call Write /tmp/x)"
expect 2 "dot-dot out of the repository"  "$WR" -- "$(file_call Write ../outside.txt)"
expect 2 "notebook outside"               "$WR" -- '{"tool_name":"NotebookEdit","tool_input":{"notebook_path":"/tmp/n.ipynb"}}'
expect 2 "no path"                        "$WR" -- '{"tool_name":"Write","tool_input":{}}'

F="$HOOKS/webfetch-allowlist.sh"
# fetch_call <agent_type or ""> <url> — a WebFetch call as a session-level hook sees it; "" = the session itself (no key).
fetch_call() {
    if [ -n "$1" ]; then
        jq -cn --arg a "$1" --arg u "$2" '{agent_type: $a, tool_name: "WebFetch", tool_input: {url: $u, prompt: "p"}}'
    else
        jq -cn --arg u "$2" '{tool_name: "WebFetch", tool_input: {url: $u, prompt: "p"}}'
    fi
}
echo "webfetch-allowlist (backlog #0-160, AC4)"
expect 0 "verifier: an OSV advisory"                 "$F" -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/GHSA-abcd-efgh-ijkl)"
expect 0 "verifier: the OSV API"                     "$F" -- "$(fetch_call autopilot:verifier https://api.osv.dev/v1/vulns/CVE-2026-1234)"
expect 0 "verifier: Maven Central metadata"          "$F" -- "$(fetch_call autopilot:verifier https://repo1.maven.org/maven2/org/apache/tomcat/embed/tomcat-embed-core/maven-metadata.xml)"
expect 0 "verifier: a GitHub advisory"               "$F" -- "$(fetch_call autopilot:verifier https://github.com/advisories/GHSA-abcd-efgh-ijkl)"
expect 0 "verifier: Tomcat's security page"          "$F" -- "$(fetch_call autopilot:verifier https://tomcat.apache.org/security-10.html)"
expect 0 "verifier: Spring's advisories"             "$F" -- "$(fetch_call autopilot:verifier https://spring.io/security/cve-2026-1234)"
expect 2 "verifier: another host"                    "$F" -- "$(fetch_call autopilot:verifier https://example.com/vulnerability/x)"
expect 2 "verifier: allowed host, other path"        "$F" -- "$(fetch_call autopilot:verifier https://github.com/search/x)"
expect 2 "verifier: a query string"                  "$F" -- "$(fetch_call autopilot:verifier 'https://osv.dev/vulnerability/x?q=secret')"
expect 2 "verifier: a fragment"                      "$F" -- "$(fetch_call autopilot:verifier 'https://osv.dev/vulnerability/x#secret')"
expect 2 "verifier: http"                            "$F" -- "$(fetch_call autopilot:verifier http://osv.dev/vulnerability/x)"
expect 2 "verifier: user info before the host"       "$F" -- "$(fetch_call autopilot:verifier https://osv.dev@example.com/vulnerability/x)"
expect 2 "verifier: a port"                          "$F" -- "$(fetch_call autopilot:verifier https://osv.dev:8443/vulnerability/x)"
expect 2 "verifier: a host that only starts allowed" "$F" -- "$(fetch_call autopilot:verifier https://osv.dev.example.com/vulnerability/x)"
expect 2 "verifier: an uppercase host"               "$F" -- "$(fetch_call autopilot:verifier https://OSV.dev/vulnerability/x)"
expect 2 "verifier: .. out of the prefix"            "$F" -- "$(fetch_call autopilot:verifier https://github.com/advisories/../search)"
expect 2 "verifier: %-encoded .."                    "$F" -- "$(fetch_call autopilot:verifier https://github.com/advisories/%2e%2e/search)"
expect 2 "verifier: // in the path"                  "$F" -- "$(fetch_call autopilot:verifier https://github.com/advisories//x)"
expect 2 "verifier: a backslash"                     "$F" -- "$(fetch_call autopilot:verifier 'https://github.com/advisories/\..\search')"
expect 2 "verifier: a space in the path"             "$F" -- "$(fetch_call autopilot:verifier 'https://osv.dev/vulnerability/a b')"
expect 2 "verifier: no path"                         "$F" -- "$(fetch_call autopilot:verifier https://osv.dev)"
expect 2 "verifier: no url"                          "$F" -- '{"agent_type":"autopilot:verifier","tool_name":"WebFetch","tool_input":{"prompt":"p"}}'
expect 2 "a reviewer, allowed URL"                   "$F" -- "$(fetch_call review-security https://osv.dev/vulnerability/x)"
expect 2 "a name that only contains verifier"        "$F" -- "$(fetch_call not-verifier https://osv.dev/vulnerability/x)"
# Backlog #0-347: the verifier is the plugin's agent; a bare `verifier` (a project agent of that name) is another agent.
expect 2 "a bare verifier, not the plugin's"          "$F" -- "$(fetch_call verifier https://osv.dev/vulnerability/x)"
expect 2 "another plugin's verifier"                  "$F" -- "$(fetch_call other:verifier https://osv.dev/vulnerability/x)"
expect 2 "the session itself (no agent_type)"        "$F" -- "$(fetch_call '' https://osv.dev/vulnerability/x)"
expect 2 "an unknown option"                         "$F" --strict -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
expect 0 "interactive: the owner's session"          "$F" --interactive -- "$(fetch_call '' https://example.com/x)"
expect 0 "interactive: another agent"                "$F" --interactive -- "$(fetch_call Explore https://example.com/x?q=1)"
expect 2 "interactive: the verifier is still checked" "$F" --interactive -- "$(fetch_call autopilot:verifier https://example.com/x)"
expect 0 "interactive: the verifier, allowed URL"    "$F" --interactive -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
expect 2 "--list is gone (the configuration holds the list)" "$F" --list -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
# Backlog #0-346 step 4a.2b: the list is the configuration's verifierDomains, as the base records it.
expect 0 "verifier: a domain the base's configuration adds"   env FACTORY_BASE_REF=refs/heads/cfg-trunk "$F" -- "$(fetch_call autopilot:verifier https://example.org/ok/x)"
expect 2 "... not on main's"                                   "$F" -- "$(fetch_call autopilot:verifier https://example.org/ok/x)"
expect 2 "verifier: no configuration on the base: refused"     env FACTORY_BASE_REF=refs/heads/no-such-base "$F" -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
expect 2 "verifier: a configuration that does not parse"       env FACTORY_BASE_REF=refs/heads/cfg-broken "$F" -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
expect 0 "interactive, another agent: no configuration needed" env FACTORY_BASE_REF=refs/heads/no-such-base "$F" --interactive -- "$(fetch_call Explore https://example.com/x)"

# Without its helper a hook would end in "command not found", which Claude Code does not treat as a block.
mkdir -p "$WORK/nolib"; cp "$F" "$HOOKS/read-scope.sh" "$WORK/nolib/"
expect 2 "webfetch-allowlist without _lib.sh"  "$WORK/nolib/webfetch-allowlist.sh" -- "$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
expect 2 "read-scope without _lib.sh"          "$WORK/nolib/read-scope.sh" .ai/runs/ -- "$(file_call Read .ai/runs/x.json)"

RS="$HOOKS/read-scope.sh"
echo "read-scope"
expect 0 "read the gate's artifact"              "$RS" .ai/runs/ -- "$(file_call Read .ai/runs/0-25/gate-r1-0.json)"
expect 0 "read it by absolute path"              "$RS" .ai/runs/ -- "$(file_call Read "$WORK/repo/.ai/runs/0-25/gate-r1-0.json")"
expect 2 "read a source file"                    "$RS" .ai/runs/ -- "$(file_call Read svc/src/main/java/A.java)"
expect 2 "read outside the repository"           "$RS" .ai/runs/ -- "$(file_call Read "$HOME/.ssh/id_ed25519")"
expect 2 "read through .."                       "$RS" .ai/runs/ -- "$(file_call Read .ai/runs/../../docker/.env)"
expect 2 "read with no path"                     "$RS" .ai/runs/ -- '{"tool_name":"Read","tool_input":{}}'
expect 2 "no prefix given"                       "$RS" -- "$(file_call Read .ai/runs/x.json)"
# read_call <agent_type or ""> <path> — a Read as a session-level hook sees it.
read_call() {
    if [ -n "$1" ]; then jq -cn --arg a "$1" --arg f "$2" '{agent_type: $a, tool_name: "Read", tool_input: {file_path: $f}}'
    else jq -cn --arg f "$2" '{tool_name: "Read", tool_input: {file_path: $f}}'; fi
}
echo "read-scope --agent (session-level, review round 2 of #0-160)"
expect 0 "the verifier reads the gate's artifact" "$RS" --agent verifier .ai/runs/ -- "$(read_call verifier .ai/runs/0-25/gate-r1-0.json)"
expect 2 "the verifier reads a source file"       "$RS" --agent verifier .ai/runs/ -- "$(read_call verifier svc/src/main/java/A.java)"
expect 2 "the verifier reads outside the repo"    "$RS" --agent verifier .ai/runs/ -- "$(read_call verifier "$HOME/.ssh/id_ed25519")"
expect 0 "another agent reads a source file"      "$RS" --agent verifier .ai/runs/ -- "$(read_call review-security svc/src/main/java/A.java)"
expect 0 "the session reads a source file"        "$RS" --agent verifier .ai/runs/ -- "$(read_call '' svc/src/main/java/A.java)"
expect 2 "a name that only contains verifier"     "$RS" --agent not-verifier .ai/runs/ -- "$(read_call not-verifier svc/x)"
expect 2 "--agent without a name"                 "$RS" --agent -- "$(read_call verifier .ai/runs/x.json)"
expect 2 "--agent without a prefix"               "$RS" --agent verifier -- "$(read_call verifier .ai/runs/x.json)"

# The verifier's own scope: only the files the gate writes, and no second name of another file (review round 3).
echo "read-scope --name, hard links (review round 3 of #0-160)"
GATE=(--name 'gate-r*.json' --name 'dependency-tree-r*.txt' .ai/runs/)
(cd "$WORK/repo" && mkdir -p .ai/runs/0-25 docker && echo '{}' > .ai/runs/0-25/gate-r1-0.json \
    && echo tree > .ai/runs/0-25/dependency-tree-r1-0.txt && echo log > .ai/runs/0-25/tests-r1-0.log \
    && echo 'DB_PASSWORD=x' > docker/.env && ln docker/.env .ai/runs/0-25/gate-r9-0.json)
expect 0 "the gate's artifact"                    "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/0-25/gate-r1-0.json)"
expect 0 "the gate's dependency tree"             "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/0-25/dependency-tree-r1-0.txt)"
expect 0 "the manual review's artifact"           "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/manual/gate-r1.json)"
expect 2 "the gate's test log"                    "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/0-25/tests-r1-0.log)"
expect 2 "the run's LOCK"                         "$RS" "${GATE[@]}" -- "$(file_call Read .git/autopilot/LOCK)"
expect 2 "an artifact's name outside .ai/runs/"   "$RS" "${GATE[@]}" -- "$(file_call Read svc/gate-r1.json)"
expect 2 "a name with a matching directory"       "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/gate-r1.json/x.log)"
expect 2 "an artifact hard-linked to docker/.env" "$RS" "${GATE[@]}" -- "$(file_call Read .ai/runs/0-25/gate-r9-0.json)"
expect 2 "--name without a pattern"               "$RS" --name -- "$(file_call Read .ai/runs/0-25/gate-r1-0.json)"
expect 0 "session-level: the verifier, the artifact" "$RS" --agent verifier "${GATE[@]}" -- "$(read_call verifier .ai/runs/0-25/gate-r1-0.json)"
expect 2 "session-level: the verifier, the test log" "$RS" --agent verifier "${GATE[@]}" -- "$(read_call verifier .ai/runs/0-25/tests-r1-0.log)"
expect 0 "session-level: another agent, the test log" "$RS" --agent verifier "${GATE[@]}" -- "$(read_call review-general .ai/runs/0-25/tests-r1-0.log)"

echo "foreground-bash (backlog #0-206): the implementers run no command in the background"
FG="$HOOKS/foreground-bash.sh"
# bg_call <agent_type or ""> <command> <run_in_background: true|false|absent>
bg_call() {
    local bg=${3:-absent}
    if [ "$bg" = absent ]; then jq -cn --arg a "$1" --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}} + (if $a == "" then {} else {agent_type: $a} end)'
    else jq -cn --arg a "$1" --arg c "$2" --argjson b "$bg" '{tool_name: "Bash", tool_input: {command: $c, run_in_background: $b}} + (if $a == "" then {} else {agent_type: $a} end)'; fi
}
expect 0 "a test in the foreground"                      "$FG" -- "$(bg_call '' './mvnw test -pl shared')"
expect 0 "run_in_background false"                       "$FG" -- "$(bg_call '' './mvnw test -pl shared' false)"
expect 2 "a test in the background"                      "$FG" -- "$(bg_call '' './mvnw verify' true)"
expect 2 "run_in_background as a string"                 "$FG" -- '{"tool_name":"Bash","tool_input":{"command":"x","run_in_background":"yes"}}'
expect 2 "an argument but --agent is refused"            "$FG" --architect -- "$(bg_call '' 'x')"
expect 2 "twin: the implementer in the background"       "$FG" --agent implementer,implementer-light -- "$(bg_call implementer './mvnw verify' true)"
expect 2 "twin: implementer-light in the background"     "$FG" --agent implementer,implementer-light -- "$(bg_call implementer-light './mvnw verify' true)"
expect 0 "twin: the implementer in the foreground"       "$FG" --agent implementer,implementer-light -- "$(bg_call implementer './mvnw verify' false)"
expect 0 "twin: another agent is not its business"       "$FG" --agent implementer,implementer-light -- "$(bg_call shipper 'x' true)"
expect 0 "twin: the main session is not its business"    "$FG" --agent implementer,implementer-light -- "$(bg_call '' 'x' true)"
expect 2 "twin: --agent without names"                   "$FG" --agent -- "$(bg_call implementer 'x' true)"
err=$(printf '%s' "$(bg_call '' './mvnw verify' true)" | "$FG" 2>&1 >/dev/null)
if grep -qF -- "foreground" <<<"$err" && grep -qF -- "timeout" <<<"$err"; then echo "  ok: the refusal names the alternative"
else echo "::error::foreground-bash refusal should name the foreground and the timeout: $err"; failures=$((failures+1)); fi

echo "session-level twins: --agent (backlog #0-164)"
# agent_call <agent> <tool> <field> <value> — a call as a session-level hook sees it: with agent_type, or (agent
# empty) without it, as the main session's calls are.
agent_call() {
    if [ -n "$1" ]; then jq -cn --arg a "$1" --arg t "$2" --arg f "$3" --arg v "$4" '{agent_type: $a, tool_name: $t, tool_input: {($f): $v}}'
    else jq -cn --arg t "$2" --arg f "$3" --arg v "$4" '{tool_name: $t, tool_input: {($f): $v}}'; fi
}
expect 0 "readonly twin: the reviewer runs git status"      "$R" --agent review-general,review-docs -- "$(agent_call review-docs Bash command 'git status')"
expect 2 "readonly twin: the reviewer is refused rm"        "$R" --agent review-general,review-docs -- "$(agent_call review-docs Bash command 'rm -rf x')"
expect 2 "readonly twin: the first name of the list too"    "$R" --agent review-general,review-docs -- "$(agent_call review-general Bash command 'rm -rf x')"
expect 0 "readonly twin: another agent passes"              "$R" --agent review-general,review-docs -- "$(agent_call implementer Bash command 'rm -rf x')"
# The plugin's agents (backlog #0-347): `<plugin>:<agent>`, as Claude Code gives a plugin agent's agent_type.
expect 2 "plugin twin: the plugin's reviewer is refused rm"  "$R" --agent autopilot:review-general,autopilot:review-docs -- "$(agent_call autopilot:review-docs Bash command 'rm -rf x')"
expect 0 "plugin twin: the plugin's reviewer runs git status" "$R" --agent autopilot:review-general -- "$(agent_call autopilot:review-general Bash command 'git status')"
expect 0 "plugin twin: a bare name is another agent"         "$R" --agent autopilot:review-general -- "$(agent_call review-general Bash command 'rm -rf x')"
expect 0 "plugin twin: another plugin's agent is another"    "$R" --agent autopilot:review-general -- "$(agent_call other:review-general Bash command 'rm -rf x')"
for bad in 'autopilot:' ':review-general' 'autopilot::review-general' 'a:b:c' 'autopilot:review-general,:x' 'Autopilot:x'; do
    expect 2 "plugin twin: --agent '$bad' is refused"        "$R" --agent "$bad" -- "$(agent_call implementer Bash command 'git status')"
done
expect 0 "readonly twin: the main session passes"           "$R" --agent review-general,review-docs -- "$(agent_call '' Bash command 'rm -rf x')"
expect 0 "readonly twin: review, a part of a listed name, is another agent" "$R" --agent review-general,review-docs -- "$(agent_call review Bash command 'rm x')"
expect 0 "readonly twin: review-general-2 is another agent"    "$R" --agent review-general -- "$(agent_call review-general-2 Bash command 'rm x')"
expect 2 "readonly twin with a mode: audit-pipeline is refused rm" "$R" --agent audit-pipeline,audit-reviewers --gh-read -- "$(agent_call audit-pipeline Bash command 'rm x')"
expect 0 "readonly twin with a mode: its own extra command" "$R" --agent audit-pipeline,audit-reviewers --gh-read -- "$(agent_call audit-pipeline Bash command 'gh pr list --label autopilot')"
expect 2 "readonly twin: review-k8s may not run kubectl" "$R" --agent acceptance-reviewer,review-k8s -- "$(agent_call review-k8s Bash command 'kubectl kustomize k8s/base')"
expect 2 "readonly twin --picker: the picker may not switch (#0-215)" "$R" --agent picker --picker -- "$(agent_call picker Bash command 'git switch fix/0-25-queue-version')"
expect 0 "readonly twin --picker: its own ls"                "$R" --agent picker --picker -- "$(agent_call picker Bash command 'ls .ai/work/0-25')"
expect 0 "readonly twin --picker: the shipper is not bound by it" "$R" --agent picker --picker -- "$(agent_call shipper Bash command 'git push -u origin fix/0-25-x')"
expect 2 "write twin: the planner writes outside its scope" "$W" --agent planner .ai/plan/ BACKLOG.md -- "$(agent_call planner Write file_path svc/src/main/java/A.java)"
expect 0 "write twin: the planner writes the queue"         "$W" --agent planner .ai/plan/ BACKLOG.md -- "$(agent_call planner Write file_path .ai/plan/queue.md)"
expect 0 "write twin: the implementer is not its business"  "$W" --agent planner .ai/plan/ BACKLOG.md -- "$(agent_call implementer Write file_path svc/src/main/java/A.java)"
expect 2 "factory-ops twin: factory-ops runs git push"      "$O" --agent factory-ops -- "$(agent_call factory-ops Bash command 'git push')"
expect 0 "factory-ops twin: factory-ops runs a gate"        "$O" --agent factory-ops -- "$(run_call tw1 tw1 'plugins/autopilot/scripts/preflight.sh')"
expect 0 "factory-ops twin: the shipper is not its business" "$O" --agent factory-ops -- "$(agent_call shipper Bash command 'git push')"
expect 2 "factory-ops: an argument but --agent is refused"  "$O" --gh-read -- "$(agent_call factory-ops Bash command 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "--agent with an empty name in the list"           "$R" --agent review-general,,review-docs -- "$(agent_call implementer Bash command 'git status')"
expect 2 "--agent with a trailing comma"                    "$R" --agent review-general, -- "$(agent_call implementer Bash command 'git status')"
expect 2 "--agent with a name that is not one"              "$R" --agent 'review general' -- "$(agent_call implementer Bash command 'git status')"
expect 2 "--agent with no names"                            "$W" --agent -- "$(agent_call planner Write file_path .ai/plan/q.md)"
expect 2 "--agent with an empty name (readonly)"            "$R" --agent '' -- "$(agent_call '' Bash command 'git status')"
expect 2 "--agent with an empty name (write)"               "$W" --agent '' .ai/plan/ -- "$(agent_call '' Write file_path .ai/plan/q.md)"
expect 2 "--agent with an empty name (factory-ops)"         "$O" --agent '' -- "$(agent_call '' Bash command 'plugins/autopilot/scripts/preflight.sh')"
expect 2 "an agent_type that does not parse"                "$R" --agent review-general -- '{"agent_type": '

echo "the defect-seeder: a seed run's scope (backlog #0-172)"
# A merged change that added a migration and a class, on `seedmain` (standing in for main: every migration of a
# merged change is on it); its seed branch as seed-branch.sh makes it: the change reverted as the base, then back.
SEED_BR=review/0684d0a2
MIG=svc/src/main/resources/db/migration
(
    set -e
    cd "$WORK/repo"
    g() { git -c user.email=t@t -c user.name=t "$@"; }
    git switch -q -c seedmain
    mkdir -p svc/src/main/java
    echo "create table s();" > "$MIG/V3__s.sql" && echo "class S {}" > svc/src/main/java/S.java
    git add "$MIG/V3__s.sql" svc/src/main/java/S.java && g commit -q -m "feat(svc): the merged change"
    git switch -q -c "$SEED_BR"
    git rm -q "$MIG/V3__s.sql" svc/src/main/java/S.java && g commit -q -m 'Revert "feat(svc): the merged change"'
    base=$(git rev-parse HEAD)
    git checkout -q seedmain -- "$MIG/V3__s.sql" svc/src/main/java/S.java && g commit -q -m "feat(svc): the merged change"
    mkdir -p .git/autopilot && echo "$SEED_BR $base $(git rev-parse HEAD)" > .git/autopilot/SEED
) || { echo "::error::cannot set up the seed branch in $WORK/repo"; exit 1; }
seeder() { agent_call defect-seeder "$1" file_path "$2"; }
expect 0 "seeder edits the change's class"            "$W" --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 0 "seeder edits the change's migration"        "$W" --seed -- "$(seeder Edit "$MIG/V3__s.sql")"
expect 0 "seeder, by absolute path"                   "$W" --seed -- "$(seeder Edit "$WORK/repo/svc/src/main/java/S.java")"
expect 2 "seeder edits a file the change did not touch" "$W" --seed -- "$(seeder Edit "$MIG/V1__a.sql")"
expect 2 "seeder writes a new file"                   "$W" --seed -- "$(seeder Write svc/src/main/java/New.java)"
expect 2 "seeder writes the seed record"              "$W" --seed -- "$(seeder Write .git/autopilot/SEED)"
expect 2 "seeder writes a run's row"                  "$W" --seed -- "$(seeder Write .ai/runs/benchmark/results.md)"
expect 2 "seeder edits a hook"                        "$W" --seed -- "$(seeder Edit plugins/autopilot/hooks/write-scope.sh)"
expect 2 "seeder: .. out of the change's file"        "$W" --seed -- "$(seeder Edit svc/src/main/java/../../../../.git/autopilot/SEED)"
expect 2 "seeder writes outside the repository"       "$W" --seed -- "$(seeder Write "$HOME/.claude/settings.json")"
expect 2 "--seed takes no prefix"                     "$W" --seed svc/ -- "$(seeder Edit svc/src/main/java/S.java)"
expect 0 "twin: the seeder, the change's class"       "$W" --agent defect-seeder --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 2 "twin: the seeder, outside the change"       "$W" --agent defect-seeder --seed -- "$(seeder Edit "$MIG/V1__a.sql")"
expect 0 "twin: another agent is not its business"    "$W" --agent defect-seeder --seed -- "$(agent_call implementer Edit file_path "$MIG/V1__a.sql")"
# The migration guard compares with the run's base on its branch: the change's migration is new there.
expect 0 "migration: the change's, on the seed base"  env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
expect 2 "migration: one on the seed base too"        env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V1__a.sql")"
(cd "$WORK/repo" && echo "R1 $(git rev-parse seedmain)" > .git/autopilot/LOCK)
expect 2 "migration: an autopilot lock comes first"   "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
(cd "$WORK/repo" && rm -f .git/autopilot/LOCK)
# The seed base is the migration guard's alone (architecture review round 1): base_ref, which the factory scripts'
# integrity check reads, stays main's on the run's branch.
got=$(cd "$WORK/repo" && FACTORY_BASE_REF=refs/heads/seedmain "$BASH" -c '. "$1"/_lib.sh; base_ref' _ "$HOOKS")
if [ "$got" = refs/heads/seedmain ]; then echo "  ok: base_ref is not the seed base"
else echo "::error::base_ref on the seed branch answered $got, not refs/heads/seedmain"; failures=$((failures+1)); fi
# A lock of more than one line (written past the guards, #0-116): the base is its first line's, as the scripts read it.
got=$(cd "$WORK/repo" && printf 'R1 %s\nR2 %s\n' "$(git rev-parse HEAD)" "$(printf 'e%.0s' $(seq 40))" > .git/autopilot/LOCK \
      && "$BASH" -c '. "$1"/_lib.sh; base_ref' _ "$HOOKS"; rm -f .git/autopilot/LOCK)
if [ "$got" = "$(cd "$WORK/repo" && git rev-parse HEAD)" ]; then echo "  ok: base_ref reads the lock's first line only"
else echo "::error::base_ref of a two-line lock answered '$got', not the first line's sha"; failures=$((failures+1)); fi
# A record naming commits this repository does not hold (security review round 1): no write, and main's base, not the
# migration guard's "base not found" exception.
(cd "$WORK/repo" && cp .git/autopilot/SEED "$WORK/seed.good" && echo "$SEED_BR $(printf 'a%.0s' $(seq 40)) $(printf 'b%.0s' $(seq 40))" > .git/autopilot/SEED)
expect 2 "a record of commits that do not exist: the seeder writes nothing" "$W" --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 2 "a record of commits that do not exist: main's base" env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
(cd "$WORK/repo" && cp "$WORK/seed.good" .git/autopilot/SEED)
# The seeder's Bash is read-only (readonly-bash.sh): no branch, no commit, no redirect into a migration.
for c in 'git switch main' 'git checkout -b other' 'git checkout seedmain' 'git branch other' 'git commit -qam x' \
         "git add $MIG/V3__s.sql" "printf 'x' >> $MIG/V1__a.sql" 'git stash' 'git reset --hard'; do
    expect 2 "seeder's Bash: $c" "$R" --agent defect-seeder -- "$(agent_call defect-seeder Bash command "$c")"
done
for c in 'git show --stat HEAD' 'git show HEAD' 'git status' 'git grep -n -e class -- svc'; do
    expect 0 "seeder's Bash: $c" "$R" --agent defect-seeder -- "$(agent_call defect-seeder Bash command "$c")"
done
# Off the run's branch, or with a record that is not one, the seeder writes nothing and the base is main's again.
(cd "$WORK/repo" && git switch -q seedmain)
expect 2 "seeder on another branch: nothing"          "$W" --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 2 "migration: off the run's branch, main's base" env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
(cd "$WORK/repo" && git switch -q "$SEED_BR" && echo "$SEED_BR not-a-sha" > .git/autopilot/SEED)
expect 2 "a record that is not one: the seeder writes nothing" "$W" --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 2 "a record that is not one: main's base"      env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
(cd "$WORK/repo" && rm -f .git/autopilot/SEED)
expect 2 "no record: the seeder writes nothing"       "$W" --seed -- "$(seeder Edit svc/src/main/java/S.java)"
expect 2 "no record: main's base (P-19's refusal)"    env FACTORY_BASE_REF=refs/heads/seedmain "$M" -- "$(seeder Edit "$MIG/V3__s.sql")"
(cd "$WORK/repo" && git switch -q feat/x)

echo "isolation-probe (backlog #0-252)"
IP="$HOOKS/isolation-probe.sh"
# probe_call <agent_type, "" for none> <command> — a Bash call as the session-level hook sees it.
probe_call() {
    if [ -n "$1" ]; then jq -cn --arg a "$1" --arg c "$2" '{agent_type: $a, agent_id: "ag1", tool_use_id: "tu1", tool_name: "Bash", tool_input: {command: $c}}'
    else jq -cn --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}'; fi
}
PROBE='git rev-parse --verify --quiet isolation-probe-R7'
record() { readlink "$WORK/repo/.git/autopilot/isolation/R7" 2>/dev/null || echo "-"; }
# The hook's message, read into a variable: under pipefail a pipe into grep would take the hook's exit 2 as its own.
said() { local out; out=$(cd "$WORK/repo" && printf '%s' "$2" | "$IP" 2>&1 >/dev/null); case "$out" in *"$1"*) return 0 ;; esac; return 1; }
ok() { echo "  ok: $1"; }
fail() { echo "::error::$1"; failures=$((failures+1)); }
(cd "$WORK/repo" && mkdir -p .git/autopilot && rm -rf .git/autopilot/isolation && echo "R7 $(git rev-parse HEAD)" > .git/autopilot/LOCK)
expect 0 "another command passes"               "$IP" -- "$(probe_call review-general 'git status')"
expect 0 "a reviewer's git grep for the probe passes" "$IP" -- "$(probe_call review-general 'git grep -n isolation-probe -- .claude/')"
expect 0 "not the exact probe passes, unrecorded" "$IP" -- "$(probe_call review-general "$PROBE; true")"
if [ "$(record)" = "-" ]; then ok "... and records nothing"; else fail "a command that is not the exact probe recorded $(record)"; fi
expect 2 "the probe without agent_type is refused" "$IP" -- "$(probe_call "" "$PROBE")"
if [ "$(record)" = "-" ]; then ok "... and records nothing (the main session)"; else fail "a probe without agent_type recorded $(record)"; fi
expect 2 "a probe naming another run is refused" "$IP" -- "$(probe_call review-general 'git rev-parse --verify --quiet isolation-probe-R6')"
# -L, not -e: a record links to a type name, not a file, so -e follows it to nothing and reads "absent" (a mutation
# that dropped the lock check passed this test with -e).
if [ ! -L "$WORK/repo/.git/autopilot/isolation/R6" ]; then ok "... and records nothing for it"; else fail "a probe of a run that holds no lock was recorded"; fi
# The plugin's agent type, `autopilot:review-general` (backlog #0-347): its `:` is a symlink target's character.
expect 2 "the probe is refused, so it never runs" "$IP" -- "$(probe_call autopilot:review-general "$PROBE")"
if [ "$(record)" = autopilot:review-general ]; then ok "... and records the agent type Claude Code named"; else fail "the probe recorded $(record), not autopilot:review-general"; fi
if said "recorded (agent type: autopilot:review-general)" "$(probe_call autopilot:review-general "$PROBE")"; then ok "... and tells the agent it was recorded"
else fail "the probe's refusal does not say it was recorded"; fi
expect 2 "a second probe of the run is refused"  "$IP" -- "$(probe_call workflow-subagent "$PROBE")"
if [ "$(record)" = autopilot:review-general ]; then ok "... and does not replace the first record"; else fail "a second probe replaced the record with $(record)"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation)
expect 2 "an agent of another type is recorded as itself" "$IP" -- "$(probe_call workflow-subagent "$PROBE")"
if [ "$(record)" = workflow-subagent ]; then ok "... as workflow-subagent, which the check refuses"; else fail "recorded $(record), not workflow-subagent"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation && mkdir -p .git/autopilot/isolation/R7)
expect 2 "a directory at the record's name refuses" "$IP" -- "$(probe_call review-general "$PROBE")"
if [ -z "$(ls -A "$WORK/repo/.git/autopilot/isolation/R7")" ]; then ok "... and nothing is linked inside it"; else fail "the probe linked inside a directory at the record's name"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation && mkdir -p "$WORK/iso-elsewhere" && ln -s "$WORK/iso-elsewhere" .git/autopilot/isolation)
expect 2 "a symlink at the records' directory refuses" "$IP" -- "$(probe_call review-general "$PROBE")"
if [ -z "$(ls -A "$WORK/iso-elsewhere")" ]; then ok "... and nothing is recorded where it points"; else fail "the probe was recorded through a symlinked directory"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation && printf 'R7' > .git/autopilot/LOCK)
expect 2 "a lock without its newline still names the run" "$IP" -- "$(probe_call review-general "$PROBE")"
if [ "$(record)" = review-general ]; then ok "... and the probe is recorded"; else fail "a lock without a newline: recorded $(record)"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation .git/autopilot/LOCK)
expect 2 "no lock: the probe is refused"         "$IP" -- "$(probe_call review-general "$PROBE")"
if [ "$(record)" = "-" ]; then ok "... and records nothing"; else fail "a probe without a lock recorded $(record)"; fi
expect 2 "an argument is refused"                "$IP" --agent x -- "$(probe_call review-general 'git status')"
# A type out of lowercase names is no agent's (C locale, review round 2 of #0-347): refused, nothing recorded.
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation && echo "R7 $(git rev-parse HEAD)" > .git/autopilot/LOCK)
expect 2 "an upper-case agent type is refused"  "$IP" -- "$(probe_call Autopilot:review-general "$PROBE")"
if [ "$(record)" = "-" ]; then ok "... and records nothing"; else fail "an upper-case type was recorded as $(record)"; fi
(cd "$WORK/repo" && rm -rf .git/autopilot/isolation)

echo "every hook fails closed (backlog #0-162)"
# Claude Code runs the call after any exit status but 2, so each way a hook can fail must end in 2. One row per
# hook in this directory: its arguments and a call it allows, so that a 2 below can only come from the failure.
# A hook without a row fails here, and so in Factory guards: a new hook gets these cases or does not merge.
# Backlog #0-346: the hooks are the plugin's, loaded in every session.
echo "the owner's session and the autopilot's (autopilot_only)"
# pm_call <permission_mode> <command> — a Bash call as the hook sees it, with the session's permission mode.
pm_call() { jq -cn --arg m "$1" --arg c "$2" '{permission_mode: $m, tool_name: "Bash", tool_input: {command: $c}}'; }
OWNER=(env -u FACTORY_SESSION)
expect 0 "owner's session: guard-protected-bash lets a write to .claude/ through" "${OWNER[@]}" "$P" -- "$(pm_call default 'echo x > .claude/x')"
expect 2 "the same call in dontAsk mode, no marker: refused"                    "${OWNER[@]}" "$P" -- "$(pm_call dontAsk 'echo x > .claude/x')"
expect 2 "the same call with the marker, default mode: refused"                 "$P" -- "$(pm_call default 'echo x > .claude/x')"
expect 0 "owner's session: guard-commit lets a commit -n through"                 "${OWNER[@]}" "$HOOKS/guard-commit.sh" -- "$(pm_call default 'git commit -n -m x')"
expect 0 "owner's session: guard-git-push lets a push of main through"         "${OWNER[@]}" "$HOOKS/guard-git-push.sh" -- "$(pm_call default 'git push origin main')"
expect 2 "owner's session: an agent's own guard still applies (readonly-bash)"  "${OWNER[@]}" "$HOOKS/readonly-bash.sh" --agent review-general -- \
    "$(jq -cn '{agent_type: "review-general", permission_mode: "default", tool_name: "Bash", tool_input: {command: "rm -rf x"}}')"
expect 0 "owner's session: guard-factory-scripts lets the main session run a factory script" "${OWNER[@]}" "$HOOKS/guard-factory-scripts.sh" -- \
    "$(pm_call default 'plugins/autopilot/scripts/state.sh lock')"
expect 0 "owner's session: guard-write-in-repo lets a write outside the repository through" "${OWNER[@]}" "$HOOKS/guard-write-in-repo.sh" -- \
    "$(jq -cn '{permission_mode: "default", tool_name: "Write", tool_input: {file_path: "/tmp/outside.txt"}}')"
expect 2 "the autopilot's session: the same write is refused" "${OWNER[@]}" "$HOOKS/guard-write-in-repo.sh" -- \
    "$(jq -cn '{permission_mode: "dontAsk", tool_name: "Write", tool_input: {file_path: "/tmp/outside.txt"}}')"
rm -rf "$WORK/repo/.git/autopilot/isolation"
expect 0 "owner's session: isolation-probe records nothing" "${OWNER[@]}" "$HOOKS/isolation-probe.sh" -- \
    "$(jq -cn '{agent_type: "review-general", permission_mode: "default", tool_name: "Bash", tool_input: {command: "true"}}')"
if [ -z "$(ls -A "$WORK/repo/.git/autopilot/isolation" 2>/dev/null)" ]; then echo "  ok: ... and no record was written"
else echo "::error::isolation-probe recorded in the owner's session"; failures=$((failures+1)); fi
expect 2 "a call whose permission_mode cannot be read is refused, not taken for the owner's" "${OWNER[@]}" "$P" -- 'not json'
WF="$HOOKS/webfetch-allowlist.sh"
wf_call() { jq -cn --arg m "$1" --arg a "$2" '{agent_type: $a, permission_mode: $m, tool_name: "WebFetch", tool_input: {url: "https://example.org/"}}'; }
expect 0 "owner's session: WebFetch by another agent takes Claude Code's prompt (--interactive's rule)" "${OWNER[@]}" "$WF" -- "$(wf_call default review-general)"
expect 2 "the autopilot's session: WebFetch by another agent is refused"         "${OWNER[@]}" "$WF" -- "$(wf_call dontAsk review-general)"
# Backlog #0-401: a subagent of the owner's session started in dontAsk looks the same, so it is refused too, and the
# refusal says how to go on; with the autopilot's marker set, it does not say so.
out=$(cd "$WORK/repo" && "${OWNER[@]}" "$WF" <<<"$(wf_call dontAsk web-fetch)" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && [[ $out == *"start the agent again, or search with WebSearch"* ]]; then echo "  ok: dontAsk without the marker: refused, saying what the owner's agent can do"
else echo "::error::dontAsk without the marker: exit $rc, $out"; failures=$((failures+1)); fi
out=$(cd "$WORK/repo" && env FACTORY_SESSION=something-else "$WF" <<<"$(wf_call dontAsk web-fetch)" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && [[ $out == *"start the agent again, or search with WebSearch"* ]]; then echo "  ok: ... and with another value of the marker, as autopilot_only reads it"
else echo "::error::another value of the marker: exit $rc, $out"; failures=$((failures+1)); fi
out=$(cd "$WORK/repo" && "$WF" <<<"$(wf_call dontAsk web-fetch)" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && [[ $out != *"WebSearch"* ]]; then echo "  ok: ... and with the marker, the autopilot's refusal alone"
else echo "::error::the marker's refusal: exit $rc, $out"; failures=$((failures+1)); fi

echo "a here-string bash cannot write refuses the call (backlog #0-400)"
# Bash writes a here-string to a temporary file: any size before 5.1, and from 5.1 one over a pipe's size (64 KiB on
# Linux; NEWS of bash 5.1, item c). When it cannot
# (a full disk, a read-only /tmp), the loop it feeds runs no line and ends in 1. A file-size limit of 0 makes that
# happen on any system: SIGXFSZ ignored, the write fails as on a full disk. Since backlog #0-416 no command over
# COMMAND_MAX_BYTES reaches these loops, so from bash 5.1 no here-string of them is ever over a pipe's size: there the
# 70,000-byte commands of this case are refused by their length, at once, and the case of the here-string runs on an
# older bash (3.2 on macOS), with a short command. Before #0-416 this case alone took 71 of this file's 95 s.
if [ "${BASH_VERSINFO[0]}" -lt 5 ] || { [ "${BASH_VERSINFO[0]}" -eq 5 ] && [ "${BASH_VERSINFO[1]}" -lt 1 ]; }; then
    cmd='git rm plugins/x'
    # shellcheck disable=SC2016 # the inner script's own $1 and $2, given below
    why=$(bash -c 'trap "" XFSZ; ulimit -f 0; . "$1" && git_path_unsafe "$2"' _ "$HOOKS/_lib.sh" "$cmd" 2>/dev/null); rc=$?
    if [ "$rc" -eq 2 ]; then echo "  ok: git_path_unsafe refuses a command it could not read: $cmd"
    else echo "::error::git_path_unsafe on an unwritable here-string: exit $rc ($why), not 2"; failures=$((failures+1)); fi
else
    pad=$(head -c 70000 /dev/zero | tr '\0' a)
    for cmd in "git rm plugins/$pad" "git rm \"\$HOME\" ; git rm plugins/$pad"; do
        # shellcheck disable=SC2016 # the inner script's own $1 and $2, given below
        why=$(bash -c 'trap "" XFSZ; ulimit -f 0; . "$1" && git_path_unsafe "$2"' _ "$HOOKS/_lib.sh" "$cmd" 2>/dev/null); rc=$?
        if [ "$rc" -eq 0 ] && [[ $why == *"longer than the 4096 the guards read"* ]]; then echo "  ok: git_path_unsafe refuses a command over the bound by its length: ${cmd:0:24}…"
        else echo "::error::git_path_unsafe on a 70,000-byte command: exit $rc ($why), not a refusal by its length"; failures=$((failures+1)); fi
    done
fi

echo "a command longer than the guards read (backlog #0-416)"
# Every Bash guard that reads a command's words refuses one over COMMAND_MAX_BYTES before it walks it: walking is
# quadratic, and a guard that a long command keeps busy holds the call until its timeout.
at_bound=$(printf 'echo %s' "$(head -c 4091 /dev/zero | tr '\0' a)")
over=$(printf 'echo %s' "$(head -c 4092 /dev/zero | tr '\0' a)")
expect 0 "a command of exactly the bound: read"           "$P" -- "$(bash_call "$at_bound")"
expect 2 "a command one byte over the bound: refused"     "$P" -- "$(bash_call "$over")"
refusal_says "the refusal says how to pass long text" "write long text to a file and pass the file" "$over"
expect 2 "a long git grep: the reviewers' guard refuses"  "$R" -- "$(bash_call "git grep -n -e $(head -c 5000 /dev/zero | tr '\0' a) -- .")"
long_lines=$(printf 'git commit -m "a\n%s"' "$(head -c 5000 /dev/zero | tr '\0' a)")
expect 2 "a long command over several lines: refused"     "$P" -- "$(bash_call "$long_lines")"
# Bytes, not characters: 1,500 two-byte characters are 3,000 bytes, under the bound, and 2,500 are 5,000, over it. In
# a UTF-8 locale, where bash counts the 2,500 as characters, so the case shows that the bound counts bytes all the same
# (the review of #0-416, round 1: in the C locale both counts are the same, and the case proved nothing).
# A pull request's title, where such bytes are allowed (secret_unsafe refuses them elsewhere, #0-211).
expect 0 "the bound counts bytes: under it"               env LC_ALL=C.UTF-8 "$P" -- "$(bash_call "gh pr create --body x --title $(for _ in $(seq 1500); do printf 'é'; done)")"
expect 2 "the bound counts bytes: over it"                env LC_ALL=C.UTF-8 "$P" -- "$(bash_call "gh pr create --body x --title $(for _ in $(seq 2500); do printf 'é'; done)")"
# The costliest shapes at the bound end within the entry's timeout (the independent review of #0-416: at 8,192 bytes
# they did not on bash 3.2). Their time is the requirement itself, the entry's 30 s, not a measure of speed. Measured at
# the bound (2026-12-25): 9 and 5 s on Linux, where guard-protected-bash runs (the autopilot's session only); 23 and 17 s
# on macOS's bash 3.2, a small margin that only this test meets there. The shape of many parts (`git rm x ; git rm x …`)
# is refused whole since backlog #0-167, so the second shape is one long word.
many_paths=$(for _ in $(seq 1100); do printf ' a/b'; done); one_word=$(head -c 4080 /dev/zero | tr '\0' a)
for shape in "git rm${many_paths:0:4090}" "git rm $one_word"; do
    start=$SECONDS
    (cd "$WORK/repo" && printf '%s' "$(bash_call "$shape")" | "$P" >/dev/null 2>&1); rc=$?
    took=$((SECONDS - start)); bytes=$(LC_ALL=C; echo ${#shape})
    # Allowed (exit 0): both shapes are harmless, so only a guard that read the whole command lets it through, and the
    # time is that of the full walk, not of a guard that stopped early (review round 3 of #0-416, security).
    if [ "$rc" -eq 0 ] && [ "$bytes" -le 4096 ] && [ "$took" -lt 30 ]; then echo "  ok: a costly shape of $bytes bytes is read whole and allowed in $took s, within the entry's 30 s"
    else echo "::error::a costly shape of $bytes bytes: exit $rc in $took s, not allowed within the entry's 30 s"; failures=$((failures+1)); fi
done
# profile-hook.sh's loop over its list gets the same `|| block`, with no case here: on bash 5 the list, a few names, goes
# over a pipe, and on bash 3.2 the hook's earlier here-strings fail first and refuse the call (tried 2026-12-14).

echo "the plugin is this repository's own (plugin_root_checked)"
mkdir -p "$WORK/repo/plugins/autopilot" "$WORK/other-clone/plugins/autopilot"
ROOTS=(env "CLAUDE_PROJECT_DIR=$WORK/repo")
expect 0 "CLAUDE_PLUGIN_ROOT is the project's plugins/autopilot"  "${ROOTS[@]}" "CLAUDE_PLUGIN_ROOT=$WORK/repo/plugins/autopilot" "$P" -- "$(bash_call 'ls')"
expect 2 "CLAUDE_PLUGIN_ROOT is another clone's: refused"         "${ROOTS[@]}" "CLAUDE_PLUGIN_ROOT=$WORK/other-clone/plugins/autopilot" "$P" -- "$(bash_call 'ls')"
expect 2 "... even a hook of the owner's session"                 "${ROOTS[@]}" "CLAUDE_PLUGIN_ROOT=$WORK/other-clone/plugins/autopilot" env -u FACTORY_SESSION \
    "$PHOOKS/guard-migrations.sh" -- "$(file_call Edit README.md)"
expect 2 "CLAUDE_PLUGIN_ROOT that does not exist: refused"         "${ROOTS[@]}" "CLAUDE_PLUGIN_ROOT=$WORK/none" "$P" -- "$(bash_call 'ls')"

echo "factory-ops records that the plugin's hooks are live for the preflight"
rm -f "$WORK/repo/.git/autopilot/plugin-hooks-live"
expect 0 "factory-ops runs preflight.sh" "$HOOKS/factory-ops-bash.sh" -- "$(run_call live-1 t1 'plugins/autopilot/scripts/preflight.sh')"
if [ -s "$WORK/repo/.git/autopilot/plugin-hooks-live" ]; then echo "  ok: ... and the time is recorded"
else echo "::error::factory-ops-bash.sh did not record .git/autopilot/plugin-hooks-live"; failures=$((failures+1)); fi
rm -f "$WORK/repo/.git/autopilot/plugin-hooks-live"
expect 2 "... not where FACTORY_SESSION did not reach the hook (review round 2, FAC-S04)" env -u FACTORY_SESSION \
    "$HOOKS/factory-ops-bash.sh" -- "$(run_call live-2 t2 'plugins/autopilot/scripts/preflight.sh')"
if [ ! -e "$WORK/repo/.git/autopilot/plugin-hooks-live" ]; then echo "  ok: ... and nothing is recorded"
else echo "::error::factory-ops-bash.sh recorded the hooks live without FACTORY_SESSION"; failures=$((failures+1)); fi

echo "plugin-probe.sh and plugin-live.sh: the plugin's hooks are live (review round 1)"
PROBE="$HOOKS/plugin-probe.sh"; LIVE_SCRIPT="$HOOKS/../scripts/plugin-live.sh"
# The pinned Claude Code plugin-live.sh holds the session to (backlog #0-365): a pin file in the made-up product and a
# claude stub that prints its version, named by CLAUDE_CODE_EXECPATH as Claude Code names its own binary (these tests
# run inside a session whose own binary must not reach them).
mkdir -p "$WORK/repo/.devcontainer" "$WORK/cc"
printf '# a comment\nCLAUDE_CODE_VERSION=2.1.310\n' > "$WORK/repo/.devcontainer/claude-code.pin"
printf '#!/bin/sh\nprintf "%%s\\n" "${CC_STUB_VERSION-2.1.310} (Claude Code)"\n' > "$WORK/cc/claude" && chmod +x "$WORK/cc/claude"
saved_execpath=${CLAUDE_CODE_EXECPATH-}; had_execpath=${CLAUDE_CODE_EXECPATH+set}
export CLAUDE_CODE_EXECPATH="$WORK/cc/claude"
rm -f "$WORK/repo/.git/autopilot/plugin-hooks-live"
expect 0 "the probe lets any other command through, untouched" "${OWNER[@]}" "$PROBE" -- "$(bash_call 'git status')"
if [ ! -e "$WORK/repo/.git/autopilot/plugin-hooks-live" ]; then echo "  ok: ... and records nothing"
else echo "::error::the probe recorded a command other than plugin-live.sh"; failures=$((failures+1)); fi
mkdir -p "$WORK/repo/plugins/autopilot/scripts" && cp "$HOOKS/../scripts/_common.sh" "$LIVE_SCRIPT" "$WORK/repo/plugins/autopilot/scripts/"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ] && jq -e '.live == false and (.reason | test("not live"))' <<<"$live_out" >/dev/null; then echo "  ok: plugin-live.sh with no probe: not live, exit 1"
else echo "::error::plugin-live.sh with no probe: $live_rc $live_out"; failures=$((failures+1)); fi
expect 0 "the probe records plugin-live.sh's call" "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh')"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 0 ] && jq -e '.live == true' <<<"$live_out" >/dev/null; then echo "  ok: plugin-live.sh after the probe: live"
else echo "::error::plugin-live.sh after the probe: $live_rc $live_out"; failures=$((failures+1)); fi
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: ... once: a second call needs its own probe"
else echo "::error::plugin-live.sh answered live twice on one probe"; failures=$((failures+1)); fi
echo "1 test-session-1" > "$WORK/repo/.git/autopilot/plugin-hooks-live"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: a record from long ago is not live"; else echo "::error::an old record read as live"; failures=$((failures+1)); fi
echo "9999999999 test-session-1" > "$WORK/repo/.git/autopilot/plugin-hooks-live"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: a record from the future is not live (sec-5e1a)"; else echo "::error::a record from the future read as live"; failures=$((failures+1)); fi
echo "$(( $(date +%s) + 30 )) test-session-1" > "$WORK/repo/.git/autopilot/plugin-hooks-live"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: ... even a few seconds ahead"; else echo "::error::a record 30 s ahead read as live"; failures=$((failures+1)); fi
# Backlog #0-353 AC1, AC3: a record names the session the hook saw, and only that session's own call reads it as live: a
# probe written for one session (a call another guard then refused) is no proof for a session started within the window.
echo "$(date +%s) test-session-2" > "$WORK/repo/.git/autopilot/plugin-hooks-live"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: a fresh record of another session is not live (#0-353)"; else echo "::error::another session's fresh record read as live"; failures=$((failures+1)); fi
date +%s > "$WORK/repo/.git/autopilot/plugin-hooks-live"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: a fresh record that names no session is not live (#0-353)"; else echo "::error::a record without a session read as live"; failures=$((failures+1)); fi
expect 0 "the probe records plugin-live.sh's call again" "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh')"
live_out=$(cd "$WORK/repo" && env -u CLAUDE_CODE_SESSION_ID plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: a script that runs outside a Claude Code session is never live (#0-353)"; else echo "::error::plugin-live.sh with no session id read as live"; failures=$((failures+1)); fi
expect 0 "a probe in another session"                  "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh' | sed 's/test-session-1/test-session-2/')"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ]; then echo "  ok: ... is not this session's proof (#0-353)"; else echo "::error::another session's probe read as live here"; failures=$((failures+1)); fi
expect 2 "a probe whose session id holds a character outside [A-Za-z0-9-]" "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh' | sed 's/test-session-1/test_session 1/')"
expect 2 "a probe whose input names no session"        "${OWNER[@]}" "$PROBE" -- '{"tool_name":"Bash","tool_input":{"command":"plugins/autopilot/scripts/plugin-live.sh"}}'
# Backlog #0-365: live hooks on a Claude Code other than the pin's are not live for the factory's sessions, and say why.
expect 0 "the probe, then another version"             "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh')"
live_out=$(cd "$WORK/repo" && env -u FACTORY_DEVCONTAINER CC_STUB_VERSION=2.1.358 plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ] && jq -e '.live == false and (.reason | contains("Claude Code 2.1.358 is running, not the pinned 2.1.310") and contains("quit this session and start a new one with the pinned Claude Code"))' <<<"$live_out" >/dev/null; then echo "  ok: live hooks on another Claude Code: not live, naming both versions (#0-365)"
else echo "::error::plugin-live.sh on another version: $live_rc $live_out"; failures=$((failures+1)); fi
# live_case <what> <exit code> <jq expression> [VAR=value...] — the probe, then plugin-live.sh with those variables.
live_case() {
    local what=$1 want=$2 expr=$3; shift 3
    expect 0 "the probe, then $what" "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh')"
    live_out=$(cd "$WORK/repo" && env "$@" plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
    if [ "$live_rc" -eq "$want" ] && jq -e "$expr" <<<"$live_out" >/dev/null; then echo "  ok: $what (#0-365)"
    else echo "::error::plugin-live.sh, $what: $live_rc $live_out"; failures=$((failures+1)); fi
}
live_case "another version in the devcontainer: rebuild it" 1 '.live == false and (.reason | contains("rebuild the devcontainer from the base branch") and (contains("quit this session") | not))' \
    FACTORY_DEVCONTAINER=1 CC_STUB_VERSION=2.1.358
live_case "the pin's version with a suffix: not live" 1 '.live == false and (.reason | contains("cannot read the version of Claude Code"))' CC_STUB_VERSION=2.1.310-dev.9
# Without CLAUDE_CODE_EXECPATH a claude on PATH proves nothing on a host; in the devcontainer it is the only one.
live_case "no CLAUDE_CODE_EXECPATH on a host, the pin's version on PATH: not live" 1 \
    '.live == false and (.reason | contains("cannot read the version of Claude Code") and contains("quit this session and start a new one"))' \
    -u CLAUDE_CODE_EXECPATH -u FACTORY_DEVCONTAINER PATH="$WORK/cc:$PATH"
live_case "... in the devcontainer: live" 0 '.live == true' -u CLAUDE_CODE_EXECPATH FACTORY_DEVCONTAINER=1 PATH="$WORK/cc:$PATH"
# The pin is the base's, not the change's (the challenge of factory#79): a base commit that pins 2.1.310, made without
# touching the checkout or its index, and an uncommitted bump to 2.1.358 beside it. The lock an earlier block left goes
# aside: base_ref reads its commit before FACTORY_BASE_REF.
[ ! -e "$WORK/repo/.git/autopilot/LOCK" ] || mv "$WORK/repo/.git/autopilot/LOCK" "$WORK/lock.aside"
pin_base=$(cd "$WORK/repo" && export GIT_INDEX_FILE="$WORK/pin.index" && git read-tree HEAD \
    && git update-index --add --cacheinfo "100644,$(git hash-object -w .devcontainer/claude-code.pin),.devcontainer/claude-code.pin" \
    && git -c user.name=t -c user.email=t@t commit-tree -m pin -p HEAD "$(git write-tree)")
mv "$WORK/repo/.devcontainer/claude-code.pin" "$WORK/pin.bak"
echo 'CLAUDE_CODE_VERSION=2.1.358' > "$WORK/repo/.devcontainer/claude-code.pin"
live_case "an uncommitted pin bump, on the base's pin: live" 0 '.live == true' FACTORY_BASE_REF="$pin_base"
live_case "an uncommitted pin bump, on the bump's version: not live" 1 '.live == false and (.reason | contains("not the pinned 2.1.310 (.devcontainer/claude-code.pin at ") and contains("git fetch origin if it moved"))' \
    FACTORY_BASE_REF="$pin_base" CC_STUB_VERSION=2.1.358
# A lock names the base before FACTORY_BASE_REF: one a stopped run left holds the session to its pin, and the reason
# says where to release it (the challenge of factory#79), within the 400 characters the workflows keep: the longest
# reason, a full sha in it.
echo "R9 $pin_base" > "$WORK/repo/.git/autopilot/LOCK"
live_case "a run's lock names the base: its pin, and the reason names the unlock" 1 '.live == false and (.reason | contains("not the pinned 2.1.310") and contains("/autopilot:factory-unlock") and (contains("git fetch origin") | not) and length <= 400)' \
    CC_STUB_VERSION=2.1.358
# A lock whose commit is no sha: base_ref skips it, so the reason does not name the lock (review round 4 of factory#79).
echo "R9 not-a-sha" > "$WORK/repo/.git/autopilot/LOCK"
live_case "a lock whose commit is no sha: the base is not the lock's, nor is the reason" 1 '.live == false and (.reason | contains("git fetch origin if it moved") and (contains("factory-unlock") | not))' \
    FACTORY_BASE_REF="$pin_base" CC_STUB_VERSION=2.1.358
echo "R9 $(printf '%040d' 7)" > "$WORK/repo/.git/autopilot/LOCK"
live_case "a run's lock names a commit this clone lacks: refused, naming the lock" 1 '.live == false and (.reason | contains("the commit a run'"'"'s lock names, is not in this clone") and contains("/autopilot:factory-unlock"))'
rm -f "$WORK/repo/.git/autopilot/LOCK"
live_case "a base that does not resolve: refused, not the change's own pin" 1 '.live == false and (.reason | contains("the base no-such-base does not resolve"))' \
    FACTORY_BASE_REF=no-such-base CC_STUB_VERSION=2.1.358
live_case "a first pin, which the base does not have: the checkout's" 0 '.live == true' CC_STUB_VERSION=2.1.358
# A ` # comment` after the value, which the pin's header allows and install-claude-code.sh's pin_value drops.
echo 'CLAUDE_CODE_VERSION=2.1.358  # a comment' > "$WORK/repo/.devcontainer/claude-code.pin"
live_case "a pin value with a trailing comment: read as the image reads it" 0 '.live == true' CC_STUB_VERSION=2.1.358
rm -f "$WORK/repo/.devcontainer/claude-code.pin" "$WORK/pin.index"
[ ! -e "$WORK/lock.aside" ] || mv "$WORK/lock.aside" "$WORK/repo/.git/autopilot/LOCK"
expect 0 "the probe, then no pin"                       "${OWNER[@]}" "$PROBE" -- "$(bash_call 'plugins/autopilot/scripts/plugin-live.sh')"
live_out=$(cd "$WORK/repo" && plugins/autopilot/scripts/plugin-live.sh); live_rc=$?
if [ "$live_rc" -eq 1 ] && jq -e '.live == false and (.reason | contains("cannot read the pinned Claude Code version"))' <<<"$live_out" >/dev/null; then echo "  ok: live hooks and no readable pin: not live (#0-365)"
else echo "::error::plugin-live.sh with no pin: $live_rc $live_out"; failures=$((failures+1)); fi
mv "$WORK/pin.bak" "$WORK/repo/.devcontainer/claude-code.pin"
# The session's own value back, as it was before this block (review round 1 of factory#79).
if [ -n "$had_execpath" ]; then export CLAUDE_CODE_EXECPATH=$saved_execpath; else unset CLAUDE_CODE_EXECPATH; fi
# Only what this block copied goes (the guard of factory scripts compares plugins/ with the base, untracked files too).
(cd "$WORK/repo" && git clean -fdq -- plugins)

FAILS_CLOSED=(
    "profile-hook.sh|Edit|$(file_call Edit svc/src/main/java/A.java)"
    "guard-commit.sh||$(bash_call './mvnw test -pl incident-service')"
    "plugin-probe.sh||$(bash_call 'git status')"
    "guard-protected-bash.sh||$(bash_call 'git status')"
    "readonly-bash.sh||$(bash_call 'git status')"
    "write-scope.sh|.ai/audit/|$(file_call Write .ai/audit/2026-11-03.md)"
    "factory-ops-bash.sh||$(run_call fc1 fc1 'plugins/autopilot/scripts/preflight.sh')"
    "guard-git-push.sh||$(bash_call 'git status')"
    "guard-factory-scripts.sh||$(bash_call 'git status')"
    "guard-write-in-repo.sh||$(file_call Write svc/src/main/java/A.java)"
    "webfetch-allowlist.sh||$(fetch_call autopilot:verifier https://osv.dev/vulnerability/x)"
    "read-scope.sh|.ai/runs/|$(file_call Read .ai/runs/x.json)"
    "foreground-bash.sh||$(bash_call './mvnw test -pl shared')"
    "isolation-probe.sh||$(bash_call 'git status')"
)
# Three broken copies of the directory: no helper; a helper that aborts the hook while it loads (an unset variable
# under set -u ends the shell, which `|| exit 2` on the load line cannot see: only the EXIT trap turns it into 2);
# and a jq that fails, on PATH (installed, so json_get does not fall back to python3).
mkdir -p "$WORK/fc-nolib" "$WORK/fc-abort" "$WORK/fc-jq"
for f in "$HOOKS"/*.sh; do
    case "${f##*/}" in _lib.sh|test-hooks.sh) continue ;; esac
    cp "$f" "$WORK/fc-nolib/"; cp "$f" "$WORK/fc-abort/"
done
cp "$HOOKS/_lib.sh" "$WORK/fc-abort/"
printf ': "$no_such_variable_0_162"\n' >>"$WORK/fc-abort/_lib.sh"
printf '#!/bin/sh\nexit 5\n' >"$WORK/fc-jq/jq"; chmod +x "$WORK/fc-jq/jq"
for row in "${FAILS_CLOSED[@]}"; do
    hook=${row%%|*} rest=${row#*|}
    arg=${rest%%|*} json=${rest#*|}
    set -f
    # shellcheck disable=SC2206
    args=($arg)
    set +f
    expect 0 "$hook: control, the call is allowed"   "$HOOKS/$hook" ${args[@]+"${args[@]}"} -- "$json"
    expect 2 "$hook: without _lib.sh"                "$WORK/fc-nolib/$hook" ${args[@]+"${args[@]}"} -- "$json"
    expect 2 "$hook: aborts while loading"           "$WORK/fc-abort/$hook" ${args[@]+"${args[@]}"} -- "$json"
    expect 2 "$hook: jq fails"                       env PATH="$WORK/fc-jq:$PATH" "$HOOKS/$hook" ${args[@]+"${args[@]}"} -- "$json"
done
for f in "$HOOKS"/*.sh; do
    name=${f##*/}
    case "$name" in _lib.sh|test-hooks.sh) continue ;; esac
    found=0
    for row in "${FAILS_CLOSED[@]}"; do [ "${row%%|*}" = "$name" ] && found=1; done
    if [ "$found" = 1 ]; then echo "  ok: $name has fail-closed cases"
    else echo "::error::$name has no row in FAILS_CLOSED (test-hooks.sh): add one, with a call it allows"; failures=$((failures+1)); fi
done
# The profile's hooks (backlog #0-346 AC5) load the core's _lib.sh from ../../../hooks: the same three broken copies,
# as a plugin tree (hooks/ beside profiles/<name>/hooks/).
PROFILE_FAILS_CLOSED=(
    "guard-maven.sh||$(bash_call './mvnw test -pl incident-service')"
    "guard-migrations.sh||$(file_call Edit svc/src/main/java/A.java)"
)
for v in nolib abort; do mkdir -p "$WORK/fcp-$v/hooks" "$WORK/fcp-$v/profiles/p/hooks"; cp "$PHOOKS"/*.sh "$WORK/fcp-$v/profiles/p/hooks/"; done
cp "$WORK/fc-abort/_lib.sh" "$WORK/fcp-abort/hooks/"
for row in "${PROFILE_FAILS_CLOSED[@]}"; do
    hook=${row%%|*} rest=${row#*|}
    json=${rest#*|}
    expect 0 "profile $hook: control, the call is allowed" "$PHOOKS/$hook" -- "$json"
    expect 2 "profile $hook: without _lib.sh"              "$WORK/fcp-nolib/profiles/p/hooks/$hook" -- "$json"
    expect 2 "profile $hook: aborts while loading"         "$WORK/fcp-abort/profiles/p/hooks/$hook" -- "$json"
    expect 2 "profile $hook: jq fails"                     env PATH="$WORK/fc-jq:$PATH" "$PHOOKS/$hook" -- "$json"
done
for f in "$PHOOKS"/*.sh; do
    name=${f##*/} found=0
    for row in "${PROFILE_FAILS_CLOSED[@]}"; do [ "${row%%|*}" = "$name" ] && found=1; done
    if [ "$found" = 1 ]; then echo "  ok: profile $name has fail-closed cases"
    else echo "::error::the profile's $name has no row in PROFILE_FAILS_CLOSED (test-hooks.sh)"; failures=$((failures+1)); fi
done
# The guarded load also refuses when the helper is unreadable, not only missing (a trap cannot see that one: `.`
# fails, the hook goes on and ends in exit 0). Skipped as root, who reads the file anyway.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/fc-unreadable"; cp "$HOOKS/_lib.sh" "$HOOKS/guard-commit.sh" "$WORK/fc-unreadable/"
    chmod 000 "$WORK/fc-unreadable/_lib.sh"
    expect 2 "guard-commit.sh: _lib.sh unreadable"    "$WORK/fc-unreadable/guard-commit.sh" -- "$(bash_call './mvnw test -pl incident-service')"
    chmod 644 "$WORK/fc-unreadable/_lib.sh"
else
    echo "  skip: _lib.sh unreadable (running as root)"
fi
# One layer down: json_get tells an absent field (empty, 0) from a parser that failed or empty input (4) and from
# no parser at all (3), with jq and with the python3 fallback (a PATH that holds only the python3 given).
JG="$WORK/jg"
mkdir -p "$JG/none" "$JG/py-ok" "$JG/py-fails"
ln -s "$(command -v python3)" "$JG/py-ok/python3"
printf '#!/bin/sh\nexit 1\n' >"$JG/py-fails/python3"; chmod +x "$JG/py-fails/python3"
# jg_rc <PATH or empty for the normal one> <json> <path>
jg_rc() {
    local path=${1:-$PATH}
    env PATH="$path" "$BASH" -c '. "$1"/_lib.sh; json_get "$2" "$3" >/dev/null' _ "$HOOKS" "$2" "$3"; echo $?
}
for case_ in "0||{\"a\":1}|.b|jq: an absent field" "4||not json|.a|jq: input that does not parse" \
             "4|||.a|jq: empty input" "0|$JG/py-ok|{\"a\":1}|.a|python3: a field" \
             "4|$JG/py-ok|not json|.a|python3: input that does not parse" "4|$JG/py-ok||.a|python3: empty input" \
             "4|$JG/py-fails|{\"a\":1}|.a|python3 fails" "3|$JG/none|{\"a\":1}|.a|no parser at all"; do
    want=${case_%%|*} r=${case_#*|}; pth=${r%%|*} r=${r#*|}; in=${r%%|*} r=${r#*|}; path=${r%%|*} name=${r#*|}
    got=$(jg_rc "$pth" "$in" "$path")
    if [ "$got" = "$want" ]; then echo "  ok: json_get: $name"; else echo "::error::json_get: $name: expected $want, got $got"; failures=$((failures+1)); fi
done

if [ "$failures" -gt 0 ]; then echo "$failures hook test(s) failed"; exit 1; fi
echo "All hook tests passed."
