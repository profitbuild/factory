# The format of a commit message

The one description of it (backlog #0-396): the committing agents, the owner's ship step and a
product's own conventions point here and do not repeat it. `plugins/autopilot/bin/check-commit-message` holds it:
in an autopilot session `guard-commit.sh` runs it on every `git commit` before the commit exists, with
`--require-backlog`, and refuses a message that does not keep it.

## A code commit

```
fix(orders-service): keep the queue's version on a retry

Why: a retry lost the version, so two workers took one order and the
second overwrote the first.

- The retry reads the version again before it writes.
- Constraint: the version is read in the transaction that writes it.
- Rejected: a lock per order; the queue holds thousands at once.

Backlog: #0-25
Co-Authored-By: <name> <noreply@anthropic.com>
```

- **Subject:** what changes, at most 72 bytes, in the product's Conventional Commits form. No `(backlog #0-N)` at its
  end: the item goes in its trailer. A number that is the content stays (`docs(backlog): add #0-395`). Then an empty line.
- **`Why:`** the problem and its effect, one or two sentences. Not what changed: the subject, the list and the diff say
  that. The label stays, so a missing reason is seen.
- **The list:** after the `Why:`, at least one point and at most about five, each `- ` and one line or two: what the
  diff does not show by itself. `Constraint:` (what the next change must not break) and `Rejected:` (what was not
  chosen, and why) only when there is one; an architect reads them back before it plans (`agents/architect.md`). At
  least one point, because git reads a one-line `Why:` with nothing after it as a trailer.
- **Trailers**, the last paragraph, known keys only:
  - `Backlog: #0-N`, one line per item; every commit of an autopilot run has one (which one is not checked: the run's
    branch and its start commit name the item);
  - `Co-Authored-By: <name> <address>`, the attribution the session names.
- **No line begins with `#`:** git reads such a line as a comment and puts the trailers above it (`#0-204 takes the
  rest` as a line of its own); make it a point (`- #0-204 takes the rest.`) or begin it otherwise.
- **Not in it:** files, test results, review verdicts or rounds, the author's confidence (the diff and the pull request
  hold them, or they are a claim with nothing behind it), and what an ADR says (name the ADR instead).
- **About 100 words** besides the trailers: past that the check warns and lets it through. The warning goes to the
  check's stderr, which the owner's ship step is to show once it runs the check (backlog #0-396's last step); `guard-commit.sh` refuses only on a refusal, so an agent's commit
  passes it without the warning, and the length is the owner's to judge when the item ships.
- A `Constraint:` whose breach breaks the code also has its Javadoc or its test: the next agent meets those every
  time, a commit only when it asks.

## A technical commit

A commit whose staged paths are all under `.ai/` or are a `BACKLOG*.md` at the root: a run's start, plan, close and
pull request record, a block's state, the owner's backlog edits. It is the subject and its trailers; a line of body
(the run's id) may stand between them, except in an agent's command list: there a technical commit's example is the
subject and its trailers alone, since `check-agent-commands.rb` judges a listed commit with a body as a code commit. Each records a stage of its own, so they stay commits of their own; a merge
title of `main` that is the pull request's keeps them out of the list a reader of `git log --first-parent` sees.

```
chore(autopilot): start backlog #0-25

Autopilot run 20261102-113931.

Backlog: #0-25
```

One code path among them makes it a code commit, which needs the `Why:` and the list.

## In an autopilot session

A commit is one command of its own, the one form `guard-commit.sh` lets through:

```
git commit -m "<subject>" -m "Why: <the problem and its effect>" -m "- <a point>" --trailer "Backlog: #0-25" --trailer "Co-Authored-By: <name> <noreply@anthropic.com>"
```

Each `-m` is a paragraph (git puts an empty line between them); a paragraph may hold several lines. No `"`, `\`, `$`
or backtick inside the quotes, so no double quotes in the message.
