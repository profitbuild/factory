#!/usr/bin/env bash
# ============================================================
# The spring-boot profile's compile of a /autopilot:seed-bugs plant (backlog #0-181, moved here by #0-345): plugins/autopilot/scripts/
# seed-compile.sh checks the run's state before and the tree after; this decides what to compile, compiles it and
# reads the failure. Prints one JSON object, seed-compile.sh's answer:
#   {"ok": true, "compiled": true|false, "modules", "reason"?}   or   {"ok": false, "reason"}
#   compile.sh <change-head> <folded-head> <log>
# The modules the seeder's edit (<change-head>..<folded-head>) reaches are compiled with their tests (`test-compile`,
# `-am` for what they depend on, and `-amd` too when the edit reaches a shared module: changing shared changes all 7
# services), offline (`-o`: the change's own dependencies are already in the local repository, and a plant must not
# fetch anything), through lib.sh's factory_mvn, the test gate's hardened call.
#   - compiled: false (ok) when there is nothing to compile: no .java in the edit, or none in a Maven module; or the
#     edit changes a pom.xml (the k8s patterns P-20/P-21 plant there, and an offline build of a POM the seeder made
#     unbuildable on purpose would measure the build, not the panel).
#   - ok: false when the build fails: the compiler's first error ("the plant does not compile" when it is in a file the
#     seeder edited, the seeder's mistake, FAILED and not SKIPPED as #0-170 decided; "outside the seeder's edit" when it
#     is not: a caller the plant broke, or a host that no longer compiles), the environment's (MAVEN_ENV_ERRORS: a
#     dependency not in the local repository offline, no disk), or the first [ERROR] of any other failure. Its log
#     stays in .ai/runs/; on success the log is removed, so nothing of the run waits there for a reviewer.
# ============================================================
set -uo pipefail
. "$(dirname "$0")/lib.sh"

refuse() { jq -n --arg r "$1" '{ok: false, reason: $r}'; exit 0; }
# skip <reason> — nothing to compile: the panel runs
skip() { jq -n --arg r "$1" '{ok: true, compiled: false, modules: "", reason: $r}'; exit 0; }

change=${1:?change head} folded=${2:?folded head} log=${3:?log}
edit=$(git diff --name-only "$change" "$folded") || refuse "cannot read the seeder's edit"
[ -n "$edit" ] || refuse "the fold holds no edit of the seeder's"
if grep -qE '(^|/)pom\.xml$' <<<"$edit"; then skip "the edit changes a POM: not compiled"; fi
java=$(grep -E '\.java$' <<<"$edit" || true)
[ -n "$java" ] || skip "no Java file in the edit: nothing to compile"
mods=$(modules_of "$java" | paste -sd, -)
[ -n "$mods" ] || skip "no Java file of the edit is in a Maven module: nothing to compile"
also=()
needs_all_modules "$java" && also=(-amd)

factory_mvn -o test-compile -pl "$mods" -am "${also[@]+"${also[@]}"}" > "$log" 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then
    rm -f "$log"
    jq -n --arg m "$mods" '{ok: true, compiled: true, modules: $m}'
    exit 0
fi
# The compiler names a file by its absolute path: the reason names it from the repository's root.
root=$(git rev-parse --show-toplevel)
first() { grep -m1 -E "$1" "$log" | sed "s|$root/||g" | cut -c1-300; }
# The plant's error only when its file is one the seeder edited (review round 1): a first error elsewhere is a caller the
# plant broke or a host that no longer compiles on main, and the owner reads the two differently.
if line=$(first '^\[ERROR\] .*\.java:\[[0-9]+,[0-9]+\]') && [ -n "$line" ]; then
    file=$(sed -E 's/^\[ERROR\] (.*\.java):\[[0-9]+,[0-9]+\].*/\1/' <<<"$line")
    if grep -qxF -- "$file" <<<"$java"; then refuse "the plant does not compile (log $log): $line"; fi
    refuse "the build fails outside the seeder's edit, in $file: a caller the plant broke, or the change no longer compiles on main (log $log): $line"
elif line=$(first "$MAVEN_ENV_ERRORS") && [ -n "$line" ]; then
    refuse "the build environment failed (log $log): $line"
fi
line=$(first '^\[ERROR\]')
refuse "the build failed with exit code $rc (log $log): ${line:-no [ERROR] line}"
