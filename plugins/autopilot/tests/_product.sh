#!/usr/bin/env bash
# ============================================================
# The product the plugin's tests run against, made up (incident-platform backlog #0-393; its configuration and list were
# test-hooks.sh's own since its #0-351 AC7): a configuration, a protected-path list, the marketplace, the product's part of the
# settings and the work templates, so a test reads no file of the repository it runs in, and gives the same answer in
# profitbuild/factory and in a product's copy of the plugin. Sourced, not run:
#
#   . "$(dirname "$0")/_product.sh" || exit 1      (checks/: ../tests/_product.sh)
#   make_product <directory>   writes the product there, a copy of this plugin and its generated settings included
#
# The values are those of the Maven product the plugin was made in, the modules and paths the cases name: test data.
# ============================================================
fixture_config() {
    cat <<'JSON'
{
  "version": 1,
  "profile": "spring-boot",
  "baseBranch": "main",
  "modules": ["shared", "service-parent", "auth-service", "ingestion-service", "incident-service",
              "notification-service", "escalation-service", "postmortem-service", "oncall-service"],
  "sharedModules": ["shared", "service-parent"],
  "areas": ["root", "docs", "k8s", "docker", "ci"],
  "branchPrefixes": {"bug": "fix", "security": "fix", "tech-debt": "refactor", "ci": "ci", "docs": "docs",
                     "performance": "perf"},
  "labels": {"autopilot": "autopilot", "shadow": "shadow", "blocked": "blocked", "riskHigh": "risk-high",
             "needsDecision": "needs-decision", "stop": "autopilot-stop"},
  "ciWorkflow": "ci.yml",
  "queue": {"kind": "backlog-md", "files": ["BACKLOG.md", ".ai/plan/queue.md"]},
  "protectedPaths": {"file": ".ai/rules/protected-paths.md"},
  "gate": {"contract": "gate.schema.json"},
  "verifierDomains": ["api.osv.dev/v1/", "osv.dev/vulnerability/", "github.com/advisories/",
                      "repo1.maven.org/maven2/", "tomcat.apache.org/security-", "spring.io/security/"],
  "secretScan": {"command": ".github/scripts/secret-scan-local.sh"}
}
JSON
}
fixture_protected_list() {
    cat <<'MD'
# Protected paths (the test's product)
<!-- protected:start -->
- `.ai/rules/`
- `.ai/plan/`
- `.ai/audit/decisions.md`
- `.claude/`
- `.github/`
- `architecture-tests/`
- `AGENTS.md`
- `scripts/factory-admin/`
- `.devcontainer/`
- `.factory/`
- `plugins/`
- `.githooks/`
<!-- protected:end -->
<!-- build-config:start -->
- `.mvn/`
- `mvnw`
- `mvnw.cmd`
- `.ruby-version`
- `.node-version`
<!-- build-config:end -->
<!-- runtime:start -->
- `.git/`
- `.ai/runs/LOCK`
- `.ai/runs/state.json`
- `.ai/runs/ops-calls/`
- `.ai/runs/isolation/`
- `.ai/runs/plugin-hooks-live`
- `.ai/STOP`
<!-- runtime:end -->
MD
}

make_product() {
    local dir=$1 plugin
    plugin=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || return 1
    mkdir -p "$dir/plugins" "$dir/.factory" "$dir/.claude" "$dir/.ai/rules" "$dir/.ai/work/_template" || return 1
    cp -R "$plugin" "$dir/plugins/autopilot" || return 1
    fixture_config > "$dir/.factory/autopilot.json" || return 1
    fixture_protected_list > "$dir/.ai/rules/protected-paths.md" || return 1
    echo '{"extraKnownMarketplaces": {"test-product": {"source": {"source": "directory", "path": "./plugins"}}}}' \
        > "$dir/.factory/settings.extra.json" || return 1
    mkdir -p "$dir/plugins/.claude-plugin" || return 1
    echo '{"name": "test-product", "owner": {"name": "test"}, "plugins": [{"name": "autopilot", "source": "./autopilot"}]}' \
        > "$dir/plugins/.claude-plugin/marketplace.json" || return 1
    echo '{"extraKnownMarketplaces": {"test-product": {"source": {"source": "directory", "path": "./plugins"}}}, "enabledPlugins": {"autopilot@test-product": true}}' \
        > "$dir/.claude/settings.json" || return 1
    printf '# <item id> <item title>\n\nOne line per step.\n\n- [picker] picked\nNEXT: <stage>\n' > "$dir/.ai/work/_template/progress.md" || return 1
    printf '# Handoff\n' > "$dir/.ai/work/_template/handoff.md" || return 1
    printf '# Proofs\n' > "$dir/.ai/work/_template/proofs.md" || return 1
    if ! (cd "$dir" && git init -q -b main && plugins/autopilot/bin/autopilot-settings >/dev/null); then
        echo "::error::the plugin's generator could not write the test product's settings" >&2
        return 1
    fi
}
