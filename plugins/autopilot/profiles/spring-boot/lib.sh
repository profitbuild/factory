#!/usr/bin/env bash
# ============================================================
# The spring-boot profile's helpers (backlog #0-345, ADR-0070): sourced by this profile's scripts, never by the core.
# The core (plugins/autopilot/scripts/) runs a profile's scripts with the product's configuration in AUTOPILOT_CONFIG (read from
# the run's base commit, _config.sh) and the repository's root as the working directory; this file reads the modules
# from it, so no module name is written here or in the core.
# ============================================================
PROFILE_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd) || { echo '{"error":"cannot resolve the profile directory"}'; exit 1; }
[ -n "${AUTOPILOT_CONFIG:-}" ] || { echo '{"error":"no AUTOPILOT_CONFIG: the core runs a profile with the configuration"}'; exit 1; }
MODULES=$(jq -r '.modules[]' <<<"$AUTOPILOT_CONFIG") || { echo '{"error":"cannot read the modules of the configuration"}'; exit 1; }
SHARED_MODULES=$(jq -r '.sharedModules[]' <<<"$AUTOPILOT_CONFIG") || { echo '{"error":"cannot read the shared modules of the configuration"}'; exit 1; }

# The Maven modules a list of files reaches (one path per line), and whether it reaches all of them. One rule for both
# gates — changed-paths.sh on the branch's commits, run-tests.sh --working-tree also on the uncommitted files — so the
# manual /autopilot:review and the autopilot build the same modules for the same change. The modules are the configuration's
# (backlog #0-345: the rule was a pattern, `[a-z]+-service`, and a second list in changed-paths.sh's areas).
# modules_of <files> — the configured modules they reach, one per line, in the configuration's order
modules_of() {
    local tops m
    tops=$(printf '%s\n' "$1" | cut -d/ -f1 | sort -u)
    for m in $MODULES; do grep -qxF -- "$m" <<<"$tops" && echo "$m"; done
    return 0
}
# needs_all_modules <files> — true when they change what every module builds: the root POM or a shared module
# (CLAUDE.md: changing shared changes all 7 services). Here-strings, not a pipe into `grep -q`: under pipefail an early
# match would SIGPIPE the printf and read as false.
needs_all_modules() {
    local m
    grep -qx 'pom.xml' <<<"$1" && return 0
    for m in $SHARED_MODULES; do grep -q "^$m/" <<<"$1" && return 0; done
    return 1
}
# all_modules — every configured module, comma-separated, in the configuration's order (Maven's -pl)
all_modules() { printf '%s\n' "$MODULES" | paste -sd, -; }
# unknown_modules_of <files> — top-level directories the files reach that hold a pom.xml (at HEAD, or in the working tree
# for run-tests.sh --working-tree) but are not configured
# modules: a module the configuration does not name would never be built, so paths.sh makes it the owner's.
unknown_modules_of() {
    local d
    for d in $(printf '%s\n' "$1" | grep / | cut -d/ -f1 | sort -u); do
        grep -qxF -- "$d" <<<"$MODULES" && continue
        { git cat-file -e "HEAD:$d/pom.xml" 2>/dev/null || [ -f "$d/pom.xml" ]; } && echo "$d"
    done
    return 0
}

# factory_mvn <args...> — Maven as the factory runs it: the gate (build.sh) and the compile of a plant (compile.sh,
# backlog #0-181), one list of what is stripped. Only the repository decides what runs. MAVEN_SKIP_RC: Maven's launcher
# would otherwise source ~/.mavenrc; -s and -gs: the factory's own settings instead of ~/.m2/settings.xml and of the
# global settings in the downloaded distribution (conf/settings.xml under ~/.m2/wrapper); no
# MAVEN_OPTS/MAVEN_ARGS/JAVA_TOOL_OPTIONS from the environment. All of these can be written by code an agent runs (its
# tests), and each can skip tests or swap artifacts. What such code can still change: the local repository and the
# distribution's own launcher (bin/mvn) under ~/.m2, and an ignored file in the workspace that Maven reads — it can add
# .mvn/maven.config, jvm.config or extensions.xml and hide them from a clean-tree check through .git/info/exclude or a
# global gitignore. The PR's CI, on a fresh runner from the committed tree, is the check that none of this can forge.
# The settings file is read beside this script (PROFILE_DIR), not by a path relative to the clone. Fixed (backlog
# #0-278): in the dispatcher's task container the working directory is the agent's clone, so the relative path read the
# settings the agent's branch had written, and a branch could point Maven at its own mirror. What that fix does not
# reach: ./mvnw and .mvn/wrapper/maven-wrapper.properties (distributionUrl) are still the clone's, so a branch can run a
# Maven of its own that ignores -s and -gs, and the agent's tests can rewrite the scripts the dispatcher unpacked (same
# uid in the container). The dispatcher's gate is the agent's side and can be forged by a branch (ADR-0060 D6); the
# PR's CI, on a fresh runner, is the gate that counts.
factory_mvn() {
    env -u MAVEN_OPTS -u MAVEN_ARGS -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS MAVEN_SKIP_RC=true \
        ./mvnw -B -ntp -s "$PROFILE_DIR/maven-settings.xml" -gs "$PROFILE_DIR/maven-settings.xml" "$@"
}
# A Maven log line that says the environment failed, not the code: no Docker, a dependency that could not be fetched
# (or, offline, is not in the local repository), no disk. build.sh stops on it for a human; compile.sh fails the run
# with it, never as the seeder's compile error.
# shellcheck disable=SC2034 # read by build.sh and compile.sh, which source this file
MAVEN_ENV_ERRORS='Could not find a valid Docker environment|Cannot connect to the Docker daemon|Could not transfer artifact|Could not resolve dependencies|Connection refused.*(repo|maven)|No space left on device|in offline mode|has not been downloaded from it before'
