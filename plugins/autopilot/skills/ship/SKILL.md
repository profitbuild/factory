---
name: ship
description: The owner's ship step - commit a finished, reviewed change on its branch, run the plugin's test gate and secret scan on that commit, and only if they pass push it, open the pull request and close its backlog item
argument-hint: "[short description of the change]"
disable-model-invocation: true
---

Ship the current change: $ARGUMENTS

The one step that commits, pushes and opens a pull request, and only because the owner typed it (backlog #0-397). The
change is already designed, implemented and reviewed: do none of that here, however small it looks. Something
unfinished or untested: stop and say so.

**The order is the safeguard: commit, gate, push.** The secret scan reads commits, so a gate before the commit passes
over a secret in an uncommitted file (measured, #0-397), and it may test files the commit leaves out. A commit that fails
is still on this machine alone, where it can be rewritten; what is pushed cannot be taken back.

**No `allowed-tools`, on purpose** (tested on Claude Code 2.1.358): a rule with a wildcard for `git commit -m` also runs
`--no-verify` unasked, and the guard that holds an agent's commit to one form does nothing in the owner's session. So
the owner's own permission mode decides on each command that writes, tests or leaves the machine. A refused command is
reported, never done another way.

Run every command from the repository's root, one at a time. `<base>` is `baseBranch` of `.factory/autopilot.json`.

## 1. What is shipped

`git fetch origin`; a fetch that fails stops here. `git symbolic-ref --short refs/remotes/origin/HEAD` must print
`origin/<base>`: the branch can change its own configuration, and everything below measures from `<base>`. Another
branch, or none: show both to the owner and ask. Then `git status --short`, `git diff HEAD` and
`git log --oneline origin/<base>..HEAD`. Three cases:
- uncommitted changes: they are the change;
- none, but commits `origin/<base>` does not have: the change is already committed, so step 3 only checks its messages;
- neither: say so and stop.

## 2. The branch

- **On `<base>`**: create the change's branch, `git switch -c <prefix>/<name>`: a prefix the product's `CLAUDE.md`
  names for the owner's branches (never `branchPrefixes` of the configuration, which are the autopilot's), then the
  number of every backlog item it works on, then a short kebab-case name (`fix/0-25-0-31-orders-queue-version`: the
  queue's view and the owner's other sessions read from it that the items are taken; no item, no number).
  Commits already on the local `<base>` that origin does not have: stop and ask.
- **On any other branch**: stay on it. Stop and ask when its name does not fit the change or
  misses an item of it (a branch not yet pushed can be renamed, `git branch -m`), or when it is stale: when
  `git merge-base --is-ancestor origin/<base> HEAD` fails (the base moved on), or when it was pushed and
  `git ls-remote --heads origin <branch>` prints nothing (merged and deleted).

## 3. The commit

1. Stage the files of this change by name, never `git add -A`. A file that is not part of it: ask the owner what to do
   with it before committing, since the gate needs a clean tree. Never stash, move or delete it yourself.
2. Write the message to `.ai/runs/ship/commit-message.txt` in the format of `plugins/autopilot/rules/commit-format.md`
   (read it), with the product's types and scopes from its `CLAUDE.md`, a `Backlog:` trailer per item, and the
   attribution this session names. Check it against the staged files:
   `plugins/autopilot/bin/check-commit-message < .ai/runs/ship/commit-message.txt`. Refused: correct it and check again.
   A warning about its length: shorten it if you can, else show the owner the warning.
3. `git commit -F .ai/runs/ship/commit-message.txt`, never with `--no-verify`. A hook that refuses it stops the ship.

A fix of an earlier try of this skill goes into that same commit (`git commit --amend -F …`), as long as it is not on
origin. Commits made before this skill ran: `plugins/autopilot/bin/check-commit-message <commit>` on each that is not on
origin, merge commits aside; show the owner what it refuses, and rewrite one only at their word.

## 4. The gate

`git status --short` must print nothing. Then two looks at the branch, since the gate runs its code on this machine and
is the only thing that reads its commits before they are public:
- **Whose commits.** `git log origin/<base>..HEAD --format=%ae%x20%ce`, against the address of
  `git var GIT_AUTHOR_IDENT`, without regard to case. An author or a committer who is not the owner (GitHub's own
  `noreply@github.com` as the committer aside): name them, and ask before the gate runs. An address is
  only what the committer wrote, so this finds another's honest commit, not a disguise: ship only a branch the owner made.
- **Whose scanner.** `git diff --name-only origin/<base>...HEAD`. The gate takes the scan from the branch, so a change
  under `.factory/` or `plugins/` (the gate's own scripts), or of the script `secretScan.command` names or beside it,
  can weaken the scan that clears it: say which file, and ask before the gate runs.

Then `plugins/autopilot/scripts/run-tests.sh --working-tree ship 1 origin/<base>`: the build and tests of the modules
the branch changes, and the secret scan of its commits, against the base the pull request opens on (without it the gate
takes origin's default branch, which may be another). With the tree clean the flag tests the
commit; it is there so that a module the branch adds to the configuration is built too, which the base's configuration
does not name. Give it time: it is a whole build.

Go on only when all three hold; otherwise **push nothing**:
- `status` is `pass`;
- no line of `summary` says `the secret scan did not run`. The gate lets that pass for a review; here nothing would read
  the commit before it is public;
- `head` is what `git rev-parse HEAD` prints, and `git status --short` still prints nothing.

`fixable`: show the failing tests, and ask whether to look into them. Never skip, weaken or comment out a test. `stop`:
show the reason. A secret in a commit is not cleared by a later one: the commit that holds it is rewritten, with the
owner's word, and the gate run again. Never print the value.

## 5. Push and pull request

1. `git push -u origin <branch>`. Never a force push: a branch that needs one is the owner's to settle.
2. `gh pr list --state open --head <branch> --json number,url`. One is open: the push updated it, go to step 6 with its number.
3. Write the body to `.ai/runs/ship/pr-body.md`: `## Summary` (what changed and why, in points), `## Tests` (what the
   gate built and its result, or that no module changed), `## Notes for reviewers` when something could look like a
   mistake and is not (and `/autopilot:challenge`'s line, when it ran), and the attribution this session names. Write the
   title, one line, to `.ai/runs/ship/pr-title.txt`: the commit's subject; with several commits, what they do together.
4. Scan both before they are public (backlog #0-436; no scan of the commits reads them, and no hook does it in this
   session): `bash <secretScan.command of the configuration> --text < .ai/runs/ship/pr-title.txt`, then the same with
   `pr-body.md`. Anything but exit 0 on both, a scan that could not run included: create nothing, show the owner the
   rule and the line, never the value. The text is reworded at their word and scanned again; an allow marker does not
   count in it.
5. `gh pr create --base <base> --head <branch> --title "$(cat .ai/runs/ship/pr-title.txt)" --body-file .ai/runs/ship/pr-body.md`:
   the files just scanned, never the text typed again. A title or a body changed later with `gh pr edit` is scanned the
   same way first.

## 6. The backlog

Only when the change finishes an item, and after the pull request exists, so that its number is known. In `BACKLOG.md`
remove the item's row, and move its section, unchanged but for its status (`Done, PR #<number> (<date>)`), to the end of
`BACKLOG-DONE.md`'s "Details"; add the row
`| <n> | <what was delivered>; details in [the section](#<anchor>) | PR #<number> |` to its table, `<anchor>` being
GitHub's slug of the moved heading (lower case, punctuation dropped, spaces as `-`). An item with a criterion or an
owner's step still open is not finished: say which, and leave it.

Commit it as step 3 does, `chore: close backlog #<n>`. No module changed, so instead of the gate run the scan alone,
`bash <secretScan.command of the configuration> origin/<base> HEAD`: exit 0, or push nothing. Then `git push`.

## A backlog or queue change

A change `/autopilot:ready` or `/autopilot:plan-backlog` made is on the branch that skill created and takes the subject,
the title and the body its last steps name; it closes no item. `ready`'s body has a `## Ready check`, the item's
`**Ready check.**` paragraph copied: without that paragraph stop and ask, never write it from memory (the pipeline audit
reads it). A queue's table is copied from `.ai/plan/queue.md`.

## Stop and ask

- The change looks like more than one logical commit: ask whether to split it.
- The type, the scope, the prefix or the item is not clear.
- New logic has no test.

End with the pull request's link, what the gate ran, and anything left for the owner. Never merge.
