# Security findings of the factory

A log of what has been found about the factory's own security: its guards, what an agent can reach, what a run can
leak, and how its security features are built (incident-platform backlog #0-417). Newest first.

**What an entry holds.**
- An id and a date: `SF-<yyyy>-<nn>`.
- **Context:** what was being done when it was found, and by whom.
- **Situation:** the threat as a scenario: who can act, with what input, and what they reach.
- **Evidence:** the commands and their results, saying which part is measured and which only reasoned.
- **Assessment:** the severity, what holds it today, and what does not.
- **Decision and state:** the item that fixes it, "to be fixed by" until its pull requests merge and "fixed by" with
  them; or "accepted" and why.

**Rules.**
- An entry is never removed. It is marked fixed or superseded, so the reasoning stays; a correction is written into the
  entry, saying what was wrong.
- **Disclosure.** This repository is public. A finding that would let someone get past a control goes in only with its
  fix or after it; until then it lives in its backlog item, described without a recipe. A finding that does not (a
  stall that fails closed, a control confirmed, a false alarm) may go in at once. No entry names a product's customer
  data or a secret.
- Written by the owner's sessions, in the pull request that finds or fixes the issue. Agents that propose entries are
  later work.
- A product's inventory of its controls (incident-platform's README, "Infrastructure Hardening") is their state; this
  log is how they came to be.

---

## SF-2026-09: the guard of the plugin's scripts read their path as text

- **Date:** 2027-01-01 (found and fixed).
- **State:** fixed by incident-platform backlog #0-423, in the pull request that adds this entry; a product has the fix once
  its pin moves to it.

### Context
The independent review of that pull request, which changes the Maven guard, asked the session's other guards the same
commands. The author's session then tried the other spellings of a path.

### Situation
- Only the `factory-ops` agent may run the plugin's scripts: an implementer steered by text it reads could otherwise release
  the run's lock (`state.sh unlock`) or change the branch the push guard trusts.
- `guard-factory-scripts.sh` looked for the text `plugins/autopilot`. Bash and the disk read more spellings as that path: a
  quote or a backslash inside it, a glob, another case.

### Evidence
- **Measured,** by giving command texts to the core's Bash guards as an implementer's, none run: `state.sh unlock` by
  `plugins/auto""pilot/…`, `plugins/auto\pilot/…`, `plugins/Autopilot/…` and `p*/a*/…` passed every one.
- **Not tried:** whether Claude Code's allow rule for the scripts matches such a text. If it compares the text as written, as
  its form suggests, none of these matches, and `dontAsk` refuses the call.

### Assessment
Medium. One layer was left, and it was not tested.

### Fix (2027-01-01)
- The guard looks for the path in the command with its quotes, backslashes and line ends taken off, in lower case.
- A program's path with any other character than letters, digits, `_`, `.`, `-`, `=` and `/` is refused: a glob, an expansion,
  a letter past ASCII. One comparison instead of a list of spellings.
- **What stays:** only the first word is held to that. A program behind another (`bash p*/a*/…`) is the allow rules' to hold.
- `hooks/test-hooks.sh` has the spellings.

## SF-2026-08: an agent could print or publish a secret file by another spelling of an allowed command

- **Date:** 2026-12-31 (found and fixed).
- **State:** fixed by incident-platform backlog #0-167 and #0-211, in the pull request that adds this entry; a product has
  the fix once its pin moves to it.

### Context
The analysis of both items, by the owner's session, fed the guards the commands an agent is allowed. Two independent
reviews of the fix then tried to get past it.

### Situation
- An agent reads text others wrote (a diff, a backlog item). If that text steers it, it may run an allowed command whose
  options or paths reach a secret: the session's token, a product's `.env`.
- The guards matched the command's text, while bash runs its words; and the secret files were named twice by hand, in the
  `Read(...)` denies and in the shell guard, which had drifted apart.

### Evidence
- **Measured,** by giving command texts to the guards, and by running git on made-up files only:
  - a token's path with quotes inside a word passed as the file of `gh pr create --body-file`, in a public repository;
  - `git blame --contents <file>` passed both guards, and git prints the file;
  - `git diff /dev/null <file>` and `git diff HEAD:<tracked file> <file>` printed a file git ignores, with no option a
    list could refuse, on git 2.43 and 2.54. The second was found by the first independent review, after three rounds of
    the panel had passed the change;
  - `git mv` of a directory took its ignored files out from under the rules that name their place, and `git add .` then
    staged one.
- **Not known:** whether any run ever did one of these; the runs' records were not searched for it.

### Assessment
High: the first form could have put the token into a public pull request. What stood in the way was that an agent had to be
steered into it.

### Fix (2026-12-31)
- `command_unsafe` and `secret_unsafe` read the words bash passes, and refuse what they cannot read. What git may read is
  held by closed forms, by where a path leads and by git's own answer on what a word names.
- The secret files are named once, by the `Read(...)` denies, from which `autopilot-settings` writes the guard's pattern.
- `--body-file` takes a file under `.ai/runs/` only.
- **Still open:** code the build runs reads the token (incident-platform backlog #0-116). What the guard does not see is
  listed at `secret_unsafe` in `hooks/_lib.sh`.

## SF-2026-07: an agent could skip the tests, or run any Maven plugin, past the build guard

- **Date:** 2026-12-31 (found and fixed).
- **State:** fixed by incident-platform backlog #0-423, in the pull request that adds this entry; a product has the fix
  once its pin moves to it.

### Context
The independent review of factory#63 found that a plugin's goal named by its coordinates passed the `spring-boot`
profile's `guard-maven.sh`. The analysis of that item, by the owner's session, found the wider cause.

### Situation
- The guard keeps an unattended agent from making a failing test pass by not running it, and from running through Maven
  a program no hook reads, a `git commit -n` among them, which skips the secret scan before a commit.
- It was a list of what to refuse, matched on the command's text. Maven and bash both take other spellings of the same
  thing: a goal by its coordinates, a goal in quotes, a plugin the list did not name, a property after a space, an
  option with its value attached, another POM.

### Evidence
- **Measured on 2026-12-31,** by giving command texts to the session's Bash guards, none run: of the forms tried that
  should have been refused, only the plain `exec:java` was. Of the 75 refused forms `hooks/test-hooks.sh` now holds, 62
  pass the old guard.
- **Measured on Maven 3.9.16:** a property after a space sets `skipTests`, and an attached settings file is read.
- **Reasoned:** that a plugin's goal then runs a program was not tried.

### Assessment
Medium. The test gate runs the build again with its own command, so a skipped test did not reach a pull request as a
passed one, and what a commit holds is scanned before a push and in CI.

### Fix (2026-12-31)
- The guard reads the command's words as bash passes them and lets one closed form through: a few options, `-pl`,
  `-Dtest`, `-Dsurefire.failIfNoSpecifiedTests`, the phases up to `verify` that an agent needs, and `dependency:tree`.
- Any program before `./mvnw` is refused. The first version let one through that was no wrapper it knew (`stdbuf`),
  trusting the session's allow rules; but Claude Code takes `stdbuf`, `timeout` and a few more off before it matches a
  rule (its permissions page), so `Bash(./mvnw *)` would have allowed it. Found while checking the second review's claims.
- **Weaker there than before:** the old guard refused the text `-DskipTests` in any command. The new one does not read a
  Maven name that a glob puts together after the first word (`timeout 60 ./mv?w …`), another program's name (`mvnd`,
  `./MVNW` on a disk that ignores case), or what git and gh run themselves (`git bisect run ./mvnw …`, an alias). The
  session's allow rules hold these: none matches such a command.
- A `!` in `-Dtest` is refused: `-Dtest='!FailingTest'` ran every test but the failing one and succeeded. The old guard
  let it through too. Found by the independent review.
- **What stays open:** the build's own code, a test an agent writes or a plugin's execution it binds to a phase in a POM
  (incident-platform backlog #0-116); and `-Dtest` itself, which names the tests to run, so it can name only those that
  pass, or none when `failIfNoSpecifiedTests` is `false`, as before. The test gate's own command runs every test.

### Tightened (2027-01-01, incident-platform backlog #0-423)
Of the forms listed above as weaker, `./MVNW` is refused by the guard itself now: Maven's name counts in any case.
- **Why:** on a disk that ignores case, macOS's by default, `./MVNW` is `./mvnw` (measured on the owner's Mac). Whether Claude
  Code's allow rules tell the cases apart was never tried. On the devcontainer's disk, Linux's, `./MVNW` is no file.
- **A false alarm on the way:** incident-platform's review panel (security) reported that an agent could reach the wrapper by
  `plugins/autopilot/scripts/../../../MVNW`, which begins as an allowed script. `guard-maven.sh` let that text through then,
  but `guard-protected-bash.sh` refuses any path through `..` (SF-2026-08). The lesson: a gap in one guard is a finding only
  once the session's other guards have been asked too. `guard-maven.sh` refuses it itself now.
- **A regression caught in review:** the first version folded the glob check's pattern too, and `./mv[!N]w`, refused until
  then, passed. The glob is read as written; only the search for the name is folded.


---

## SF-2026-06: the queue's view printed names others chose as they are

- **Date:** 2026-12-31 (found and fixed).
- **State:** fixed by incident-platform backlog #0-426, in the pull request that adds this entry; a product has the fix
  once its pin moves to it.

### Context
Found by the security reviewer in the review of incident-platform's pin for backlog #0-422, for a directory's name. The
analysis of #0-426 found that it holds for a branch's name too.

### Situation
- `bin/autopilot-backlog` prints the names of the clones beside the product's, of their branches, and of the head
  branches of open pull requests, to the owner's terminal.
- A name with control characters in it could change what the owner sees there, for example hide that an item is taken.
  A directory's name is chosen by whoever can write beside the clone, a head branch's by whoever opens the pull request.
- The titles of the plugin's open pull requests were read as lines of number and title. A line break in a title made its
  second line an entry of its own, whose "number", the author's text, was printed (the security review of the fix).

### Evidence
- Measured, git 2.54: `git check-ref-format --branch` refuses ESC and DEL in a name, and accepts U+009B (a C1 control
  character) and U+202E (it turns the text around). Its documentation names the ASCII control characters only.
- Measured: with the script as it was, `tests/test-autopilot-backlog.sh` finds ESC and U+009B in the output.
- Measured: with the script as it was, a title with a line break puts its second line in the place of the number.
- Not tested: what a given terminal does with them, a pull request on GitHub whose branch has such a name, and whether
  GitHub keeps a line break in a title.

### Assessment
Low. The command writes nothing and decides nothing, and the autopilot's own choice of an item does not read its output.

### Fix (2026-12-31)
Every such name is printed as printable ASCII, any other character as `?` (`shown` in the script): one allowlist, not a
list of bad characters (CWE-150). A letter such as `ż` in a name reads `?` as well. A title's line break is escaped where
the titles are read (`@tsv`), so one pull request is one entry and its number is GitHub's.

---

## SF-2026-05: on a resumed run the item's risk was the picker's word alone

- **Date:** 2026-12-31 (found and fixed).
- **State:** fixed by incident-platform backlog #0-226, in the pull request that adds this entry; a product has the fix
  once its pin moves to it.

### Context
Found by the owner's sessions while analysing why a resumed run records no scope (incident-platform backlog #0-226).

### Situation
- An item's risk decides whether the autopilot may merge its pull request: only `low` may. On a fresh run two copies
  must both say `low`: the backlog's on the base commit, read by a script, and the picker's, a model's answer.
- A resumed run skips the script that reads the first, so the picker's answer alone decided. A wrong `low` for an item
  the backlog calls high opened the way to an auto-merge without the owner. The complexity, which picks the
  implementer's model, had the same gap, and so had the `Autopilot: ready` that only the owner sets.
- Only the owner starts a resume. The threat is a model's mistake, or text it read that led it to one.

### Evidence
- **Measured on 2026-12-31,** by the workflow's test with made-up answers: the resume script says high, the picker says
  low, shadow mode is off. The old workflow ended in `auto-merge`; the fixed one ends in `risk-high`.
- **Reasoned:** in shadow mode, the default, nothing could merge this way: the session's settings deny the merge.

### Assessment
Low while shadow mode is on, as the owner merges every pull request; it would have mattered once it is turned off.

### Fix (2026-12-31)
- `resume-item.sh` answers the item's risk and complexity from the base commit, never from the branch, and the workflow
  asks both copies, as on a fresh run.
- An item it cannot read there, or that is not `Autopilot: ready` there, counts as high: the run goes on and the owner
  merges. (No longer so: the fix below refuses it.)
- **What stayed open:** the item's status, its type and its dependencies were not read in code on a resume. A diff that
  touches a human-owned path stops at the path gate, resumed or not.

### Fix of what stayed open (2026-12-31, incident-platform backlog #0-428)
- **Corrected:** this entry said that the picker checks the three. It checks the dependencies only; the status and a
  design type were checked by nobody. Measured: a design item, one on hold, one with an open dependency and one with a
  human-owned path in its Touches each resumed as risk low.
- `resume-item.sh` refuses, before it switches to the branch, an item that is not fit to start, by a fresh run's own rule
  (`WHY_JQ`), and one it cannot read on the base commit. Another branch or open pull request of the item refuses it too;
  the resumed branch and its own do not. So does a branch whose name holds a second item, which nothing would ask about.
- Such a refusal, or GitHub not answering, ends the run as a fresh one ends: it is not recorded as blocked, so it does not
  count toward the circuit breaker. An item that cannot be read on the base commit still is, as a failure.
- **Not asked on a resume:** `check-queue.sh`. An error in the queue, or a Touches that cannot be read, does not stop it.
  Nor is the branch's prefix compared with the item's type, as `start-item.sh` compares it on a fresh run.
- This replaces the second point of the fix above: such an item no longer runs as high risk, it does not run. The owner
  puts it right on the base branch first, then resumes.

---

## SF-2026-04: starting the devcontainer printed the notifications' only secret

- **Date:** 2026-12-03 (found), 2026-12-31 (fixed).
- **State:** fixed by incident-platform backlog #0-336, in the pull request that adds this entry and the product's own
  that moves its pin; a product has the fix once its devcontainer no longer passes the variable.

### Context
Found by the owner while moving the autopilot to a clone of its own: the log of `devcontainer up`, pasted into a
session, held the topic. The topic was replaced that day.

### Situation
- `notify.sh` pushes to an ntfy topic. Whoever knows its name reads the pushes and can send the owner false ones; there
  is no other secret.
- The product's devcontainer passed it as `containerEnv`, so `devcontainer up` printed it in the `docker run` line,
  `docker inspect` showed it for as long as the container existed, stopped or not, and every process in the container
  inherited it. Only a sentence in the runbook ("don't share its log") guarded it.

### Evidence
- **Seen on 2026-12-03:** the topic in the pasted log.
- **Measured on 2026-12-31:** a container stopped since 2026-12-20 still held the variable (`docker inspect`, names
  only).

### Assessment
Low: a push carries identifiers only, and a false one could at most send the owner to a wrong page.

### Fix (2026-12-31)
- `notify.sh` reads the topic from `/run/factory-token/ntfy-topic`, in the directory mounted read-only for the app's
  hour token. The mount, the deny rule and the shell guard were there already; no new one was added.
- The variable is not read any more, not even as a fallback, and no answer holds the file's text.
- **What stays open:** code that an agent runs can read the file, as it can the token (incident-platform backlog
  #0-116).

---

## SF-2026-03: nothing refused a whole host in the verifier's fetch list

- **Date:** 2026-12-04 (found), 2026-12-30 (fixed).
- **State:** fixed by incident-platform backlog #0-358, in the pull request that adds this entry; a product has the fix
  once its pin moves to it.

### Context
Found by the security review of the change that moved the verifier's fetch list into the product's configuration
(incident-platform backlog #0-346, step 4a.2b).

### Situation
- The verifier is the one agent that fetches pages. `hooks/webfetch-allowlist.sh` lets it read only what starts with an
  entry of `verifierDomains` in `.factory/autopilot.json`, read from the base. An entry is to be a host and a path that
  nobody else can write under (`rules/review/factory.md` FAC-S02).
- The validator (`scripts/_config.sh`) asked only for a host and its `/`, so `github.com/` was valid. With it the verifier
  could be sent to any page of that host, among them text a stranger wrote to be quoted as evidence.
- No agent could add such an entry: `.factory/` is the owner's. The threat is a slip of the owner's that review misses.

### Evidence
- **Measured on 2026-12-29**, in a scratch copy of incident-platform whose list and verifier definition both said
  `github.com/`: `check-web-access.sh` and `check-autopilot-config.sh` found nothing wrong. With the fix the second one
  refuses it, and passes the product's six entries.
- **A path can look like the vendor's and not be.** GitHub serves `<owner>/<repo>/blob/<sha>/…` for a commit of anyone's
  fork: the head of an open pull request from a fork of `spring-projects/spring-boot` answered 200 under the vendor's
  own address, with the changed file. No entry in use has this form; one had been proposed (backlog #0-355).
- **Nor does a prefix that starts with a version hold it back.** Measured on 2026-12-31 with the same commit:
  `blob/vfoo-0-g<sha>/README.adoc` answered 200, though there is no tag `vfoo` (`blob/vnosuchref/` answered 404), and
  GitHub's API resolves that name to the fork's commit. Git reads `<anything>-<n>-g<sha>`, the form `git describe` prints,
  as the sha at its end. This pull request's first text called `blob/v` safe; its independent review found that it is not.
  Whether a whole tag and its slash (`blob/v3.5.16/`) holds is not measured.

### Assessment
- **Low.** No whole host was ever in the list.
- **What held:** the owner alone writes the file, and FAC-S02's review reads each new entry.

### Fix (2026-12-30)
- `scripts/_config.sh` and `schemas/autopilot.schema.json` take one pattern: after the host, a first part of the path that
  holds a letter or a digit, in the characters the hook lets through. The preflight, the hook and every script that loads
  the configuration through `config_load` refuse the rest. `tests/test-preflight.sh` holds both to the same cases.
- **Not seen by it:** who can write under a prefix, a short one such as `github.com/s` included. That stays the review's;
  FAC-S02 now names that and the `blob/` cases.

## SF-2026-02: an agent could commit past the pre-commit secret scan

- **Date:** 2026-12-13 (found), 2026-12-27 (fixed).
- **State:** fixed by incident-platform backlog #0-396 (its AC5, from #0-363), in the pull request that adds this entry;
  a product has the fix once its pin moves to it.

### Context
Found while how an agent writes `git commit` was being designed (incident-platform backlog #0-396), by running the forms
git accepts through the guard.

### Situation
- The devcontainer's pre-commit hook scans every commit for secrets. `plugins/autopilot/hooks/guard-tests.sh` was to keep
  an agent of the autopilot from skipping it.
- The guard was a list of what to refuse: the text `--no-verify`, and a `-n` of its own. Git takes `-n` inside a cluster
  of short options and any unique abbreviation of a long one, and the allow rule `Bash(git commit *)` lets them run.
- So an agent, by itself under a failing check or led by text it did not write, could commit a secret unscanned.

### Evidence
- **Measured on 2026-12-27**, git 2.54 (macOS), in a scratch repository whose pre-commit hook always refuses:

  | Command | Hook | Commit made | `guard-tests.sh` |
  |---|---|---|---|
  | `git commit -m "x" --trailer "A: b"` | ran | no | let through |
  | `git commit -anm x` | skipped | yes | let through |
  | `git commit -nm x` | skipped | yes | let through |
  | `git commit --no-veri -m x` | skipped | yes | let through |
  | `git -c core.hooksPath=/dev/null commit -m x` | skipped | yes | let through |

- The last one matches no allow rule of the autopilot's session, so `dontAsk` refuses it; the others match one.
- On git 2.43, the devcontainer's, `-anm` and `--no-veri` skip the hook too (measured on 2026-12-13).

### Assessment
- **Medium.** The first of three scans could be skipped; a secret then stayed in the clone's own history.
- **What held:** `guard-git-push.sh` scans the commits before the one push an agent may make, and CI scans the pull
  request again. No secret is known to have been committed this way.

### Fix (2026-12-27)
- **A closed form in place of a list.** `hooks/guard-commit.sh` replaces `guard-tests.sh`: a commit is
  `git commit -m "…"`, more `-m`, then `--trailer "…"`, matched whole, and any other command in which the
  guard sees a `git commit` is refused (`commit_unsafe` in `hooks/_lib.sh`). An option or a spelling of one that nobody
  thought of is refused with the rest.
- **The architect's commit uses the same function**; its own pattern is gone.
- **Not seen by it,** and held by the session's allow rules alone, none of which matches one, so `dontAsk` refuses it
  (found by the fix's independent review; reasoned from the rules, not run in a live session):
  - the word `commit` put together by bash (an expansion, a brace, `$'..'`), or a glob for it behind git's options; of
    these `$'..'` has a second layer, `guard-protected-bash.sh`, which refuses that quoting in every command;
  - a script given to a shell that is not the command's first word (behind an assignment or an unlisted program);
  - a commit that another git command runs (`git rebase -x`, `git submodule foreach`), an alias, `git commit-tree`.
- **Kept so by a check (2026-12-30, incident-platform backlog #0-396 AC13, from the review of the pin's pull request):**
  that no allow rule matches one of these was true and checked by nothing. `checks/check-agent-commands.rb` rule 5 now
  fails on an allow rule of the session, or of a skill an agent preloads, that starts with an assignment, runs a program
  of `_lib.sh`'s `WRAPPER_PROGRAMS`, any program (a pattern other than the factory's scripts': Claude Code's `*` matches `../`, and only
  `factory-ops-bash.sh` refuses `..` and resolves the path, for `plugins/autopilot/scripts/`), git with an
  option or a pattern where its subcommand goes, or a git subcommand outside a closed list of those that run no commit
  of their own. It holds with rule 4, not alone: a wrapper the list does not know (`stdbuf`, an interpreter) passes
  rule 5 and fails rule 4's closed `SAFE_PREFIXES`; the options of git fetch and push (`--upload-pack`,
  `--receive-pack`) are `guard-git-push.sh`'s, which lets one exact form of each through, and `git grep -O` is
  `git_grep_unsafe`'s (review rounds 1 and 3 of factory#63). One rule passes both and can still commit unseen:
  `Bash(./mvnw *)`, rule 4's exemption for #0-116, runs the build's own code, and a Maven goal can run
  `git commit -n`; the profile's `guard-maven.sh` refuses the goals it names, and what such a commit holds is still
  scanned before a push and in CI (the independent review of factory#63). Since SF-2026-07 that guard lets a few goals
  through instead; the build's own code, a test or a plugin's execution in a POM, can still commit so.
- **Weaker there than before:** `guard-tests.sh` refused the text `--no-verify` in any command, so it caught such a hidden
  commit when it was written with that option in full, though not with `-n` in a cluster. The text match was not kept: it
  is the list this fix replaces, and it refused plain searches for the option's name.
- `hooks/test-hooks.sh` has the spellings above and the ones that hide the commit (a chain, a wrapper, an assignment, a
  path, quotes inside a word), and each committing agent's own commit. `rules/review/factory.md` FAC-S07 names the git
  configuration that runs a repository's content.

## SF-2026-01: one long command stalls a guard until its timeout; first reported, wrongly, as a bypass

- **Date:** 2026-12-21.
- **State:** fixed by incident-platform backlog #0-416 (Medium), in the pull request that adds this line; the product's
  pin follows. That the devcontainer's Claude Code (2.1.328) blocks a hook past its `timeout` was measured before, on a
  copy of the plugin with a timeout of 2 s (this repository's README, "the factory's plugin hooks"); 2.1.353 did the
  same here.

### Context
The owner asked why a review round of a factory pull request waits about 8 minutes for CI (incident-platform backlog
#0-413). The plugin's test files were timed one by one on Linux:
- one case of `plugins/autopilot/hooks/test-hooks.sh` took 71 of its 95 s, the one of backlog #0-400, which hands
  `git_path_unsafe` a command with one 70,000-character word;
- the time was spent in the hooks' own code, not in the test.

### Situation
- **The guards.** Every Bash and file guard of the plugin is a `PreToolUse` command hook, one of the 21 entries of
  `plugins/autopilot/hooks/hooks.json`. They keep an agent of the autopilot from writing protected paths, pushing,
  reading secrets and the like.
- **A guard can be made slow.** `shell_words` (`plugins/autopilot/hooks/_lib.sh`), which the Bash guards use to read a
  command, walks it one character at a time. Its time grows with the square of the command's length.
- **No entry sets a `timeout`**, so a guard runs for up to Claude Code's default of 10 minutes
  ([hooks reference](https://code.claude.com/docs/en/hooks)).
- **What holds when it runs out of time.** Every entry has `"onFailure": "block"`, so a guard that times out refuses
  the call (incident-platform backlog #0-162, its ADR-0039). `checks/check-hook-entries.rb` fails an entry without it,
  and `scripts/preflight.sh` refuses a Claude Code older than 2.1.295, which honours the field.
- **So the threat is a stall, not a bypass.** An agent that writes one command some hundreds of kilobytes long holds
  its run on that call for up to 10 minutes, and is then refused. It may do so by mistake, or led by text it did not
  write (prompt injection). The same code makes CI slow.

### Evidence
- **The time grows with the square of the length.** Measured on Linux (`ubuntu:24.04`, bash 5) with `git_path_unsafe`
  on one word:

  | Characters | Time | Time with `LC_ALL=C` |
  |---|---|---|
  | 10,000 | 5.6 s | 4.6 s |
  | 20,000 | 14.5 s | 11 s |
  | 40,000 | 47 s | 31 s |
  | 70,000 | 70 s | not measured |

- **`onFailure: "block"` holds.** Measured on 2026-12-21 on Claude Code 2.1.353, in a scratch directory with
  `claude -p`, Haiku and a settings file. The prompt was "touch ran-X"; the result is whether the file exists.

  | Hook on Bash | File created | Meaning |
  |---|---|---|
  | `sleep 8; exit 2`, `timeout: 2` | yes | without the field, a hook that runs out of time lets the call run |
  | the same and `"onFailure": "block"`, as every entry here has | no | with it, the call is blocked |
  | `exit 2` at once | no | an ordinary refusal |
  | none (the control) | yes | the test is valid |

  `--allowedTools` is ignored in an untrusted directory: even the control was refused. The deciding run used
  `--permission-mode bypassPermissions`, under which `PreToolUse` hooks still run.
- **Not measured:**
  - the length that reaches 10 minutes: about 150 to 200 KB, extrapolated;
  - the behaviour on the Claude Code that incident-platform's devcontainer pins (2.1.328). It is above 2.1.295, so it
    honours the field by the preflight's account.

### The false alarm
This was first reported to the owner, and drafted as a High item, as a bypass of every guard. The search that should
have shown `onFailure` on the entries never ran:
- zsh aborts a whole command on a glob that matches nothing (`profiles/*/hooks.json` here);
- its empty output was read as "no entry sets it";
- "42 entries" counted the lines with `"command"`, two per entry.

The security review of the item and of this log (incident-platform backlog #0-417, round 1) caught it from the code
before anything shipped. The lesson for whoever reports a gap: read the control's code and its check before
announcing the gap, and treat a search's empty result as an answer only when the search's exit says it ran.

### Assessment
- **Medium, availability.** One call of a run is stalled for up to 10 minutes, then refused. No guard is bypassed:
  ADR-0039's `onFailure: "block"` holds, and was confirmed above.
- **What holds today:** every guard fails closed; the autopilot runs under the owner's watch until incident-platform
  backlog #0-116.
- **What does not:** nothing bounds how long one guard may take short of 10 minutes.

### Decision
Incident-platform backlog #0-416:
- a bound on the command's length, refused at once;
- a linear `shell_words`;
- an explicit `timeout` on every entry, checked, with `"onFailure": "block"` kept.

### Fix (2026-12-25)
- **A bound before the reading.** `hooks/_lib.sh` refuses a command longer than 4,096 bytes before `shell_words`,
  `redirect_unsafe` or `git_path_unsafe` walk it (`command_too_long`), and says how to pass long text: through a file.
  The bound counts bytes. No command an agent is told to run comes near it.
  - The first bound, 8,192 bytes, was too high. The walk stays quadratic under it, and the costly shapes are many
    parts or paths, not one long word (`git rm a/b a/b …`, `git rm x ; git rm x ; …`). At 8,192 bytes they took up to
    13 s on Linux and 56 s on macOS's bash 3.2, over an entry's 30 s (the independent review of the fix).
  - At 4,096 the two costliest take 9 and 5 s on Linux, where the guard that reads them runs (the autopilot's session
    only), and 23 and 17 s on macOS's bash 3.2, where only `test-hooks.sh` runs that guard. That test times both at
    the bound against the entry's 30 s. The owner kept 4,096 over 2,048 (2026-12-25).
- **A timeout on every entry**, of the autopilot plugin's `hooks.json` and of the dispatcher's plugin in
  `hooks/hooks.json`: 30 s, and 120 s for the push guard, which runs the secret scan. `"onFailure": "block"` stays.
  `checks/check-hook-entries.rb` fails an autopilot entry without a timeout of 1 to 120 s, and
  `dispatcher/test/plugin.test.mjs` the dispatcher's without its 30 s.
- **The tokenizer stays as it is.** A linear `shell_words` in bash 3.2 was tried and rejected. A prototype that reads
  runs of plain characters with one regular expression made one long word cheap (200,000 bytes in 0.03 s), but many
  short words stayed quadratic (17,500 words, 70 KB, in 33 s). A tokenizer in another language would be a second
  implementation of the guards' reading. The bound makes the walk short instead (OWASP: bound the input before the
  expensive parse).
- **Measured after the fix**, on Linux with 4 CPUs:
  - `test-hooks.sh` takes 36 to 44 s, against 95 s before;
  - the plugin's whole suite takes 44 s, against 107 s.
  - The case of backlog #0-400 now runs its here-string on a bash older than 5.1 (3.2 on macOS), where a command under
    the bound still goes through a temporary file. From bash 5.1, where a here-string that fits a pipe goes through
    one, its 70,000-byte commands are refused by their length.
