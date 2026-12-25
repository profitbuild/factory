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
