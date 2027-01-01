# Review rules: the AI factory

Owned by the maintainer; agents never edit it. Written for backlog #0-161 (2026-10-24): every round of the
review of #0-160 reported as `ruleGap` that no rule covered the factory, so a defect in it (a hook that fails
open) could only be non-blocking. Rewritten as invariants on 2026-10-28 (backlog #0-115): each rule says what is
true of the factory, and its "Check:" line what to look for in a diff. No id changed its meaning, none is retired.
The list of checks that was section 3 moved into the rules each check backs, so a rule and what checks it are
read in one place (FAC-A01's reason, applied to this file).

Read by `review-security` (the `FAC-S` rules) and `review-architecture` (the `FAC-A` rules), and only when the
diff touches a path of the **Owner-only** list of `.ai/rules/protected-paths.md` (the one list, as it is on
`main`; a change outside it costs nobody anything to read). `/autopilot:review` decides it and says so in your task;
ADR-0038 records why. The rules belong to those two dimensions: a blocking finding cites one by id like any
`SEC-`/`ARC-` rule, and a reviewer of another dimension reads none of this file. Not read by the implementer or
the architect: no autopilot item can change these paths.

**Every change this file judges is the owner's own pull request**, and the owner merges it through the ruleset's
bypass, which skips the required checks as well as the review (ADR-0034). No rule here is "Enforced by"
(`_common.md` defines the two labels); one that became so would hold because the owner merges only once CI is green,
or names the red job and its outside reason (CLAUDE.md "Working style"), not because a red check stops the merge.
`check-factory-guards.sh` ("Changes that need the owner") passes on the owner's PRs, so it backs no rule of this
file; what it looks for is other dimensions' rules (GEN-08, MIG-02, K8S-08), reviewed there.

Read `.ai/context/security.md` "AI factory" first (why the verifier has the network, where each list lives)
and the ADRs of the area "AI factory" (`.ai/decisions/README.md`). Most of the wiring is checked by scripts,
named under the rules they back: spend a finding on what they cannot see, which each "Check:" line names (intent,
a new channel, a new combination of powers).

## 1. Security (`review-security`)

- **FAC-S01 The rule of two.** No agent has all three of: reading text that the change under review or someone
  outside controls (a diff, a PR or issue, a web page, claims written by a reviewer who read the diff), reading
  anything secret or beyond its task, and sending data out (a network tool, `gh` that writes, a push, the path of a
  URL it fetches). The verifier reads claims and fetches, so it reads only the gate's files (#0-160, ADR-0037). A
  change that gives an agent the third is blocking. A subagent that a skill starts in the owner's own session, with no
  guard of the plugin, counts as an agent here. The one exception is a change the owner made themselves, where an ADR the
  owner accepted says so and the skill checks the authors and committers of the branch's commits (`/autopilot:challenge`,
  ADR-0076; what is not committed rests on the owner's word), or a pull request of the factory that its own app opened
  for the owner's sessions, or the owner did (`/autopilot:challenge factory#<n>`, ADR-0076 as amended by #0-424: from a
  branch of the repository, not a fork, its opener as GitHub authenticates it, its head the one the panel reviewed
  clean, its target `main`, whose commands the subagent runs; only while the owner and the app alone can push there, since the opener is not proof of who pushed later: a
  change that gives another writer access ends this exception): it takes the diff out of the first of the three, and nothing else, so the subagent's brief limits what it reads to the change, the base commit and the output of the
  product's checks, and forbids any other text, whatever tool offers it. Check: for every agent whose tools, hooks, scopes, allow rules or
  brief (the prompt a skill gives it) the diff changes, which of the three it has after the change; name the three and the agent.
- **FAC-S02 The network.** Only an agent whose definition names `WebFetch` fetches, and only what
  `plugins/autopilot/hooks/webfetch-allowlist.sh` allows: `https`, a host *and* path prefix, no query string. An entry is a
  path prefix nobody else can write under, never a whole host (`_config.sh` refuses one, backlog #0-358, and no more than
  that: `github.com/s` passes it and opens every account whose name starts with `s`; who can write under a prefix is
  yours to judge). On GitHub `<owner>/<repo>/blob/` is not such a prefix: it also serves the commits
  of anyone's fork, by their sha. Nor is `blob/v`: `v<anything>-<n>-g<sha>`, a name of the form `git describe` prints,
  is served as that commit though no such tag exists (SF-2026-03). A host opened in `.devcontainer/init-firewall.sh` is
  open to every process of the container and by IP, so to every site on the same addresses. `WebSearch` stays denied. A new external service is `NEEDS_HUMAN` (`_common.md`). Backed by: `check-hook-entries.rb` (only the
  verifier names `WebFetch`, none `WebSearch`, backlog #0-390), `check-web-access.sh` (the hook in the plugin's `hooks.json` with no option, its mode chosen
  by the session, backlog #0-346, the autopilot's allow
  rules equal the hook's hosts, the firewall opens each) and the hook's own tests (`test-hooks.sh`). Check: a new or
  widened entry of the allow-list, and who else can write under its prefix; a host opened in the firewall, and which
  other sites share its addresses (say which: a shared front end).
- **FAC-S03 Tools and scopes.** Every agent declares `tools:`, and one that reads untrusted text has the narrowest
  tools its task needs. A read-only agent runs `readonly-bash.sh`; one that writes runs `write-scope.sh` with the
  narrowest prefixes; one that can send reads by `read-scope.sh`, with file names, not a whole directory the
  branch's code can write to (review round 3 of #0-160). A widened scope, or a scope dropped from one of its places,
  is a finding. No allow rule or skill's `allowed-tools` entry is a wildcard over a command with an option that
  writes a file or runs a program (`git show *` and `git diff *` take `--output=<file>`, `--ext-diff`), unless a
  hook of that session refuses the option: pre-approved means no prompt, in a session that reads the change (review
  round 2 of #0-161; #0-165 removed them from `/autopilot:review` and `/autopilot:accept`, and #0-397's `/autopilot:ship`
  has none; a product's own ship skill is the product's to clean). No allow rule or
  `allowed-tools` entry of an autopilot session runs a program that can remove or move a path it does not name
  (`rm`, `find`, `mv`, an interpreter, `git clean`, a wrapper such as `env`): the shell guard sees only a command
  that names a path (#0-235, ADR-0054). The runtime state the factory trusts to decide (the lock, `state.json`, the
  factory-ops marks, the seed and isolation records, the record that the hooks are live, the stop switch) is in git's
  own directory (`git rev-parse --git-path autopilot`, #0-236), which git never tracks, stages or removes on a switch,
  and which the protected entry `.git/` keeps from the shell guard and the file tools: a file the workflow, a hook or
  the preflight trusts to decide a gate that lives anywhere an agent's allowed command or the branch's own code could
  have written it before it is read is a finding (code run through the build is the one exception, #0-116). A new
  `SAFE_PREFIXES` entry of `check-agent-commands.rb` whose program can, or that is wider than the allow rules it
  covers, an allow rule whose text holds a shell operator, or an `EXEMPT_RULES` entry without a concrete reason, is a
  finding. `git_path_unsafe` (`_lib.sh`; `git_runtime_unsafe` until #0-372) reads git's path forms against the
  protected entries; a change that drops a form it refuses is a finding. A path write the shell
  guard can read as words (`git add|rm|mv|checkout|restore`, `mkdir`) is read so, each path resolved (`./`, `//`,
  `/./`, `..`) and compared with the protected entries without regard to case, and for a write that changes the tree
  also with what holds one: a protected directory named without its slash, or an ancestor of one (`.ai`, the root),
  counts as that path (#0-354: `git mv plugins old; git mv x plugins` put a session's own hooks where the plugin
  loads from); a guard that matches such a write as text only, or drops the ancestor, is a finding. An output
  redirection to a file and git's `--output` are refused whatever the path (#0-372 AC9). A guard that reads words
  handles every quoting bash takes or refuses it (`$'..'`, `$".."`: `\x67` is a `g`), reads a path in the bytes a
  case-insensitive disk folds or refuses them (`pluginſ` is `plugins` on APFS), and matches a git long option in
  every abbreviation git takes (`--pathspec-fr=`, `--outp=`); it reads, or refuses, a command over lines, a comment
  (`#'` turned the reading of the next line), a heredoc, and an assignment or a wrapper before the program
  (`GIT_WORK_TREE=. git rm`, `env git mv`, any program before it, not a list of wrappers), and a path as the program
  it is given reads it (git's pathspec takes `\` as a glob's escape: `A\GENTS.md` is `AGENTS.md`); one that does not is
  a finding (review rounds 1 and 2 and the independent review of #0-372 b2). The text patterns stay as the
  second line: they resolve the spellings a path takes without changing first (`//`, `/./`): one that checks the
  literal spelling only is a finding (review round 3 of #0-235: `git log --output=.ai/runs//LOCK` overwrote the
  lock). What a git command may read is held by a closed form or by where its paths lead, not by a list of bad options
  alone (`command_unsafe`, #0-167: `git diff /dev/null .env` and `git blame -S .env` printed a secret with no option a
  list named). The secret files are named once, by the `Read(...)` denies, from which `autopilot-settings` writes the
  shell guard's pattern (#0-211): a second list by hand is a finding.
  A mode of a guard hook
  that lets a command through by its first words allows its options and arguments too, so it names the forms it
  allows, and an argument that reads outside the repository's tracked files (a directory whose own files a tool
  loads, a renderer pointed at a directory) is one of them only when the hook checks where it leads (#0-182). Backed by:
  `check-web-access.sh` (the verifier's exact read scope in the plugin's `hooks.json`), `check-hook-entries.rb` (every
  agent declares `tools:`, backlog #0-390, and each agent's guard is keyed on it in `hooks.json`, backlog #0-346) and
  `check-agent-commands.rb` rule 4 (every Bash allow rule starts with a safe prefix or is a reasoned exemption, and
  holds no shell operator) and `test-hooks.sh` (the forms `git_path_unsafe` and `redirect_unsafe` refuse).
  Check: a widened `tools:`, scope or prefix, or a scope dropped from one of its places; a new allow rule,
  `allowed-tools` entry or hook mode, and every option and argument of the command it lets through.
- **FAC-S04 A guard fails closed.** Every way a PreToolUse guard can fail ends in `exit 2`: its helper does not
  load, `jq`/`python3` is missing, the input does not parse or is empty, an argument is unknown, an unset variable
  under `set -u`, a tool it runs fails. Claude Code treats any other exit code as a non-blocking error and runs the
  call (#0-162, ADR-0037). The two exceptions are those of the guards of the owner's own calls in
  every session, the profile's (`profile-hook.sh`, and a profile's migration guard, `guard-migrations.sh`, which it runs; backlog
  #0-346 AC5, ADR-0070's amendment): without `jq`, and with a configuration on the base that cannot be read (a base
  ref that does not exist, a file missing, malformed or refused by the validator), they warn and let the call through
  in the owner's session, so that a session on a machine or clone without them, or on a branch that changes the
  validator, does not break (CI's edited-migration check still compares with the PR's base); the autopilot's session
  refuses both in `profile-hook.sh`, which decides whose session it is before it needs `jq` (`autopilot_only`'s rule,
  `FACTORY_SESSION` or `dontAsk`, through `python3` or a raw match of the call). A hook that reads the configuration (`base_config`: `guard-git-push.sh`, `webfetch-allowlist.sh`,
  `profile-hook.sh`) refuses when it cannot. A hook that cannot start or times out is blocked by Claude Code, through
  `"onFailure": "block"` on every hook entry (ADR-0039). Backed by: `test-hooks.sh` (its fail-closed table runs each
  hook into the failures it lists) and `check-hook-entries.rb` (every entry is in the plugin's
  `plugins/autopilot/hooks/hooks.json`, backlog #0-346, and is a command hook with `onFailure: "block"` and a `timeout`
of 1 to 120 s (backlog #0-416), not `async`, a
  hook of `plugins/autopilot/hooks/` with plain arguments and a row in that table; every hook a profile's `profile.json`
  names is an executable file of its `hooks/` with a row in `PROFILE_FAILS_CLOSED`, and nothing else is there; no settings file, and no frontmatter
  of an agent, skill or command, subdirectories too, carries hooks; the plugin's manifest and root load nothing else; no
  `disableAllHooks`; no key repeated in one map). Check: a new or changed failure path of a hook, which the table does not list yet, and the
  exit code it ends in; blocking if not 2, with the call it lets through as `impact`.
- **FAC-S05 No secret within reach of an agent that can send.** The secret-file deny rules of both settings files
  apply to it, its read scope excludes them, and a path check counts as no check for a file the branch's own code
  could have written: a symlink, a second hard link, a file under `.ai/runs/` before the gate wrote it (#0-160; the
  runtime state the gates trust, FAC-S03). `.gitignore` is no control: it is not protected, and one emptied, or one
  deeper in the tree that takes a file back (`!*.env`), lets a plain `git add .` stage what it hid. What holds is a
  clone for the autopilot with none of the owner's secrets in it, and the scan of every commit and push, which knows a
  secret by its name or its form and passes a file that holds a bare key alone (measured, #0-427). Check: a new read
  path, scope or file an agent that can send reaches, and who could have written it before the agent reads it.
- **FAC-S06 The owner's decisions stay the owner's.** The session denies keep a session from merging past the
  ruleset (`--admin`, the API), approving a PR, changing the rulesets, environments, secrets or collaborators, or
  running `repository-settings.rb plan`/`apply` (ADR-0034, #0-131, #0-154), and the autopilot's `gh pr merge` deny
  keeps shadow mode. Removing or narrowing one is blocking, whatever it is for. Check: every removed or changed deny
  of `.claude/settings.json` and `.claude/settings.autopilot.json`, and every new allow rule or hook mode that would
  let one of those commands through. (`repository-settings.rb check` compares GitHub's own settings, not these
  denies.)

- **FAC-S07 Git configuration that runs what the repository holds.** Some of git's configuration makes a plain git
  command run a program, or read more configuration: `core.hooksPath` and `core.fsmonitor`, `include.path` and
  `includeIf.*.path`, a filter driver (`filter.<name>.clean`, `smudge`, `process`), a diff or merge driver
  (`diff.<name>.command`, `diff.<name>.textconv`, `diff.external`, `merge.<name>.driver`), an alias that starts with `!`.
  Set to a path the branch can write, or to a driver whose program is one, it runs a branch's code in the session of
  whoever runs `git status`, or replaces the pre-commit scan with the branch's own hook (#0-363). No script, image,
  settings file or instruction of the factory sets one to a path in the working tree: a hook is installed where a
  checkout does not change it, as a file of `.git/hooks` or in a directory only root writes that the system's
  `core.hooksPath` names (a devcontainer's image). The autopilot's session is denied `git config`, and `git -c … commit`
  and `GIT_CONFIG_*` before a commit are refused by `commit_unsafe` (`_lib.sh`). Backed by: `test-hooks.sh` (the forms of a commit
  outside the closed one), and `check-agent-commands.rb` rules 4 and 5 together: rule 4's closed SAFE_PREFIXES decides which programs an allow
  rule may run at all (a wrapper or a pattern over a directory of code fails there), and rule 5 adds whether it may
  commit unseen (an assignment or a wrapper first, git with an option before its subcommand, or a git subcommand that may
  commit; backlog #0-396 AC13); the options of git fetch and push are `guard-git-push.sh`'s, one exact form of each. Check: every `git config`, `git -c`, `GIT_CONFIG_*` and gitconfig file the diff adds or changes, the
  key it sets and who can write what it points to; a `.gitattributes` line that names a `filter=`, `diff=` or `merge=`
  driver, and where that driver is configured.
- **FAC-S08 A limit on an agent lives where the agent cannot write.** An instruction that forbids or limits what an
  agent may run, read or change is in a file of the Owner-only list, never only in a file or a block an agent may edit
  (`CLAUDE.md`'s `agent-editable` blocks, `.ai/context/`): what is there an agent can drop on its own branch, and the
  path check does not compare it. An editable block holds what may go out of date without weakening anything: the
  forms of commands, and paths. What this does not see: the file is read only for a diff that touches an Owner-only
  path, so a limit only added to such a block, with none touched, meets no reviewer of this rule; one moved out of an
  Owner-only file does. Check: an instruction the diff moves or adds to such a file or block: does it still hold if
  the agent it limits deletes the line? A limit there that an Owner-only file or a hook also holds is not a finding.
- **FAC-S09 A new identity has the least power.** A new GitHub App, token or key, and a new bypass actor of a ruleset,
  has the fewest permissions and reaches the fewest repositories and refs that do its work, and README "Infrastructure
  Hardening" says where its key lies, how long its token lives and what it can still reach. So does a permission or a
  ref added to an existing one. Check: each permission and each ref the diff adds, and the call that needs it; one with
  no such call is a finding, as is an identity that section does not name.

## 2. Architecture (`review-architecture`)

- **FAC-A01 One list per control.** A control's list (protected paths, the WebFetch allow-list, the pinned
  tools) lives in one file that code reads; a copy exists only where the last line of defence must not parse it,
  and a Factory guards check fails when the copy drifts, both ways: a copy that holds an entry the list lacks fails
  too (#0-122: ten copies had drifted; #0-168: the copies claimed `.node-version` before the list had it). Backed
  by: `check-protected-paths.sh` (the protected-path copies) and `check-web-access.sh` (the allow-list's). The same holds
  for a value the product's configuration names: a guard or a script reads it from there, or a check compares its copy.
  A script made after another one, with differences it needs, is compared by a check where one can; for such a script
  alone, a header that names its original is enough, so that who changes one finds the other. Check: a new list, value or script the diff writes a second time, and the check that
  compares it; a second list or value without such a check is a finding.
- **FAC-A02 Agents' answers fail closed.** A missing, malformed or unsourced answer of an agent stops the item or
  counts as not settled, never as an approval: the workflow validates it (`valid()`, the schemas) and a fallback
  goes the cautious way (`verifyClaims`: a `verified` without source and quote is `unverifiable`). A path that turns
  "no answer" into progress is blocking. Backed by: `test-autopilot-workflow.mjs` (the known paths, against a fake
  `agent()`). Check: every new or changed branch of a workflow that reads an agent's answer, and where it goes when
  the answer is missing, malformed or the call throws.
- **FAC-A03 Every stage leaves a record.** A stage or agent output that decides anything reaches the PR
  (`ship-record`) and the audit's stage table (`plugins/autopilot/rules/audit.md`): what the PR does not show, the owner cannot
  check and the audit cannot count (#0-160: the reviewers' `unverified` lived only in a schema). Check: a new stage,
  agent or decision field, and the line of `ship-record` and of the stage table that carries it.
- **FAC-A04 A guard the autopilot relies on is session-level.** A hook that limits an agent is an entry of the
  plugin's `plugins/autopilot/hooks/hooks.json` keyed on `agent_type`, never a frontmatter hook: an agent of a plugin
  ignores them, and Claude Code promised them neither in `claude -p` nor to the agents a `Workflow` spawns (review
  round 2 of #0-160, ADR-0041 as amended by #0-346). A guard of the autopilot's own session returns in the owner's
  (`autopilot_only`). Backed by: `check-hook-entries.rb` (no settings file or frontmatter carries hooks, the required
  guards are wired in `hooks.json`, and an agent with Bash or a file tool has its guard keyed on it unless
  `UNGUARDED` names it, #0-186). Check: a guard whose scope is wrong for its agent's task
  (the check sees only that one exists), and a new `UNGUARDED` entry and its reason.
- **FAC-A05 A weaker layer is named.** A change that removes or weakens a control (a deny becomes an allow with a
  hook, a check becomes a warning) says so in its ADR and in README "Infrastructure Hardening" (CLAUDE.md "Security
  inventory"), naming what now holds it (#0-160: the bare WebFetch deny). Check: every removed deny, check, guard or
  failure mode in the diff, and the ADR and README line that names it; weakening without one is a finding.
- **FAC-A06 A value read from an agent's answer is typed.** A workflow that decides on a field of an agent's answer (a
  `factory-ops` script's JSON, a reviewer's verdict, the seeder's ground truth) types that field in the call's schema;
  naming only the required keys types nothing. A `factory-ops` answer allows only the script's fields, `factory-ops`'
  own `{error, exitCode}` and `_common.sh`'s failure, `{ok: false, reasons}`, so its reason reaches the stop
  (`additionalProperties: false`; the same `ERROR_FIELDS` and `answerOf` in each workflow that runs a factory script,
  `backlog-autopilot.js`, `audit.js` and `seed-bugs.js`, #0-175). With no required
  keys, the workflow checks each field it decides on before it relies on it: a failure must not read as "nothing to
  do" (`needsHuman` missing is not `false`). Untyped, the agent may answer every value as a string
  or wrap the JSON in another key (#0-174: `"ok": "true"`, `files` as one string; #0-176: every verdict's `blocking` as
  one string, so the Record phase threw). An untyped schema on an answer the workflow does not read (a notification, a
  record that only reaches the PR) is not a finding. **And what a script can read is not left to an agent's word:** a
  decision the workflow takes in code (whether an item may run, its risk, the merge mode) rests on a value a script read
  from the base commit; an agent's answer may only make it stricter. On a resume the picker's `low` alone opened the way
  to an auto-merge, and nothing refused an item on hold (#0-226, #0-428). Backed by: `test-resume-item.sh` (a resume
  refuses an item `WHY_JQ` refuses) and `test-autopilot-workflow.mjs` (`seed-bugs.js`: each
  factory script's answer and the panel's verdict; `backlog-autopilot.js` and `audit.js`: no `ops()` call without typed
  fields, and each script's answer against what it prints; the three workflows' `ERROR_FIELDS` and `answerOf` equal;
  every key a script's jq output names is in its schema, so a field added to a script fails the PR, not the run;
  #0-175). Check: a new or changed `schema` of an `agent()` call, and every field of it the workflow reads afterwards;
  for a decision, which script read its value, and from which commit.
- **FAC-A07 An empty answer is not a pass.** A script or a check that decides on what a command, an API or a search
  answered tells "nothing is there" from "nothing could be seen": an empty answer lets nothing through until the same
  read has shown that it sees what it looks for (it finds one it knows exists, or counts them all). GitHub gave an
  app's token without Issues read an empty list of issues, with HTTP 200 and no error (ADR-0034); `jq -e` of jq 1.6
  succeeds on no input at all (1.7 exits 4); a comparison of two empty files finds them equal. Backed by:
  `test-preflight.sh` (the preflight's reads of the stop issues and of the base branch's CI). Check: every new or
  changed read that a decision rests on, and what the decision is when the answer is empty.
- **FAC-A08 What moves keeps its meaning, its readers and its force.** A rule, a prohibition or an instruction that a
  change moves, rewords or puts behind a pointer says what it said before, no narrower, no wider and under no new
  condition, unless the item asks for the difference: a ban on a new dependency became a pointer to a file whose ban
  held only "without the item asking for it", and the panel saw it move, not change (#0-348). And nothing still reads
  a moved file at its old path, a script's exemption and a sentence in an agent's definition among them. The same
  holds for the state a run keeps: every reader and writer of it moves, and a stop, a lock or a count in force at the
  old place is refused, migrated or named for the owner, never passed over (#0-236: the gate went on looking for the
  lock at its old place, so its refusal never fired, and a stop left there would have been ignored). Check: the
  removed text beside the text that replaces it (behind a pointer, the text it points to), sentence by sentence,
  quoting both in a finding; a search of the whole tree, in any case and in prose too, for the old path and the old
  file name, each reader found named in the change: the name finds what the path does not (`$RUNS_DIR/LOCK`). Where
  the reviewer sees only the changed files (a pull request of `profitbuild/factory`), its description holds the search
  and its output (`git grep -n -i -F -e '<old path>' -e '<old file name>' <head>`): one without it is a finding, and
  never a claim for `unverified`, which the verifier cannot settle.
- **FAC-A09 A check is as tight as it says.** A check, or a parser that a gate decides on (whether an item may start,
  whether a path is protected), refuses what its own description says it refuses, and input it does not understand
  falls on the refusing side: a marker or an exemption out of its place, a block never closed, another case or
  spelling, a value cut at a separator inside it (a ` · ` in Touches hides a protected path after it, #0-406). A form
  it knowingly lets through is named in its description, with why that is safe and what else holds it, and is never
  one that lets a protected path or an item that is not ready through (two kinds pass the owner's own on purpose:
  `check-factory-guards.sh`, and the guards that return in the owner's session, FAC-A04 and FAC-S04); and each form it
  refuses has a case in its test, or the next edit loses it unseen. Check: for each new or changed check or parser,
  its description against its code, and which of these forms gets past it or has no case; either is a finding, with
  the input as its `impact`, and the fix adds that input to the test. How a guard reads a command and its paths is
  FAC-S03's.

## Other checks of these paths

Lint Workflows (`ci.yml`) runs actionlint, shellcheck of every tracked `.sh` (`check-shell.rb`), no download
outside `install-pinned-tool.sh` (`check-downloads.rb`), zizmor, the pinned tools against their publisher
(`check-pinned-tools.sh`) and the repository settings (`repository-settings.rb check`); Factory guards runs the
tests of the product's own checks, the escape markers' and the queue's checks; the plugin's tests (`tests/`,
`hooks/test-hooks.sh`) and the cases of its checks (`checks/`) run in `profitbuild/factory`'s CI (backlog #0-393). No rule of this file rests on
them: the rules for CI's supply chain are #0-136's. A check that is missing for a rule above is not a reason to
block; name it in `ruleGap` as a candidate.

## Output notes

For each finding: **What** (file and line), **What it lets through** (the `impact`: which agent, which call
or data, in which session — autopilot or the owner's), **Suggested fix** (the existing guard or list to use).

## Calibration

Added only by `/autopilot:apply-audit` from accepted audit recommendations. Empty until the first audit.
