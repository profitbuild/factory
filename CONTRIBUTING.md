# Contributing

How a change to this repository is made: until the end of incident-platform's
[ADR-0055](https://github.com/profitbuild/incident-platform/blob/main/.ai/decisions/0055-the-factory-moves-to-three-zones.md)
migration and after it. The first part stays after the migration; each point of the second part names the stage
that ends it.

## Part 1: Permanent

The decisions of incident-platform backlog #0-269 (ADR-0060 D5 as amended).

### Who writes what

| What | Who, and where |
|---|---|
| Code | A session in `.devcontainer/`, holding the hour token of the app `profitbuild-factory-dev` (see the README's "Development") |
| Everything under `.github/workflows/` | The owner, in their own session on the host's clone: the app has no Workflows permission, and GitHub refuses its push |
| Plans, ADRs and the backlog | [incident-platform](https://github.com/profitbuild/incident-platform), not here |

No one but the app and the owner has access to this repository.

### The steps of a pull request from the app

A change is reviewed on a draft pull request:

1. **Change.** The session changes the code in the container and runs the tests of what it changed: the dispatcher's
   (`cd dispatcher && node --test`, on the Node of `.node-version`; it needs Linux, for util-linux's `/usr/bin/flock`,
   so it does not run on macOS), and the plugin's, from the repository's root:
   `plugins/autopilot/tests/run.sh`, and `plugins/autopilot/checks/run.sh` on the Ruby of `.ruby-version` (an older
   Ruby fails on the checks' own syntax).
2. **Commit and draft.** The session that made the change commits it with a full message, pushes the branch, and
   opens a draft with `gh pr create --draft`, its description in the format of `/ship` (the conventions: part 2).
3. **Review.** The change is reviewed on the draft (who reviews it today: "Review" in part 2). Fixes are further
   commits on the branch, with no amend and no force push.
4. **Challenge.** A change of the factory's code, once a review round finds nothing, is reviewed again by a subagent
   told to break it: `/autopilot:challenge factory#<n>`, typed by the owner in the same session as the review
   (incident-platform backlog #0-424). The factory's code is everything here but text that only describes (a README,
   this file but for what is named below, `docs/`, a comment no tool reads): the dispatcher, the devcontainer, scripts,
   hooks, checks, workflows, settings, profiles and schemas, and the text agents follow, which is code too: rules, skills,
   agents, their `description` (it steers which one is started) and briefs. A comment that a tool reads is code too: a
   linter's, a scanner's or a parser's directive (`# shellcheck disable=…` turns a check off). So are two parts of this
   file: this definition, or a change of it could exempt what comes after it, and the commands of step 1, which the
   challenge's subagent runs on the owner's Mac. A change of describing text alone skips the challenge. Its findings,
   when the owner takes them, are further commits and a further review round, and no second challenge: one for each pull
   request. The line it gives goes under the description's notes for reviewers and names the head that was challenged,
   also when later commits follow.
5. **Ready.** Then the session marks the pull request ready: `gh pr ready`.
6. **Approval and merge.** The owner approves as the code owner, typing `gh pr review --approve` themselves, since
   the denies of `.claude/settings.json` block it for every session: with `!` in their session on the host's clone,
   or in a plain shell on the host (not in the container, whose `gh` holds the app's token). Then they merge with a
   plain merge, without `--admin`, once the required checks (`Test`, `Test (git 2.43)`, `Lint Workflows`,
   `Secret Scan`) are green.
   The ruleset of `main` requires the approval of the last push, so a push after the approval needs a new one. The
   admin's bypass is only for the owner's own pull requests, which have no one else to approve them.

Neither an amend nor a force push is needed; should one be, the owner runs it, typing the command with `!` in the
container's session, since the session's denies (`.claude/settings.json`) block a force push for the session itself.

### Tags

Only an admin creates a tag (today the owner alone). A tag can be neither moved nor deleted, since products load the
factory at one.

## Part 2: Transitional

### Review

**Until stage 5**, when the factory gets a review panel of its own. Today the review is incident-platform's panel's:
the owner runs `/review factory#<n> <digits>` in their session on incident-platform (incident-platform backlog
#0-270), whose digits pick the reviewers (1 general, 2 security, 3 performance, 4 migration, 5 k8s, 6 docs,
7 architecture; security and architecture always judge a pull request of this repository by the factory's rules).
It fetches the draft from GitHub's API as files, a new directory for each head
(`scripts/factory-admin/fetch-factory-pr.sh` there): the diff pinned to the head, the delta since the round before,
every commit's full message, the description, the changed files and the gate, which is this pull request's own CI.
In this review nothing of the change runs on the owner's Mac, and no git runs on a clone of it; the challenge after it
(the step "Challenge" of part 1) does both, on a pull request the owner or the app opened, at the head this review found clean. The fetch refuses while the CI runs (the owner waits, then fetches again); a failed
check stops the review until it is fixed; a change under `.github/` is judged as a change of the CI that gates it.
A round that finds something is followed by fixes as further commits and a new `/review factory#<n>` on the new head.

### Conventions of commit messages and pull request descriptions

**A commit message's format has one source, here:**
[`plugins/autopilot/rules/commit-format.md`](plugins/autopilot/rules/commit-format.md); its items are
incident-platform's backlog's.

**The rest is still incident-platform's**: the types and scopes, and the prefixes of the branches, in its
[`CLAUDE.md`](https://github.com/profitbuild/incident-platform/blob/main/CLAUDE.md) ("Conventions"), until stage 5, when
they move here with the rules of the review. A pull request's description has `## Summary`, the tests, and
`## Notes for reviewers`, until incident-platform's stage 4.5, when its format moves here once the dispatcher opens the
pull requests (#0-256).

The plugin's `/autopilot:ship` does not run in this repository, which has no `.factory/autopilot.json` and so no gate
for it: the owner commits, pushes and opens the pull request, and this repository's CI is the gate.

**The pull request's title names its items** as `(<product> backlog #0-N)`, or `(<product> backlog #0-N, #0-M)` for
more than one: a product's `plugins/autopilot/bin/autopilot-backlog` tells that an item is in progress here by this form
of the title (incident-platform backlog #0-403; the rule is `TITLE_ITEMS_JQ` in
`plugins/autopilot/scripts/_backlog.sh`).

**The branch names its items too**, right after the prefix, all of them: `fix/0-226-0-228-scope-record`. It is what shows
the work before there is a pull request, to the owner whose clones are beside each other (incident-platform backlog
#0-422; `LOCKED_BY_JQ` in the same file). Work that neither names is work the product's owner does not see.

### Security findings

**Permanent.** A finding about the factory's own security (its guards, what an agent can reach, what a run can leak,
how a security feature is built) is written into [`docs/security-findings.md`](docs/security-findings.md) in the pull
request that finds or fixes it, by the owner's sessions, in the form that file's top states (incident-platform backlog
#0-417). This repository is public: a finding that would let someone get past a control goes in only with its fix or
after it; until then it lives in its backlog item, with no recipe. An entry is never removed, only marked fixed or
superseded.

### Copies of incident-platform's controls

**Until stage T**, when a template replaces them. These are copies of incident-platform's:
`.github/scripts/install-pinned-tool.sh`, `.github/scripts/secret-scan.sh`, `.github/scripts/test-secret-scan.sh`,
`.github/actions/setup-node/`, `.github/zizmor.yml`, `.node-version`, the tool pins of `.github/workflows/ci.yml`,
and the denies of `.claude/settings.json`. One is changed in incident-platform first, then here; incident-platform
compares the two
([its ADR-0061](https://github.com/profitbuild/incident-platform/blob/main/.ai/decisions/0061-the-product-checks-the-factorys-copies-and-leads.md),
backlog #0-268).
