# ============================================================
# Every command form an autopilot agent's definition prescribes runs in an autopilot session (backlog #0-207 AC4).
#
# An agent in `dontAsk` (`.claude/settings.autopilot.json`) gets only the Bash commands an allow rule matches and its
# hooks pass; a refused call costs a turn and is not retried (two pickers lost six and seven calls on 2026-11-04, one
# of them its item). So each definition below names its commands in a marked list, with example values:
#   <!-- commands:start -->
#   - `git grep -n -A12 '^### 0-25\.' <sha> -- BACKLOG.md`
#   <!-- commands:end -->
# and this check takes every listed command and shows, for each agent the list is for:
#   1. it is none of the forms Claude Code refuses whatever an allow rule says, or that the hooks refuse: a separator,
#      pipe, redirect or substitution outside quotes, an unquoted glob, a `..` path, an absolute or `~` path,
#      `git -C`, `cd`, a recursive `cp`. A text match of a rule is not enough: run 20261106-203806 was refused
#      `cp -r .ai/work/_template .ai/work/0-197` although `Bash(cp -r .ai/work/_template *)` matched it as text, as
#      Claude Code does not let a rule run a recursive `cp` (#0-207's third case). These families are what such a
#      check cannot see, so the definitions do not use them;
#   2. an allow rule of `Bash(...)` matches it and no deny rule does, the rules of both settings files, as the autopilot
#      session merges them (`claude --settings .claude/settings.autopilot.json` on top of .claude/settings.json;
#      Claude Code's form: `*` any text, a trailing `:*` a prefix);
#   3. every PreToolUse hook that would see the call exits 0: the Bash entries of the plugin's hooks.json (backlog
#      #0-346; the `--agent` guards with the call's agent_type, in dontAsk mode, as the autopilot's session runs them),
#      run in a throwaway repository whose lock (`.git/autopilot/LOCK`, backlog #0-236) records the branch the list pushes
#      (`fix/0-25-orders-queue-version`), as a run's lock does.
#   4. no allow rule lets an agent run a program that can remove or move a path it does not name (backlog #0-235,
#      ADR-0054): every `Bash(...)` allow rule of both settings files, and of the `allowed-tools` of every skill an
#      autopilot agent preloads (`skills:`), starts with a prefix of SAFE_PREFIXES, or is in EXEMPT_RULES with its
#      reason. A closed list, not a list of dangerous commands: a program nobody has judged (`rsync --delete`,
#      `python3 -c`, `git clean`, `env rm`, a bare `Bash`) fails until it is. The runtime state the factory trusts
#      (the lock, state.json, the factory-ops marks, the stop switch) is in git's directory since backlog #0-236, out of
#      every diff, and guard-protected-bash.sh only sees a command that names it: this list is what keeps a program
#      that removes what it does not name (`rm -rf .git`, `find -delete`) out.
#      An exemption whose rule is no longer allowed is stale and fails.
#   5. no allow rule lets an agent run a commit that guard-commit.sh does not see (backlog #0-396 AC13): commit_unsafe
#      (_lib.sh) reads a command's own words, so a commit that a shell or a wrapper runs (`sh -c "git commit -n"`,
#      `env git commit`), or that another git command runs (`git rebase -x`, `git -c core.hooksPath=… commit`, an
#      alias), skips the pre-commit hook unseen, and only the allow rules keep it out (ADR-0075 as amended). So every
#      `Bash(...)` allow rule that rule 4 reads, its exemptions included, fails when its first word is an assignment
#      (`A=1 git commit *`), a program of _lib.sh's WRAPPER_PROGRAMS (read from there, one list), or a pattern other
#      than the factory's scripts' (`*`, `./*`, `src/*`, `/usr/bin/*`): Claude Code's `*` matches `../` too, so a
#      directory bounds a pattern only where a hook refuses `..` and resolves the path, and only factory-ops-bash.sh
#      does, for plugins/autopilot/scripts/; or when it is git and its second word is not a subcommand of
#      GIT_NO_HIDDEN_COMMIT: a closed list, so an option before the subcommand (`git -c`), a pattern (`git *`) or a
#      subcommand nobody judged fails until it is. Rule 4 asks whether a rule can remove a path, this whether it can
#      commit unseen: a prefix judged for the first (git rebase, say) is not judged for the second. The two hold
#      together, not rule 5 alone: a wrapper this list does not know (`stdbuf`, an interpreter) passes rule 5 and fails
#      rule 4, whose SAFE_PREFIXES is closed; and the options of git fetch and push are guard-git-push.sh's, which lets
#      one exact form of each through. One rule passes both and can still commit unseen, rule 4's exemption
#      `./mvnw *`: it runs the build's own code, a test or a plugin's execution bound to a phase, which can run
#      `git commit -n` (#0-116: no rule bounds it); the profile's guard-maven.sh lets only a few goals through (#0-423),
#      and a push is still scanned (guard-git-push.sh, CI).
# Which agents: every definition whose `tools:` holds Bash (none named: every tool) has a list, follows another's
# (ALSO_FOR), or is in EXEMPT with its reason; an exemption that names no such agent, or one that has a list after all,
# is stale and fails, as check-hook-entries.rb's UNGUARDED (backlog #0-186). A list that names no command fails.
# Decided in ADR-0050.
#
# What it does not see: Claude Code's own permission check beyond the families above (only a session in dontAsk
# shows it, by hand: #0-207's AC1), and whether the prose of a definition asks for a command its list leaves out
# (a reviewer's to judge: the list must hold every form the definition names).
# Usage: ruby check-agent-commands.rb [<a product's root>] [--hooks-for <agent>[,<agent>…] | --hooks-for none]
# profitbuild/factory's CI runs it on a made-up product, its cases first (test-agent-commands.sh, checks/run.sh: each on a
# changed copy of that product); a product runs it on itself, for its own two settings files (backlog #0-393).
#
# --hooks-for (backlog #0-338): rule 3 runs the hooks only for the agents named (a lead takes its ALSO_FOR followers),
# or for none. Every other rule still covers every form and every agent: they start no process. The hooks are what
# costs: 55 forms through 11 session hooks and the agent's own, ~770 processes a run, ~20 s on the runner; the 50 cases
# of test-agent-commands.sh each change one agent's list, one settings rule or the structure, and ran all of them (50 ×
# 770 processes, six of Factory guards' ten minutes, 2026-12-03). A case names the agents whose hooks its expected
# failure needs. An agent with no list, or the flag without a value, fails (fail closed); without the flag every hook
# runs, as a product's CI runs it on the product.
# Runs on the Ruby of .ruby-version (ADR-0040).
# ============================================================
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'
require_relative 'annotation'

# Whatever the locale: without one (a bare container) Ruby reads US-ASCII, and a file or a hook's answer with another
# character ended the check in an exception, not a finding (backlog #0-393).
Encoding.default_external = Encoding::UTF_8

args = ARGV.dup
HOOKS_FOR = if (i = args.index('--hooks-for'))
              value = args[i + 1]
              abort('check-agent-commands.rb: --hooks-for needs <agent>[,<agent>…] or none') if value.nil? || value.strip.empty? || value.start_with?('--')
              args.slice!(i, 2)
              names = value == 'none' ? [] : value.split(',').map(&:strip).reject(&:empty?).uniq
              abort('check-agent-commands.rb: --hooks-for names no agent (an empty list is not none)') if value != 'none' && names.empty?
              names
            end
abort("check-agent-commands.rb: unknown arguments: #{args.drop(1).join(' ')}") if args.size > 1
ROOT = File.expand_path(args[0] || '.')
# The plugin's agents (backlog #0-347, step 4b.1: they were .claude/agents/). EXEMPT, ALSO_FOR and --hooks-for name
# them by their definition's name; Claude Code gives their calls the agent_type `autopilot:<name>` (spike 4b.0), and
# the hooks run below get that. Only the plugin's: a product's own agent in .claude/agents/ is not one the autopilot's
# workflows start (they call `${AGENT_PLUGIN}:<agent>` alone), so no autopilot session runs its commands; its guard
# and its tools are still checked, by check-hook-entries.rb (review round 1 of #0-347).
AGENTS_DIR = File.join(ROOT, 'plugins', 'autopilot', 'agents')
AGENT_TYPE_PREFIX = 'autopilot:'
SETTINGS = %w[settings.json settings.autopilot.json].map { |f| File.join(ROOT, '.claude', f) }.freeze

# The product's base branch, as the generator puts it into the settings (`{baseBranch}`, bin/autopilot-settings): the two
# rules below that name it were `main`, and failed the generated settings of a product with another (the review of
# factory PR #42).
CONFIG = begin
  JSON.parse(File.read(File.join(ROOT, '.factory', 'autopilot.json')))
rescue SystemCallError, JSON::ParserError => e
  puts Annotation.error("cannot read .factory/autopilot.json: #{e.message.lines.first.to_s.strip}")
  exit 1
end
BASE_BRANCH = CONFIG['baseBranch']
unless BASE_BRANCH.is_a?(String) && !BASE_BRANCH.empty?
  puts Annotation.error('.factory/autopilot.json names no baseBranch')
  exit 1
end

# The list of a definition applies to the agents named here too (implementer-light reads implementer.md and follows
# it exactly); each is checked with the guards keyed on its own agent_type.
ALSO_FOR = { 'implementer' => %w[implementer-light] }.freeze
# The agents with Bash that keep no list, each with the reason: a guard of their own already fixes the forms they may
# run, and test-hooks.sh tests that guard (ADR-0050).
READ_ONLY = 'its Bash is readonly-bash.sh, one read-only git command per call (no pipe, chain or redirect), tested by test-hooks.sh'
EXEMPT = {
  'acceptance-reviewer' => READ_ONLY, 'planner' => READ_ONLY, 'ready-checker' => READ_ONLY,
  'review-architecture' => READ_ONLY, 'review-docs' => READ_ONLY, 'review-general' => READ_ONLY,
  'review-k8s' => READ_ONLY, 'review-migration' => READ_ONLY, 'review-performance' => READ_ONLY,
  'review-security' => READ_ONLY,
  'audit-pipeline' => "#{READ_ONLY}, plus gh's read commands (--gh-read)",
  'audit-reviewers' => "#{READ_ONLY}, plus gh's read commands (--gh-read)",
  'architect' => "#{READ_ONLY}, plus git add of its own paths and its one commit form (--architect, #0-203)",
  'factory-ops' => 'runs exactly the plugins/autopilot/scripts/ command the workflow names (factory-ops-bash.sh), never a form of its own'
}.freeze
# Rule 4 (backlog #0-235): the word prefixes an allow rule may start with, each with why the program it lets run
# cannot remove or move a path it does not name. A rule's words up to its first `*` must begin with one of them. Each
# prefix is as narrow as the rules it was judged on (review round 1 of #0-235): `gh pr checkout` (a git checkout) or
# `gh run download -D <dir>`, `git fetch --upload-pack=<cmd>` were never judged, so a rule allowing them fails.
SAFE_PREFIXES = {
  %w[ls] => 'lists', %w[jar tf] => 'lists a jar', %w[mkdir -p] => 'creates directories, removes nothing',
  %w[git status] => 'reads', %w[git log] => 'reads (--output as for git diff)', %w[git show] => 'reads (--output as for git diff)', %w[git rev-parse] => 'reads',
  %w[git merge-base] => 'reads', %w[git ls-files] => 'reads', %w[git blame] => 'reads', %w[git branch --list] => 'reads',
  %w[git diff] => 'reads; its --output writes the file it names, which guard-protected-bash.sh refuses however it is quoted (command_unsafe, #0-167)',
  %w[git grep] => 'reads tracked files; -O/--open-files-in-pager, --no-index and --untracked are refused by git_grep_unsafe (_lib.sh, #0-123)',
  %w[git commit] => 'records the index',
  # Safe since backlog #0-236 (exemptions until then) moved the run's state into git's directory, which git never
  # tracks, stages or removes: a path git reads is one of the working tree, and git_path_unsafe (_lib.sh) refuses one into or holding a
  # protected entry (`.git/` among them, so `git mv -f x .git/autopilot/LOCK` too), a glob, `-C` and the like.
  %w[git add] => "stages the paths it names; -f, which would stage ignored files (the product's local secrets), is refused by git_path_unsafe",
  %w[git rm] => 'removes the tracked paths it names, never one under git\'s directory, where the run\'s state is (#0-236)',
  %w[git mv] => 'moves the tracked paths it names; a directory that holds ignored files, which would move with it, is refused by git_path_unsafe (#0-211), and so is one into a protected entry (.git/ among them)',
  ['git', 'fetch', 'origin', BASE_BRANCH] => "updates origin's base branch; guard-git-push.sh refuses another remote or a refspec into a ref (#0-131)",
  %w[git push -u origin] => "sends the run's branch, the only one guard-git-push.sh lets through (#0-131)",
  %w[gh pr create] => 'acts on GitHub', %w[gh pr edit] => 'acts on GitHub', %w[gh pr view] => 'reads GitHub',
  %w[gh pr list] => 'reads GitHub', %w[gh pr ready] => 'acts on GitHub', %w[gh pr diff] => 'reads GitHub',
  %w[gh issue view] => 'reads GitHub', %w[gh issue list] => 'reads GitHub', %w[gh run view] => 'reads GitHub',
  %w[gh run list] => 'reads GitHub', %w[gh label list] => 'reads GitHub'
  # The continuous session's wait (backlog #0-326) had its own prefix here while it lived in .claude/scripts/; since
  # #0-347 (step 4b.2) it is plugins/autopilot/scripts/wait-merge.sh, allowed by the exempt Bash(plugins/autopilot/scripts/*)
  # below, and the allow rule that named it is gone, so the entry would have no rule left to stand for.
}.freeze
# Allow rules outside SAFE_PREFIXES, each with its reason.
# `git switch` is allowed as `git switch main` alone since backlog #0-391: the session's hooks are files of the working
# tree, and any other form (a start point, --detach, --orphan, an older branch, `git checkout -b`) could check out an
# older commit's plugins/ and its guards.
GIT_SWITCH = "the session's one form, the shipper's: main's plugins/ is the base's (the preflight fast-forwards main to origin/main, no allow rule moves it back, and the guards refuse an agent's writes to plugins/; code run through ./mvnw is outside this, #0-116), so the switch brings no older guards (backlog #0-391); the run's state is in git's directory, which a switch never touches (backlog #0-236)"
FACTORY_SCRIPTS = 'only factory-ops runs them (guard-factory-scripts.sh), as they are on the base commit, one call per run (ADR-0053); state.sh is what writes the lock; the one exception is the main session\'s exact `wait-merge.sh <pr> [--last]`, which reads GitHub and pushes through notify.sh, writing no path (backlog #0-326, #0-347)'
EXEMPT_RULES = {
  'Bash(./mvnw *)' => "Maven runs the build's own code, which can remove any path; no rule can bound it: backlog #0-116",
  'Bash(plugins/autopilot/scripts/*)' => FACTORY_SCRIPTS,
  'Bash(./plugins/autopilot/scripts/*)' => FACTORY_SCRIPTS,
  "Bash(git switch #{BASE_BRANCH})" => GIT_SWITCH
}.freeze
# Rule 5 (backlog #0-396 AC13): git's subcommands that run no commit of their own, each with why. `git commit` is the one
# guard-commit.sh reads; `git push` runs the pre-push hook, which guard-git-push.sh and CI's scan stand behind.
GIT_NO_HIDDEN_COMMIT = {
  'status' => 'reads', 'diff' => 'reads', 'log' => 'reads', 'show' => 'reads', 'rev-parse' => 'reads',
  'merge-base' => 'reads', 'ls-files' => 'reads', 'blame' => 'reads', 'grep' => 'reads; -O runs a pager, which git_grep_unsafe (_lib.sh) refuses', 'branch' => 'lists or names a ref',
  'add' => 'stages', 'rm' => 'stages a removal', 'mv' => 'stages a move', 'fetch' => 'updates a remote ref; guard-git-push.sh lets only git fetch origin <base> through, so no --upload-pack',
  'push' => 'sends commits that exist; guard-git-push.sh lets only git push -u origin <branch> through, so no --receive-pack', 'switch' => 'moves HEAD to a branch', 'commit' => 'the commit guard-commit.sh reads'
}.freeze
FACTORY_SCRIPTS_DIR = 'plugins/autopilot/scripts/' # rule 5: the one directory a program pattern may name
LIB_SH = File.join(ROOT, 'plugins', 'autopilot', 'hooks', '_lib.sh')
WRAPPER_PROGRAMS = begin
  line = File.foreach(LIB_SH, encoding: 'UTF-8').find { |l| l.start_with?('WRAPPER_PROGRAMS=') }
  abort("check-agent-commands.rb: no WRAPPER_PROGRAMS='…' line in #{LIB_SH}") unless line && line =~ /\AWRAPPER_PROGRAMS='([^']+)'\s*\z/
  Regexp.last_match(1).split
rescue Errno::ENOENT
  abort("check-agent-commands.rb: no #{LIB_SH}, whose WRAPPER_PROGRAMS rule 5 reads")
end
LOCK_BRANCH = 'fix/0-25-orders-queue-version'
require_relative 'command-list'
# The markers' one home (backlog #0-372 AC5), shared with check-plugin-neutral.rb.
START = CommandList::START
STOP = CommandList::STOP

@failures = []
def fail!(msg)
  @failures << msg
end

def read_utf8(path)
  File.read(path, encoding: 'UTF-8')
end

# The frontmatter (YAML between the first two `---` lines) and the body of a definition.
def split_definition(path)
  text = read_utf8(path)
  m = text.match(/\A---\n(.*?)\n---\n(.*)\z/m)
  raise "#{path}: no frontmatter" unless m
  [YAML.safe_load(m[1]) || {}, m[2]]
end

# The commands of the marked list: one `- \`command\`` per line between the markers.
def listed_commands(body, where)
  return nil unless body.include?(START)
  inner = body.split(START, 2)[1]
  raise "#{where}: #{START} without #{STOP}" unless inner.include?(STOP)
  inner = inner.split(STOP, 2)[0]
  inner.lines.map(&:strip).reject(&:empty?).map do |line|
    m = line.match(/\A- `(.+)`\z/)
    raise "#{where}: a line of the command list is not \"- `<command>`\": #{line}" unless m
    m[1]
  end
end

# The command with every quoted string removed: what is left is what the shell reads as syntax.
def unquoted(cmd)
  cmd.gsub(/'[^']*'/, "''").gsub(/"(?:[^"\\$`]|\\.)*"/, '""')
end

def family_refusal(cmd)
  bare = unquoted(cmd)
  return 'an unterminated quote' if bare.count("'").odd? || bare.count('"').odd?
  return 'a newline' if cmd.include?("\n")
  return 'a separator, pipe, redirect or substitution outside quotes' if bare =~ /[|;&<>`]|\$\(/
  return 'an expansion ($) outside quotes' if bare.include?('$')
  return 'an expansion ($ or a backtick) inside double quotes' if cmd.scan(/"(?:[^"\\]|\\.)*"/).any? { |q| q =~ /[$`]/ }
  return 'an unquoted glob (* ? [)' if bare =~ /[*?\[]/
  words = bare.split(/\s+/)
  return 'a path through ..' if cmd.split(/\s+/).any? { |w| w.delete(%q('")).split('/').include?('..') }
  return 'an absolute or ~ path' if words.any? { |w| w.start_with?('/', '~') }
  return 'git -C' if words[0] == 'git' && words.include?('-C')
  return 'cd' if words[0] == 'cd'
  return 'a recursive cp' if words[0] == 'cp' && words.any? { |w| w =~ /\A-[A-Za-z]*[rRa]/ || %w[--recursive --archive].include?(w) }
  nil
end

# Claude Code's Bash rule: `prefix:*` matches the prefix, otherwise `*` is any text and the rest is literal.
def rule_matches?(rule, cmd)
  body = rule[/\ABash\((.*)\)\z/m, 1]
  return false unless body
  return cmd.start_with?(body[0..-3]) if body.end_with?(':*')
  Regexp.new('\A' + body.split('*', -1).map { |part| Regexp.escape(part) }.join('.*') + '\z', Regexp::MULTILINE).match?(cmd)
end

def bash_hooks(entries)
  (entries || []).select { |e| e['matcher'].nil? || Regexp.new("\\A(?:#{e['matcher']})\\z").match?('Bash') }
                 .flat_map { |e| e['hooks'] || [] }.map { |h| h['command'] }.compact
end

# The session's env, as its settings give it to every hook it runs (the generated protected-path patterns among it,
# backlog #0-372 AC1): settings.json's, then settings.autopilot.json's on top.
SESSION_ENV = SETTINGS.select { |f| File.exist?(f) }
                      .map { |f| JSON.parse(File.read(f))['env'] || {} }.reduce({}, :merge).freeze

def run_hook(command, input, repo, env = {})
  out, status = Open3.capture2e(SESSION_ENV.merge('CLAUDE_PROJECT_DIR' => ROOT, 'CLAUDE_PLUGIN_ROOT' => PLUGIN_ROOT).merge(env),
                                'bash', '-c', command, stdin_data: input, chdir: repo)
  [status.exitstatus, out.strip]
end

# The entries of a skill's `allowed-tools`: a string of space-separated tools (a `Bash(...)` may hold spaces) or a list.
def allowed_tools(value)
  return value.map(&:to_s) if value.is_a?(Array)
  value.to_s.scan(/[A-Za-z_][\w-]*(?:\([^)]*\))?/)
end

# Rule 4: why an allow rule may let a program remove or move a path it does not name, or nil when it cannot.
def removal_refusal(rule)
  return 'it allows every Bash command' if rule == 'Bash'
  body = rule[/\ABash\((.*)\)\z/m, 1]
  return nil unless body
  body = body[0..-3] if body.end_with?(':*')
  # A separator, pipe, redirect or substitution in the rule itself: a safe first word would carry any command after it.
  return "its text holds a shell operator (#{body[/[;&|<>`\n]|\$\(/].inspect}), so a safe first word would carry another command" if body =~ /[;&|<>`\n]|\$\(/
  words = body.split(/\s+/).reject(&:empty?)
  fixed = words.take_while { |w| !w.include?('*') }
  return nil if SAFE_PREFIXES.keys.any? { |prefix| fixed.first(prefix.size) == prefix }
  "it runs #{fixed.empty? ? 'any program' : fixed.join(' ')}, which is not in SAFE_PREFIXES: a program that can remove or move a path it does not name (rm -rf .git) is never allowed"
end

# Rule 5: why an allow rule may let an agent run a commit guard-commit.sh does not see, or nil when it cannot.
def hidden_commit_refusal(rule)
  return 'it allows every Bash command' if rule == 'Bash'
  body = rule[/\ABash\((.*)\)\z/m, 1]
  return nil unless body
  body = body[0..-3] if body.end_with?(':*')
  words = body.split(/\s+/).reject(&:empty?)
  first = words.first
  return 'it runs any program' if first.nil?
  return "it starts with #{first}, an assignment before the program, which commit_unsafe does not read (A=1 git commit -n)" if first.include?('=')
  if first.include?('*')
    # Claude Code's `*` matches `../` too (plugins/autopilot/scripts/../../../bin/sh), so a directory bounds a pattern
    # only where a hook refuses `..` and resolves the path: factory-ops-bash.sh does, for the factory's scripts alone
    # (guard-factory-scripts.sh lets only factory-ops name them). Any other pattern may name a wrapper or git.
    return nil if first.sub(%r{\A\./}, '') == "#{FACTORY_SCRIPTS_DIR}*"

    return "its program is the pattern #{first}, which may name a wrapper or git"
  end
  program = File.basename(first)
  return "it runs #{program}, which runs another command (WRAPPER_PROGRAMS, _lib.sh), whose git commit commit_unsafe does not see" if WRAPPER_PROGRAMS.include?(program)
  return nil unless program == 'git'
  sub = words[1]
  return 'it runs git with any subcommand or option (git -c core.hooksPath=… commit, git rebase -x)' if sub.nil? || sub.include?('*')
  return "it runs git #{sub}, git's option before its subcommand, which commit_unsafe does not read (git -c core.hooksPath=… commit)" if sub.start_with?('-')
  return nil if GIT_NO_HIDDEN_COMMIT.key?(sub)

  "it runs git #{sub}, which is not in GIT_NO_HIDDEN_COMMIT: a git command that may run a commit of its own (rebase -x, submodule foreach, commit-tree, an alias) skips the pre-commit hook unseen"
end

settings = SETTINGS.map { |f| JSON.parse(read_utf8(f)) }
allow = settings.flat_map { |s| s.dig('permissions', 'allow') || [] }
deny = settings.flat_map { |s| s.dig('permissions', 'deny') || [] }
# The guards are the plugin's since backlog #0-346 (plugins/autopilot/hooks/hooks.json, keyed on agent_type), run here
# as Claude Code runs them: CLAUDE_PLUGIN_ROOT set, in dontAsk mode (the autopilot's).
PLUGIN_ROOT = File.join(ROOT, 'plugins', 'autopilot')
session_hooks = bash_hooks(JSON.parse(read_utf8(File.join(PLUGIN_ROOT, 'hooks', 'hooks.json'))).dig('hooks', 'PreToolUse'))

lists = {}
preloaded = {}
bash_agents = []
Dir.glob(File.join(AGENTS_DIR, '**', '*.md')).sort.each do |path|
  rel = path.sub("#{ROOT}/", '')
  front, body = split_definition(path)
  name = front['name']
  tools = front['tools'].to_s.split(',').map(&:strip)
  bash_agents << name if tools.empty? || tools.any? { |t| t == 'Bash' || t.start_with?('Bash(') }
  Array(front['skills']).each { |skill| (preloaded[skill] ||= []) << name }
  cmds = listed_commands(body, rel)
  next if cmds.nil?
  fail!("#{rel}: the command list names no command") if cmds.empty?
  lists[name] = { where: rel, cmds: cmds }
rescue StandardError => e
  fail!(e.message)
end
followers = ALSO_FOR.values.flatten
bash_agents.each do |name|
  next if lists.key?(name) || followers.include?(name) || EXEMPT.key?(name)
  fail!("the definition of #{name} runs Bash and has no command list (#{START} … #{STOP}); give it one, or an EXEMPT entry with its reason")
end
EXEMPT.each_key do |name|
  fail!("EXEMPT names #{name}, which is no agent with Bash: remove the stale exemption") unless bash_agents.include?(name)
  fail!("EXEMPT names #{name}, which has a command list: remove the stale exemption") if lists.key?(name)
end
ALSO_FOR.each do |lead, names|
  names.each do |n|
    fail!("ALSO_FOR names #{n} for #{lead}, and #{n} is no agent with Bash") unless bash_agents.include?(n)
    fail!("ALSO_FOR names #{n} for #{lead}, and #{n} has a command list of its own: remove the stale entry") if lists.key?(n)
  end
end

# --hooks-for names agents that have a list (or follow one); a name that has none would make the case pass unchecked.
(HOOKS_FOR || []).each do |name|
  next if lists.key?(name) || followers.include?(name)
  fail!("--hooks-for names #{name}, which has no command list and follows none: nothing would run its hooks")
end
hooks_run_for = lambda do |agent|
  next true if HOOKS_FOR.nil?
  HOOKS_FOR.include?(agent) || ALSO_FOR.any? { |lead, names| names.include?(agent) && HOOKS_FOR.include?(lead) }
end

# Rule 4 (backlog #0-235): the allow rules of both settings files, and the allow-listed tools of every skill an
# autopilot agent preloads.
rule_sources = SETTINGS.zip(settings).flat_map do |file, s|
  (s.dig('permissions', 'allow') || []).map { |r| [r, file.sub("#{ROOT}/", '')] }
end
preloaded.each do |skill, agents|
  # The factory's skills are the plugin's since backlog #0-347 (step 4b.2): an agent preloads one by its bare name or
  # as `autopilot:<skill>` (spike 4b.0), and the product holds no skill of those names.
  path = File.join(PLUGIN_ROOT, 'skills', skill.delete_prefix('autopilot:'), 'SKILL.md')
  unless File.file?(path)
    fail!("#{agents.join(', ')} preload#{agents.size == 1 ? 's' : ''} the skill #{skill}, which has no #{path.sub("#{ROOT}/", '')}")
    next
  end
  front, = split_definition(path)
  allowed_tools(front['allowed-tools']).each { |r| rule_sources << [r, "#{path.sub("#{ROOT}/", '')} (allowed-tools, preloaded by #{agents.join(', ')})"] }
rescue StandardError => e
  fail!(e.message)
end
rule_sources.each do |rule, where|
  next if EXEMPT_RULES.key?(rule)
  why = removal_refusal(rule)
  fail!("#{where}: the allow rule #{rule}: #{why}; add its prefix to SAFE_PREFIXES with why it cannot, or the rule to EXEMPT_RULES with its reason (backlog #0-235)") if why
end
EXEMPT_RULES.each_key do |rule|
  fail!("EXEMPT_RULES names #{rule}, which no allow rule holds: remove the stale exemption") unless rule_sources.any? { |r, _| r == rule }
end
# Rule 5 (backlog #0-396 AC13): every rule, EXEMPT_RULES' too, which answer rule 4's question only.
rule_sources.each do |rule, where|
  why = hidden_commit_refusal(rule)
  fail!("#{where}: the allow rule #{rule}: #{why}; no allow rule may (backlog #0-396 AC13, guard-commit.sh)") if why
end

checked = 0
Dir.mktmpdir('agent-commands') do |repo|
  system('git', 'init', '-q', repo, exception: true)
  # The base holds the product's configuration: guard-git-push.sh, webfetch-allowlist.sh and profile-hook.sh read it
  # from the base (base_config, backlog #0-346 step 4a.2b), and an empty base refuses every call that needs it.
  FileUtils.mkdir_p(File.join(repo, '.factory'))
  FileUtils.cp(File.join(ROOT, '.factory', 'autopilot.json'), File.join(repo, '.factory', 'autopilot.json'))
  # guard-git-push.sh scans the push it allows with the configuration's secretScan.command (backlog #0-156): a stub that
  # finds nothing, since this checks the commands' shapes against the rules and hooks, not what any commit holds. So does
  # guard-protected-bash.sh, with a pull request's title and body (backlog #0-436).
  scan = File.join(repo, CONFIG.dig('secretScan', 'command'))
  FileUtils.mkdir_p(File.dirname(scan))
  File.write(scan, "#!/usr/bin/env bash\nexit 0\n")
  File.chmod(0o755, scan)
  system('git', '-C', repo, 'add', '-A', exception: true) # the scan's directory is the product's, not always .github/
  system('git', '-C', repo, '-c', 'user.name=check', '-c', 'user.email=check@example.invalid', 'commit', '-q',
         '-m', 'base', exception: true)
  head = Open3.capture2('git', '-C', repo, 'rev-parse', 'HEAD')[0].strip
  FileUtils.mkdir_p(File.join(repo, '.git', 'autopilot'))
  File.write(File.join(repo, '.git', 'autopilot', 'LOCK'), "check-run #{head} #{LOCK_BRANCH}\n")
  # guard-commit.sh holds a commit's message to the format, which knows a technical commit by its staged paths
  # (backlog #0-396): a list does not say what is staged, so the message does. A listed commit with a body (a second
  # -m) is a code commit, judged with a path of code staged, so an example that lost its Why: or its point fails here
  # and not in every run; one with a subject alone is technical, judged with a path under .ai/ staged. So a listed example of a technical
  # commit is the subject alone, with no line of body (commit-format.md).
  FileUtils.mkdir_p(File.join(repo, '.ai', 'work', '0-25'))
  File.write(File.join(repo, '.ai', 'work', '0-25', 'progress.md'), "staged\n")
  system('git', '-C', repo, 'add', '.ai/work/0-25/progress.md', exception: true)
  # The body the shipper's listed `gh pr create|edit` names: guard-protected-bash.sh reads it for the scan (#0-436).
  FileUtils.mkdir_p(File.join(repo, '.ai', 'runs', '0-25'))
  File.write(File.join(repo, '.ai', 'runs', '0-25', 'pr-body.md'), "body\n")
  code_index = { 'GIT_INDEX_FILE' => File.join(repo, '.git', 'index-code') }
  FileUtils.mkdir_p(File.join(repo, 'src'))
  File.write(File.join(repo, 'src', 'Order.java'), "staged\n")
  system(code_index, 'git', '-C', repo, 'read-tree', 'HEAD', exception: true)
  system(code_index, 'git', '-C', repo, 'add', 'src/Order.java', exception: true)

  lists.each do |name, list|
    ([name] + (ALSO_FOR[name] || [])).each do |agent|
      list[:cmds].each do |cmd|
        checked += 1
        where = "#{list[:where]} (#{agent}): #{cmd}"
        if (why = family_refusal(cmd))
          fail!("#{where}: #{why}, which Claude Code or the hooks refuse whatever the allow rules say")
          next
        end
        fail!("#{where}: no allow rule of the two settings files matches it (dontAsk refuses it)") unless allow.any? { |r| rule_matches?(r, cmd) }
        hit = deny.find { |r| rule_matches?(r, cmd) }
        fail!("#{where}: the deny rule #{hit} matches it") if hit
        next unless hooks_run_for.call(agent)

        input = JSON.generate({ 'agent_type' => AGENT_TYPE_PREFIX + agent, 'permission_mode' => 'dontAsk', 'tool_name' => 'Bash',
                                'tool_input' => { 'command' => cmd } })
        env = cmd.start_with?('git commit ') && cmd.scan(/ -m "/).size > 1 ? code_index : {}
        session_hooks.each do |hook|
          status, out = run_hook(hook, input, repo, env)
          fail!("#{where}: refused by #{hook.split('/').last} (exit #{status}): #{out}") unless status.zero?
        end
      end
    end
  end
end

if @failures.empty?
  puts "Agent commands: #{checked} command form(s) of #{lists.size} definition(s) (#{lists.keys.sort.join(', ')}) pass their hooks and an allow rule of the two settings files, no deny rule, none of a refused family; #{EXEMPT.size} agent(s) with Bash exempt with a reason; of #{rule_sources.count { |r, _| r == 'Bash' || r.start_with?('Bash(') }} Bash allow rule(s), #{EXEMPT_RULES.size} exempt with a reason and none of the others runs a program that removes a path it does not name; none runs a commit guard-commit.sh does not see but the build's own (./mvnw, #0-116).#{if HOOKS_FOR.nil? then '' elsif HOOKS_FOR.empty? then ' Hooks run for no agent (--hooks-for none).' else " Hooks run for #{HOOKS_FOR.join(', ')} only (--hooks-for)." end}"
else
  @failures.each { |f| puts Annotation.error(f) }
  exit 1
end
