# The autopilot plugin

Takes one ready backlog item from pick to pull request, unattended: plan, implement, test gate, review panel,
verification, acceptance, ship (ADR-0070). Its agents, workflows, skills, guard hooks, scripts, core rules and stack
profiles live here; what is the product's stays in the product.

## How a product runs it

A product keeps **a pinned copy of this directory** in its own tree, `plugins/autopilot/`, and checks it in CI
(incident-platform backlog #0-349 step 5b). The guards refuse a plugin that is not the project's own, and the agents read the plugin's
files by their path in the product, so the copy is what the product's sessions run, and every change to it is in a
pull request of the product. The copy is pinned to a commit of profitbuild/factory, where the plugin's source lives
(incident-platform backlog #0-351). Installing it from that repository's marketplace instead waits until the plugin is
addressed independently of the product's tree (incident-platform backlog #0-392).

The plugin's tests are in `tests/`, with `hooks/test-hooks.sh`; `tests/run.sh` runs them all, against a made-up product
(`tests/_product.sh`), never the product they are copied into. profitbuild/factory's CI runs them on every change, so a
product need not: it checks what is its own (its configuration, its settings, its protected paths) against the copy.
The checks of the plugin's structure are in `checks/`, on the Ruby of the repository's `.ruby-version`: the hooks' wiring
and every agent's guard (`check-hook-entries.rb`), the commands its agents are told to run
(`check-agent-commands.rb`), and that its text names no product (`check-plugin-neutral.rb`). `checks/run.sh` runs their
cases and each check on the made-up product, in the same CI.

## Starting a new product

1. **Pin and copy the plugin.** Write `.factory/plugin.pin`:
   ```
   PLUGIN_SOURCE=https://github.com/<owner>/<repository>.git
   PLUGIN_COMMIT=<the 40-character commit id>
   ```
   then run the copy's own `plugins/autopilot/bin/autopilot-vendor` (for the first copy, the source's), and commit
   `plugins/autopilot/`. A CI job of the product runs the check **from its base branch's copy of the script**, so a
   pull request that changed the copy and the script together cannot check itself:
   `git show origin/<base>:plugins/autopilot/bin/autopilot-vendor | bash -s -- --check`. To update, move the pin, run it
   again, commit; the pull request names the commit and links it on the source's main branch (a commit id alone does
   not show where a commit was made: GitHub serves a fork's commit by its id through the source's URL too).
   And ignore what a run writes for people to read: `.ai/runs/` in `.gitignore` (`/autopilot:challenge` and the gate
   write under it; unignored, a new run would see the last one's files as part of the change). The state the plugin
   trusts (the lock, the breaker's state, the stop switch) is in git's own directory, `.git/autopilot/` in a plain
   clone (backlog #0-236), which needs no ignore line: `.git/` must be in the product's protected paths, and the run a
   plain clone of its own (not a linked worktree), both of which the preflight checks. **Upgrading from a plugin before
   #0-236:** move `.ai/STOP`, `.ai/runs/LOCK` and `.ai/runs/state.json`, if they exist, into that directory
   (`d=$(git rev-parse --git-path autopilot) && mkdir -p "$d" && mv .ai/runs/state.json "$d/"`, and the same for the
   others); until then the preflight stops every run and names them.
2. **The marketplace, under the product's own name.** `plugins/.claude-plugin/marketplace.json`:
   ```json
   { "name": "<your-product>", "owner": { "name": "<you>" },
     "plugins": [ { "name": "autopilot", "source": "./autopilot" } ] }
   ```
   The name must be the product's: two clones registering one name would run each other's hooks. Enable it in
   `.claude/settings.json`: `"enabledPlugins": { "autopilot@<your-product>": true }`, with the same marketplace in
   `extraKnownMarketplaces` (`{"source": "directory", "path": "./plugins"}`).
3. **The configuration, `.factory/autopilot.json`** (`schemas/autopilot.schema.json`): the profile (`spring-boot` today),
   the base branch, the modules and the shared ones, the areas, the branch prefixes, the labels, the CI workflow, the
   queue, the protected-path file, the gate, the verifier's hosts and the secret scan. Its fields only: an unknown key,
   a `$comment` included, is refused.
4. **The protected paths, `.ai/rules/protected-paths.md`** (format: `rules/protected-paths-format.md`): what no agent
   writes. `plugins/` must be on its Owner-only list, as must `.factory/`, `.claude/`, `.github/` and the rules.
5. **The review dimensions' rules, `.ai/rules/review/<dimension>.md`**: `general`, `security`, `performance`,
   `architecture`, `docs`, and the profile's (`migration`, `k8s` for spring-boot). The core rules (`rules/`, here) say
   what is blocking; these say what is wrong in this product. Optional: `.ai/rules/review/_calibration.md`, the
   product's adjustments for every dimension, which the reviewers, the audit and `scripts/local-review.sh` read when
   the base branch has it, and `/autopilot:apply-audit` writes
   (incident-platform backlog #0-351 AC5).
6. **The product's architectural principles**, read by the ready-checker, the architect and `/autopilot:research` before any design:
   `.ai/context/architecture.md`, or the file the product's `CLAUDE.md` names. Write the style the product is built in
   (a modular monolith, services and a broker, …), the patterns it has decided and those it rejected, so a plan follows
   them rather than a generic choice (incident-platform backlog #0-383).
7. **`CLAUDE.md`**: the commands (how to test one module, as the profile's gate runs it), and the plugin's general
   words in this product's terms (a customer, the operator, a message, the shared security chains): the plugin's text
   names no product, so this is where they meet it.
8. **The session's settings.** Write `.factory/settings.extra.json` (the product's own secret files to deny, as
   `Read(...)` rules, from which the shell guard's pattern of them is written too, incident-platform backlog #0-211; its
   marketplace, the three limits of `env` if not the defaults), then run `plugins/autopilot/bin/autopilot-settings`,
   which writes `.claude/settings.autopilot.json`; a CI job runs it with `--check`. Never edit that file by hand.
   The same job runs the two checks that read both settings files and the product's own agents and skills, from the
   product's root, on a pinned Ruby 4: `ruby plugins/autopilot/checks/check-hook-entries.rb` and
   `ruby plugins/autopilot/checks/check-agent-commands.rb`.
9. **The devcontainer**: the pinned Claude Code, the firewall, the repository's clone for the autopilot apart from the
   owner's working one. Start a session there with `claude --settings .claude/settings.autopilot.json`, ready an item
   with `/autopilot:ready`, approve a queue with `/autopilot:plan-backlog`, then `/autopilot:backlog-autopilot`.
   A copy of the source repository's `.devcontainer/` works (its build context is that directory alone); give it its
   own Claude volume (`~/.claude` holds the marketplace registration, and every product's plugin is at
   `/workspace/plugins`).
10. **What the plugin also reads from the product** (found by the first product, incident-platform backlog #0-350):
    - `.devcontainer/claude-code.pin`: the Claude Code the preflight requires, and `scripts/plugin-live.sh` too
      (incident-platform backlog #0-365), so `/autopilot:review`, `accept`, `ready` and `plan-backlog` and the audit,
      docs-audit and seed-bugs workflows stop on any other version, on the owner's host as in the devcontainer. The
      product's docs must say how to install and start that version on the host, apart from a Claude Code that updates
      itself: the source repository's `.devcontainer/install-claude-code.sh` installs it there too (on Apple silicon,
      `--into` a directory of its own);
    - `.github/repository-settings/repository.json`: `admins` (the owner, whose labels and approvals count) and
      `writers` (the accounts with write access, the app's bot not among them); `scripts/owner-login.sh` reads the first;
    - the secret scan the configuration's `secretScan.command` names, and what it calls (in the source repository
      `.github/scripts/secret-scan-local.sh` and `secret-scan.sh`, with the scanner's version in the CI workflow). It
      answers two calls: `<from> <to>`, the commits of a range and their messages, run by the test gate and the push
      guard; and `--text`, a text on stdin, run on a pull request's title and body before gh publishes them, by the shell
      guard (an issue's too) and `/autopilot:ship` (incident-platform backlog #0-436: a command without it refuses every
      pull request). Exit 0: nothing found; 1: a finding, its `::error` lines without the value; any other: it could not
      scan. And `.githooks/pre-commit` and `pre-push`, which the devcontainer's git hooks run;
    - the labels of the configuration's `labels`, which the shipper sets: create them in the repository;
    - a GitHub App of the autopilot's own (incident-platform backlog #0-330), installed on the repository alone, with
      Contents and Pull requests write and Issues, Actions and Metadata read: without Issues read GitHub shows it no
      stop issue and no error. For the same reason the preflight wants to see one run of the configuration's `ciWorkflow`,
      on any branch, before it takes "no run of the base branch" for an answer: let the CI run once before the
      autopilot's first run (incident-platform backlog #0-373). Its key stays on the host, never mounted into the container, and
      `dispatcher/bin/dev-token.mjs --app autopilot --watch`, run on the host from a clone of `profitbuild/factory` (the
      plugin's copy does not hold it), keeps its hour token in a directory the devcontainer mounts read-only at
      `/run/factory-token`, where its `git` and `gh` read it: the session's rules and the shell guard keep the agents
      out of that path and no other, so mount it nowhere else. The guard reads a command's words as bash does, so a
      quoted or globbed spelling of the path is refused, and so are `gh auth` and `git credential`, which print the
      token without naming it (incident-platform backlog #0-211); code the agents run, the build's, still reads it (its #0-116). A devcontainer that holds the host's Docker mounts
      whatever Docker Desktop shares: share the projects and the token's directory, never the key's or that clone's
      (incident-platform backlog #0-116). `--app-id`, `--installation-id`, `--owner`, `--repo`, `--key` and `--out` name another product's.
      `FACTORY_BOT_LOGIN` and the `GIT_*` names are its bot's, `<slug>[bot]`. The preflight refuses a personal access
      token, a token that reaches a second repository, another login, and a login of `gh`'s own kept beside the app's
      token;
    - `ntfy-topic` in that same directory, for the pushes to the owner's phone (`scripts/notify.sh`; without it nothing
      is sent): one line, mode 600, written by the owner on the host, `~/.local/state/<the app's name>/ntfy-topic`.
      `dev-token.mjs` leaves it alone. The topic is the channel's only secret, so it is never a variable of the
      container, whose environment `devcontainer up` prints; `FACTORY_NTFY_SERVER`, the server's address, is one
      (incident-platform backlog #0-336);
    - one issue with the stop label, opened and closed once: the preflight refuses while it sees none in any state,
      since it could not tell "no stop" from "may not read issues" (incident-platform backlog #0-330 AC4).
11. **The owner's ship step.** `/autopilot:ready`, `/autopilot:plan-backlog` and `/autopilot:review` end by naming the
    owner's ship step: `/autopilot:ship`, which commits, runs the gate and the secret scan on that commit, and only then
    pushes, opens the pull request and closes the item (incident-platform backlog #0-397). It pre-approves no command. It
    needs, in `CLAUDE.md`, the prefixes of the owner's branches and the commits' types and scopes; a product with a ship
    step of its own names it there, and the skills then name that one (incident-platform backlog #0-372 AC7). The factory's own commits are scoped `autopilot` (`chore(autopilot): start backlog #0-N`).
    A commit's message has one format, `rules/commit-format.md`: `guard-commit.sh` holds an agent's to it, and the ship
    step runs `plugins/autopilot/bin/check-commit-message` on the owner's, the message on stdin and the staged paths
    read from the index (`check-commit-message <commit>` judges one that exists; incident-platform backlog #0-396).
    Before it, `/autopilot:challenge` has a subagent review the change independently: a frozen patch and a fixed brief,
    `skills/challenge/brief.md`, with no summary of the change; its whole report is shown, then the session's summary
    (incident-platform backlog #0-377). `/autopilot:challenge factory#<n>` does the same for a pull request of
    profitbuild/factory; it needs the product's own `scripts/factory-admin/challenge-factory-pr.sh`, and stops in a
    product without it (incident-platform backlog #0-424).
12. **The analysis before the code.** For a topic whose design is open, `/autopilot:research <topic>`, in the owner's own
    session, never the autopilot's, where the web is off: five steps on current sources, ending in the owner's
    decisions. It changes no file, and a page it fetches passes Claude Code's own permission check
    (incident-platform backlog #0-397).
13. **The queue as it stands.** `plugins/autopilot/bin/autopilot-backlog [n]`, typed by the owner (`!` in a session), no
    model: the next `n` open groups of `.ai/plan/queue.md` on the base branch as origin has it, with the progress, and each
    row done, in progress (the branch, pull request or clone), can start (a ready row by the autopilot's own rule, a human-only
    one when Open with its dependencies done) or waits, with why. In progress is a branch named `/0-N-` here
    (`/0-N-0-M-` for two items), a pull request of the pin's repository whose title names `backlog #0-N` (its
    `CONTRIBUTING.md`), or a clone in a directory beside this one, of either repository, off its base branch, whose branch
    or else whose directory names the item (incident-platform backlog #0-422); GitHub not answering makes every row no
    local branch or clone holds unknown, never "can start"; a queue or backlog `scripts/check-queue.sh` refuses is an
    error with its reasons, since the autopilot then starts nothing. Two queue rows that would write one file of their
    Touches are a warning, a reason to look and not a ban (incident-platform backlog #0-403). It writes nothing;
    `git fetch` first for the newest.
14. **What a run cost.** A run that records its outcome leaves `traces/<run id>.json` in git's own directory
    (`$(git rev-parse --git-path autopilot)`), beside the state whose history names the run: per agent call its stage,
    round, model, tokens by kind, time and the commits it added, and the run's totals
    (`scripts/run-trace.sh`, from Claude Code's transcripts of the session; incident-platform backlog #0-204). What
    could not be read is `not measured`, with the reason, and never stops the run. The files are local: a clone deleted
    takes them with it. The audit reads them (`scripts/audit-costs.sh`): a period's costs beside the one before it. For one run in more detail (tools, programs, refusals), while Claude Code keeps its
    transcripts: `scripts/run-summary.sh <the run's wf_ directory>`.
