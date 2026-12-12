# The format of a product's protected-path list

The list itself is the product's (ADR-0070 decision 4): which paths no agent of the factory writes, which files every
verification runs, which runtime state the hooks guard. The product names it in `.factory/autopilot.json`,
`protectedPaths.file` (the scripts read `.ai/rules/protected-paths.md` by a path of their own until #0-372 AC6, the
same file today). Its format is the plugin's, because the plugin's scripts and hooks read it
(`scripts/_protected.sh`), and is this.

- **Three lists, each between its two markers**, one marker on a line of its own:
  - `<!-- protected:start -->` … `<!-- protected:end -->`: the Owner-only paths. A change to one needs the owner
    (`changed-paths.sh`); an item whose `**Touches:**` names one is not autopilot work (`next-item.sh`,
    `check-queue.sh`); every reviewer answers `NEEDS_HUMAN` on a diff that touches one (`review/_common.md`).
  - `<!-- build-config:start -->` … `<!-- build-config:end -->`: what every verification runs (a build wrapper, the
    pinned runtimes). A change to one needs the owner too.
  - `<!-- runtime:start -->` … `<!-- runtime:end -->`: the autopilot's own state and git's, not repository content;
    the hooks protect it, and nothing reads it from a diff.
- **One entry per line**, `` - `<path>` — <why> ``: the path in backticks first, then its reason. A path ending in `/`
  is a directory and everything under it; any other path is one file. Every character of a path is literal (no
  pattern).
- **Fail closed:** a missing file, a missing marker or a list with no entry fails its reader. For the Owner-only and
  build-configuration lists, which a change is judged against, every reader then treats the change as needing the
  owner; the runtime list is read only by CI's `check-protected-paths.sh`, which then fails.

Text outside the markers is the product's, for its readers. The file is on its own list, so no agent edits it.
