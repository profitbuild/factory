---
name: challenge
description: An independent review of the current uncommitted change, or of a factory pull request (factory#<n>), by a subagent - a frozen patch and a fixed brief with no summary of the change; its whole report shown, then the session's summary of it
argument-hint: "[factory#<n>]"
disable-model-invocation: true
allowed-tools: Bash(git var GIT_AUTHOR_IDENT) Bash(git log refs/remotes/origin/HEAD..HEAD --format=%ae%x20%ce) Bash(git status --short) Bash(git ls-files --others --exclude-standard) Bash(git rev-parse HEAD) Bash(git rev-parse --show-toplevel) Bash(mkdir -p .ai/runs/manual) Bash(git diff HEAD --binary --output=.ai/runs/manual/challenge.patch) Bash(git hash-object .ai/runs/manual/challenge.patch) Bash(git diff HEAD --binary --output=.ai/runs/manual/challenge-now.patch) Bash(git hash-object .ai/runs/manual/challenge-now.patch) Bash(git show refs/remotes/origin/HEAD:plugins/autopilot/skills/challenge/brief.md) Read
---

An independent review of the current change by a subagent (backlog #0-377). The panel (`/autopilot:review`) reviews a
change dimension by dimension, read-only; a reviewer told to break it, and able to run it, found what the panel had
passed (#0-348 step 4c.1, #0-372 part a). Its edge was its task and what it could run, not a fresh session (#0-376's
Problem): every subagent starts from a fresh context, so this skill gives one that task, the frozen change and nothing
of its author's view of it. A subagent, not a second session the owner opens (the owner, 2026-12-10: it does what
the second session did, one step instead of four).

Use it on every change of the factory's code (no other independent review reaches one: the autopilot never works on the
factory's paths), and on any change that adds a check or moves a rule, after a clean `/autopilot:review`. Which changes
of the factory count is defined once, in the factory's `CONTRIBUTING.md`, the step "Challenge" (backlog #0-424); when
that cannot be read, or in doubt, the change counts.

Argument: $ARGUMENTS. Empty: the current uncommitted change of this repository, as below. `factory#<n>`: the pull
request `<n>` of `profitbuild/factory`, already committed in another repository, which this session reviews as files
(`/autopilot:review factory#<n>`) and has never checked out; the steps below change as "A factory pull request" says. Anything else (a bare number, more than
one argument): stop and ask which was meant, never fall back to the uncommitted change.

Only the exact commands of `allowed-tools` run without asking, as for `/autopilot:review` (backlog #0-165): `git diff`
takes `--output=<file>`, which writes anywhere, so each command here names its one file. Run every command from the
repository's root: the paths are relative to it, and the brief names the patch by the root's absolute path.

**Only a change the owner made in their own session.** The subagent has every tool and no guard of the plugin keyed on its agent
type (it is no plugin agent), it reads the diff, it runs the change's own code, and the owner's credentials (`gh`, the network)
are in its reach: the three parts the rule of two keeps apart (FAC-S01). On a change the owner wrote, the code it runs
is the owner's own; on a branch someone else wrote (a bot's, a contributor's) it would run theirs. The factory's own
app is no such bot: it commits for the owner's sessions, from the owner's container (the factory pull request's mode
below, which checks who opened the pull request, not only who wrote its commits). The owner typing
this command is the statement that the change is theirs: no model starts this skill (`disable-model-invocation`), and
the autopilot's session has no one to type it. Ask nothing (backlog #0-389: the owner, 2026-12-12; the question was
answered by reflex). What the owner's word cannot see, a branch checked out from someone else, is checked instead
(not for `factory#<n>`, whose script checks who the pull request is from: skip to "A factory pull request"):
`git var GIT_AUTHOR_IDENT` (the owner's address, between its `<` and `>`: git's own identity, which an exported
`GIT_AUTHOR_EMAIL` sets before `user.email`), then `git log refs/remotes/origin/HEAD..HEAD --format=%ae%x20%ce` (`%x20` is
the space: written as one, it splits the option in two and git fails, backlog #0-397; the author
and the committer of each of the branch's commits since the base: someone who amends or rebases the owner's commits
keeps the owner as author and is the committer). When either command fails, or the identity holds no address, stop and
say why: a check that cannot run is no pass. Compare the addresses without regard to case. When any author, or any
committer but GitHub's own (`noreply@github.com`, a merge made on GitHub, whose author is checked), is not the owner,
stop before Step 1 (this catches a branch checked out by mistake, not a forged address, which whoever commits can
write: the owner's word stands for the rest): name them, and point to
`/autopilot:review`'s "A branch you did not write" (read what the branch changes first) and to its panel, which runs
nothing of the change but its gate. No commit yet, or only the owner's: go on (README "Infrastructure Hardening";
ADR-0076 as amended by #0-389).

## A factory pull request (`factory#<n>`)

Backlog #0-424: the patch is the pull request's, frozen at the head the panel reviewed, in a clone of its own (the
challenge of factory#63 was made so by hand). The head is the newest `/autopilot:review factory#<n>`'s: the `head` of
the newest `.ai/runs/manual/factory-pr<n>-*/gate-r1.json`, by the file's modification time, since the directory's name
holds only the head (none: say the pull request has no review yet, and stop).
That file is written when the pull request is fetched, before any reviewer starts, so it alone shows no review: when its
`status` is not `pass`, or this session does not hold the panel's result for that head with nothing left to fix, say so
and stop.
Run `scripts/factory-admin/challenge-factory-pr.sh <n> --head <that head>`, the owner's script beside
`fetch-factory-pr.sh` (not in `allowed-tools`: the owner allows each run; a product without that script: say so and
stop). Who the change is from rests on what GitHub
authenticates, never on a commit's author alone, which the pusher writes (review round 1 of #0-424, security): it
refuses a pull request that is not open, one from a fork (`isCrossRepository`), one opened by anyone but the owner (the
`gh` login) or the factory's app (which commits for the owner's sessions; the product's script names it), one whose
head is not the reviewed head, one into another branch than `main` (the subagent takes its commands and tests
from the base, and only `main`'s were reviewed), and, as a second line, one with a commit whose author or committer is neither
(GitHub's own committer, `noreply@github.com`, excepted, as above). GitHub names who opened the pull request, not who
pushed its later commits: this rests on only the owner and the app having write access to `profitbuild/factory`, and
another writer ends the mode until it is decided again. Then it
clones `profitbuild/factory` into a new temporary directory outside this repository (the system removes it),
writes the patch of its change (`git diff --binary` from the merge base to the head) to `.ai/runs/manual/challenge.patch` and prints `{"repo", "base", "head",
"patch", "hash"}`; on a refusal it prints `{"error"}`: say it and stop. Anything else (no answer, one that does
not parse, a key missing or empty, a `head` other than the reviewed one): say so and stop. Its answer replaces the check of who wrote the
change and Step 1: `{repo}` is its `repo`, `{base}` its `base` (the merge base, a commit of that clone), `{patch}` and `{hash}` its own.
Step 2 and Step 3 are as below. In Step 4 the report is about this patch when both hold: `git hash-object
.ai/runs/manual/challenge.patch` still gives `{hash}` (the subagent ran the change's own code), and the pull request's
head is still the one frozen, `gh pr view <n> --repo profitbuild/factory --json headRefOid --jq .headRefOid` (the owner
allows it); otherwise its findings are about the earlier version. The line for the pull request's description names
the head.

## Step 1: Freeze the change

1. `git status --short`. Nothing changed: say so and stop.
2. `git ls-files --others --exclude-standard`. A new file `git diff HEAD` does not show would be missing from the
   patch: when it lists any, stop and ask the owner to mark them (`git add -N <file>…`, which stages no content), then
   run this again. Never mark them yourself.
3. `mkdir -p .ai/runs/manual`, then `git diff HEAD --binary --output=.ai/runs/manual/challenge.patch` (a new file
   marked with `-N` included), `git hash-object .ai/runs/manual/challenge.patch` (the patch's id), `git rev-parse HEAD`
   (its base) and `git rev-parse --show-toplevel` (to name the patch by its absolute path, and `{repo}`, the repository
   the subagent makes its worktree in). The patch is written over any earlier one: its id ties the report to it.

## Step 2: The brief

Read the brief as the base branch has it, `git show
refs/remotes/origin/HEAD:plugins/autopilot/skills/challenge/brief.md`, never from the working tree: a change must not
set the brief it is reviewed by (the rule of the reviewers' rules, #0-165; the independent review of #0-377, finding
1). Only when the base has no brief yet (the pull request that adds it) say so and read the working tree's copy. When the
base's brief has no `{repo}`, it is older than the factory pull request's mode: a `factory#<n>` cannot be challenged
with it, so say so and stop (the uncommitted change can). Take
the text after its `---` line exactly, with `{patch}` the
patch's absolute path, `{base}` the base, `{hash}` the patch's id and `{repo}` the repository that holds the base
(this one's root, or the clone of a factory pull request). Add nothing: no summary of the change, no list of
what to look for, no word on what you think of it, not even when you made the change yourself (#0-160, ADR-0037: the
review must not be steered by its author).

## Step 3: The subagent

Invoke one `general-purpose` agent (it can make the worktree and run the change's tests and checks, which a reviewer
of the panel cannot) with that brief as its whole prompt, and wait for its report. Do not edit the tree while it runs:
it reviews the frozen patch, and its worktree is apart from yours.

## Step 4: The report, then your summary

1. Check the report is about this patch: `git diff HEAD --binary --output=.ai/runs/manual/challenge-now.patch`, then
   `git hash-object .ai/runs/manual/challenge-now.patch`. A different id means the change moved while it ran: say that
   its findings are about the earlier version.
2. Show the owner the subagent's report **whole and as it came**, under its own heading, before any word of yours:
   the owner reads the reviewer, not the author's account of it.
3. Then, under a heading of your own, your summary: each finding with your view of it (true, not true, already known
   or deferred, and why), most severe first, and a proposal for each true one. Never drop a finding from the summary.
4. Change nothing: no edit, no commit, until the owner says which to apply (the owner's rule of the review: findings
   and a proposal first). The subagent never applies a fix either (its brief says so): the change keeps one author.
5. Once the owner has decided, give one line for the pull request's description, under its notes for reviewers:
   `Independent review: challenge <the patch's id, 12 characters>, <N> findings, <M> taken (#0-377)` (for a factory
   pull request, `… of head <the head, 12 characters>, …`, backlog #0-424), with the
   findings not taken and why in a sentence each. It is the record a later count reads (#0-374's judgement after the
   first uses, #0-376's measure of a challenger): nothing else keeps it.
