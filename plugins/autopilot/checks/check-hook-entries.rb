# ============================================================
# Every hook entry of the factory blocks the call when its hook fails (backlog #0-162 PR 2, ADR-0039), in the one place
# the hooks are wired since backlog #0-346: the autopilot plugin's plugins/autopilot/hooks/hooks.json, loaded in every
# session of a product through the directory marketplace of its .claude/settings.json (ADR-0070; ADR-0041 amended:
# one layer, keyed on agent_type, in place of each agent's frontmatter and its session-level twin).
#
# Claude Code runs a call after a hook that exits other than 0 or 2, one that cannot start (missing, not
# executable) and one that times out: a non-blocking error. The scripts already turn every failure they can see
# into exit 2 (#0-162 PR 1, the fail-closed table of plugins/autopilot/hooks/test-hooks.sh); a hook that never starts
# sees nothing, and only Claude Code's `"onFailure": "block"` on the entry stops the call then (v2.1.295 or later; the
# plugin's hooks.json too, spike 4a.0 of #0-346). This checks:
#   1. every entry of hooks.json is a `command` hook with `onFailure: "block"` and a `timeout` of its own, at most
#      MAX_TIMEOUT seconds (backlog #0-416: the default is 10 minutes, and a guard that a long command
#      slows holds the call that long before onFailure refuses it), not in the background (`async`,
#      `asyncRewake`), its command `"${CLAUDE_PLUGIN_ROOT}"/hooks/<name>.sh [arguments without shell syntax]`, an
#      executable file there with a row in test-hooks.sh's FAILS_CLOSED table;
#   2. neither settings file carries a `hooks` block (a hook outside the plugin) or `disableAllHooks`; settings.json
#      registers the marketplace of plugins/.claude-plugin/marketplace.json, under the name that manifest gives itself (the
#      product's own: a constant of this check until backlog #0-393), a directory source, ./plugins, and enables `autopilot` from it,
#      and settings.autopilot.json registers it too and sets FACTORY_SESSION=autopilot, the marker the guards of the
#      autopilot's own session read (spike 4a.2.0: enabledPlugins is read from the project's settings only, a
#      registration from a --settings file as well);
#   3. no agent, skill or command declares `hooks` in its frontmatter: an agent of the plugin ignores them (ADR-0070),
#      and a second layer of the same guards would drift from the first;
#   4. every guard of REQUIRED below is in hooks.json, on a matcher that covers its tools, with exactly its arguments;
#      and every hook a profile's profile.json names (`hooks: {"Bash": [...], "Edit": [...]}`, run by profile-hook.sh,
#      backlog #0-346 AC5) is an executable file of that profile's hooks/ directory with a row in test-hooks.sh's
#      PROFILE_FAILS_CLOSED table, and every file there is named (no hook in the directory that no profile runs);
#   5. every agent whose `tools:` holds Bash has a Bash guard of hooks.json keyed on it (readonly-bash.sh or
#      factory-ops-bash.sh `--agent` naming it), and every agent holding a file tool a write-scope.sh keyed on it on a
#      matcher covering them; an agent whose `tools:` names no tool holds them all. The exceptions are UNGUARDED's, each
#      with its reason; an exception for no agent, or for an agent that has its guards, is stale, and so is an `--agent`
#      naming no agent. The plugin's agents (plugins/autopilot/agents/) are `autopilot:<name>`, as Claude Code gives
#      their agent_type, a product's own (.claude/agents/) their bare name (backlog #0-347). No two share a name;
#   6. every agent declares its tools, each a plain name (`Read`, `Bash(git log:*)`, `mcp__server__tool`), and only the
#      verifier has WebFetch, with Read and nothing else, and none WebSearch (ADR-0037). It was check-web-access.sh's, a
#      second reading of the same files as text, until backlog #0-390: it passed a list in another form, a frontmatter
#      that does not parse, a second `"tools":` and an agent in a subdirectory. An agent has one form here, narrower than
#      Claude Code's, so that no check reads another than it does: a plain file <name>.md of agents/ itself, `tools:` one
#      line whose text is the value the parser gives, and neither `---` nor a `...` line inside the frontmatter;
#   7. no skill or command, the plugin's or the product's, names WebFetch in its `allowed-tools`, which would run unasked
#      in the owner's session, where webfetch-allowlist.sh leaves a fetch to Claude Code's own check (backlog #0-397, the
#      security review of factory PR #38). settings.json is held to the same by check-web-access.sh.
# The YAML and JSON are parsed, not matched as text: a file that does not parse, a frontmatter that does not close, a
# hooks block of another shape and a key repeated in one map fail the check (which one Claude Code keeps is not
# documented, review round 2 of #0-162).
#
# What it does not see: whether Claude Code accepts the marketplace's name (it may keep some for itself; the check asks
# only that the manifest and both settings files agree, so a new product sees in its first session that the plugin loads),
# whether a guard's arguments are the right scope for its agent (a reviewer's to judge), and a
# hook a session gets from elsewhere (the user's own settings, another plugin). Of rules 3 and 7: a skill or a command
# under a linked or a hidden directory, or in a `.claude/` below the root; and of rule 7, another way out than WebFetch
# (`Bash(curl *)`): a reviewer's to judge, as the owner's skills have no list of what they may pre-approve.
# Usage: ruby check-hook-entries.rb [<a product's root>]. profitbuild/factory's CI runs it on a made-up product, after
# test-hook-entries.sh (checks/run.sh); a product runs it on itself, for its settings, agents and skills.
# Runs on the Ruby of .ruby-version (ADR-0040).
# ============================================================
require 'json'
require 'shellwords'
require 'yaml'
require_relative 'annotation'

# Every file is read as UTF-8, whatever the locale: without one (a bare container) Ruby reads US-ASCII and a
# non-ASCII character in test-hooks.sh would end the check in an exception, not a finding.

# The longest a guard may take before onFailure refuses its call, in seconds (backlog #0-416): the secret scan of a
# push is the slowest guard, and its entry asks 120.
MAX_TIMEOUT = 120
ROOT = File.expand_path(ARGV[0] || '.')
PLUGIN = File.join(ROOT, 'plugins', 'autopilot')
HOOKS_DIR = File.join(PLUGIN, 'hooks')
HOOKS_JSON = File.join(HOOKS_DIR, 'hooks.json')
# The arguments take no shell syntax (`;`, `|`, `&`, `$`, backticks, parentheses, redirections, double quotes, a
# newline): `guard-commit.sh || true` is a hook that never fails, and `x.sh; other` runs a second command. A `*`
# only inside single quotes: unquoted, the shell expands it against the session's directory when the hook runs,
# so `write-scope.sh .ai/*` would hand the hook a list of files rather than its scope (review round 2). A `:` for the
# plugin's agents, `--agent autopilot:<agent>` (backlog #0-347): no shell syntax.
ARG = %r{(?:[A-Za-z0-9_./=,:-]|'[A-Za-z0-9_./*= -]*')+}.freeze
COMMAND = %r{\A"\$\{CLAUDE_PLUGIN_ROOT\}"/hooks/([A-Za-z0-9_-]+\.sh)(?: #{ARG})*\z}.freeze

# The guards hooks.json must run (#0-164 AC4), with the tools their matcher must cover, and isolation-probe.sh, which
# guards nothing but records the fact the isolation check reads (#0-252). The one list of them; hooks.json is what it
# checks. The guards of the autopilot's own session among them return in the owner's (autopilot_only, _lib.sh).
# webfetch-allowlist.sh is not here: check-web-access.sh holds its wiring (one list per control, FAC-A01); which agent
# holds WebFetch is rule 6's.
# profile-hook.sh runs the configured profile's guards (Maven's skips, Flyway's migrations: backlog #0-346 AC5, they
# were guard-tests.sh's and guard-migrations.sh's here), once per kind of call, its one argument.
REQUIRED = [
  ['plugin-probe.sh', %w[Bash], []],
  ['profile-hook.sh', %w[Bash], %w[Bash]],
  ['profile-hook.sh', %w[Edit Write MultiEdit NotebookEdit], %w[Edit]],
  ['guard-commit.sh', %w[Bash], []],
  ['guard-protected-bash.sh', %w[Bash], []],
  ['guard-git-push.sh', %w[Bash], []],
  ['guard-factory-scripts.sh', %w[Bash], []],
  ['isolation-probe.sh', %w[Bash], []],
  ['guard-write-in-repo.sh', %w[Edit Write MultiEdit NotebookEdit], []]
].freeze
PROFILE_HOOK_KINDS = %w[Bash Edit].freeze
# Rule 5 (backlog #0-186): the guards that bound an agent's Bash and its file tools, and the agents that run without
# them, each with the reason. These are the autopilot's own stages: "Autopilot only" by their definitions, they run in a
# session of settings.autopilot.json, whose denies and session-wide guards (REQUIRED, rule 5) bound them instead of a
# scope of their own; in the owner's interactive session they would run unbounded (README "Infrastructure
# Hardening", known gaps).
BASH_GUARDS = %w[readonly-bash.sh factory-ops-bash.sh].freeze
WRITE_GUARDS = %w[write-scope.sh].freeze
WRITE_TOOLS = %w[Edit Write MultiEdit NotebookEdit].freeze
UNGUARDED = {
  'autopilot:implementer' => 'writes the item\'s code and tests anywhere but the protected paths; settings.autopilot.json\'s denies, ' \
                   'guard-write-in-repo.sh, guard-protected-bash.sh, guard-commit.sh and the profile\'s hooks (profile-hook.sh) bound it',
  'autopilot:implementer-light' => 'the implementer on a lighter model, bounded the same way',
  'autopilot:shipper' => 'pushes the run\'s branch and opens its pull request; bounded like the implementer, and guard-git-push.sh ' \
               '(the run\'s own branch only)'
}.freeze
# Rule 6: a tool as `tools:` may write it, an optional (specifier) after its name.
TOOL = /\A(?:[A-Z][A-Za-z]*|mcp__[A-Za-z0-9_-]+)(?:\([^()]*\))?\z/.freeze
VERIFIER = 'autopilot:verifier'
VERIFIER_TOOLS = %w[Read WebFetch].freeze
# The tools a rule here looks for: one written in another case would pass it unseen.
JUDGED_TOOLS = (%w[Bash WebSearch] + WRITE_TOOLS + VERIFIER_TOOLS).freeze
# Every agent definition read, for rules 5 and 6: {name:, where:, tools: [names] or nil (no `tools:`, every tool),
# unread: [entries that are not a TOOL]}.
@agents = []

# Every hook entry of hooks.json, for rules 4 and 5: {where:, event:, tools: [matcher's tools], hook:, args: [words]}.
@entries = []

@failures = 0
def fail!(msg)
  puts Annotation.error(msg)
  @failures += 1
end

# The keys repeated in any map of a YAML node tree, as their path (e.g. hooks.PreToolUse[0].hooks[0].onFailure). JSON
# is read the same way, as YAML: what JSON.parse does with a repeated key is the json gem's choice, and it changed
# (2.1 and 2.6 call an object_class's []= for each key, the runner's gem did not, so PR #517's first CI run passed a
# repeated key; 3.x refuses it with its own message); Psych's tree is the same for every version.
def repeated_yaml_keys(node, path = '', found = [])
  case node
  when Psych::Nodes::Mapping
    seen = {}
    node.children.each_slice(2) do |key, value|
      name = key.is_a?(Psych::Nodes::Scalar) ? key.value : key.to_ruby.inspect
      found << (path.empty? ? name : "#{path}.#{name}") if seen[name]
      seen[name] = true
      repeated_yaml_keys(value, path.empty? ? name : "#{path}.#{name}", found)
    end
  when Psych::Nodes::Sequence
    node.children.each_with_index { |child, i| repeated_yaml_keys(child, "#{path}[#{i}]", found) }
  else
    node.children.to_a.each { |child| repeated_yaml_keys(child, path, found) } if node.respond_to?(:children)
  end
  found
end

# The hooks the fail-closed table of test-hooks.sh has a row for: the name before the first `|` of each row
# (FAILS_CLOSED for the core's hooks, PROFILE_FAILS_CLOSED for the profiles').
def fails_closed_rows(table = 'FAILS_CLOSED')
  file = File.join(HOOKS_DIR, 'test-hooks.sh')
  lines = File.readlines(file, encoding: 'UTF-8')
  start = lines.index { |l| l =~ /\A#{table}=\(\s*\z/ }
  return nil unless start

  rows = []
  lines[(start + 1)..-1].each do |l|
    break if l =~ /\A\)\s*\z/

    rows << Regexp.last_match(1) if l =~ /\A\s*"([^|"]+)\|/
  end
  rows
rescue SystemCallError => e
  fail!("cannot read #{file}: #{e.message}")
  nil
end

# Checks one `hooks` block (settings or frontmatter) of <where>.
def check_hooks(where, hooks, rows)
  unless hooks.is_a?(Hash)
    fail!("#{where}: `hooks` is not a map of events")
    return 0
  end
  count = 0
  hooks.each do |event, groups|
    unless groups.is_a?(Array)
      fail!("#{where}: hooks.#{event} is not a list")
      next
    end
    groups.each_with_index do |group, gi|
      entries = group.is_a?(Hash) ? group['hooks'] : nil
      unless entries.is_a?(Array)
        fail!("#{where}: hooks.#{event}[#{gi}] has no list of hooks")
        next
      end
      entries.each_with_index do |entry, ei|
        count += 1
        at = "#{where}: hooks.#{event}[#{gi}].hooks[#{ei}]"
        unless entry.is_a?(Hash)
          fail!("#{at} is not a hook entry")
          next
        end
        fail!("#{at} is a #{entry['type'].inspect} hook: only command hooks, which onFailure applies to") unless entry['type'] == 'command'
        unless entry['onFailure'] == 'block'
          fail!("#{at} has no \"onFailure\": \"block\" (#{entry['onFailure'].inspect}): a hook that cannot start or times out would let the call through")
        end
        t = entry['timeout']
        unless t.is_a?(Integer) && t.between?(1, MAX_TIMEOUT)
          fail!("#{at} has no \"timeout\" of 1 to #{MAX_TIMEOUT} seconds (#{t.inspect}): Claude Code's default of 10 minutes would hold the call that long (backlog #0-416)")
        end
        %w[async asyncRewake].each do |k|
          fail!("#{at} sets #{k}: onFailure does not apply to a hook in the background, so the call never waits for it") if entry.key?(k)
        end
        cmd = entry['command'].to_s
        m = COMMAND.match(cmd)
        unless m
          fail!("#{at}: #{cmd.inspect} is not \"${CLAUDE_PLUGIN_ROOT}\"/hooks/<name>.sh with plain arguments")
          next
        end
        name = m[1]
        path = File.join(HOOKS_DIR, name)
        if !File.file?(path) then fail!("#{at}: plugins/autopilot/hooks/#{name} does not exist")
        elsif !File.executable?(path) then fail!("#{at}: plugins/autopilot/hooks/#{name} is not executable")
        end
        fail!("#{at}: #{name} has no row in FAILS_CLOSED (test-hooks.sh), so nothing shows it fails closed") if rows && !rows.include?(name)
        @entries << { where: at, event: event, tools: group['matcher'].to_s.split('|').sort, hook: name,
                      args: Shellwords.split(cmd.sub(/\A\S+/, '')) }
      end
    end
  end
  count
end

rows = fails_closed_rows
fail!('plugins/autopilot/hooks/test-hooks.sh has no FAILS_CLOSED table') if rows.nil? || rows.empty?

# read_json <path relative to ROOT> — the parsed object, or nil after a failure; a repeated key fails first (json 3
# refuses it with its own message, older versions keep one in silence).
def read_json(where)
  text = File.read(File.join(ROOT, where), encoding: 'UTF-8')
  repeated = repeated_yaml_keys(Psych.parse(text))
  unless repeated.empty?
    fail!("#{where} repeats the key(s) #{repeated.join(', ')}")
    return nil
  end
  value = JSON.parse(text)
  return value if value.is_a?(Hash)

  fail!("#{where} is not a JSON object")
  nil
rescue SystemCallError, JSON::ParserError, Psych::Exception => e
  fail!("cannot read #{where}: #{e.message.lines.first.to_s.strip}")
  nil
end

# 1. The plugin's hooks.
total = 0
plugin_hooks = read_json('plugins/autopilot/hooks/hooks.json')
if plugin_hooks
  if plugin_hooks['hooks'].nil? then fail!('plugins/autopilot/hooks/hooks.json has no hooks')
  else total += check_hooks('plugins/autopilot/hooks/hooks.json', plugin_hooks['hooks'], rows)
  end
end

# The marketplace says where the plugin, and so every guard, loads from: exactly one plugin, autopilot at ./autopilot,
# and no other field on it (an inline `hooks`, or another source, would load commands no check here sees; review round
# 1 of #0-346). Its name is the product's, and both settings files must use it (below).
marketplace = nil
manifest = read_json('plugins/.claude-plugin/marketplace.json')
if manifest
  name = manifest['name']
  if name.is_a?(String) && name.match?(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/) then marketplace = name
  else fail!("plugins/.claude-plugin/marketplace.json names the marketplace #{name.inspect}: a name in lower case with hyphens, the product's own")
  end
  entries = manifest['plugins']
  ok = entries.is_a?(Array) && entries.size == 1 && entries[0].is_a?(Hash) &&
       (entries[0].keys - %w[name source description]).empty? && entries[0]['name'] == 'autopilot' && entries[0]['source'] == './autopilot'
  fail!('plugins/.claude-plugin/marketplace.json is not a marketplace listing only autopilot at ./autopilot (fields: name, source, description)') unless ok
end

# 2. The settings: no hook of their own, the plugin registered and enabled, the autopilot's marker. Without a name to
# look for, the manifest has failed above, and only the registration is left unread.
want_source = { 'source' => 'directory', 'path' => './plugins' }
%w[settings.json settings.autopilot.json].each do |name|
  where = ".claude/#{name}"
  settings = read_json(where)
  next unless settings

  fail!("#{where} sets disableAllHooks: every hook, and every guard with it, would be off") if settings.key?('disableAllHooks')
  fail!("#{where} carries hooks: since backlog #0-346 every hook is the plugin's (plugins/autopilot/hooks/hooks.json)") if settings.key?('hooks')
  next unless marketplace

  source = settings.dig('extraKnownMarketplaces', marketplace, 'source')
  fail!("#{where} does not register the marketplace #{marketplace} as #{want_source.to_json}") unless source == want_source
end
shared = read_json('.claude/settings.json')
if shared && marketplace && shared.dig('enabledPlugins', "autopilot@#{marketplace}") != true
  fail!(".claude/settings.json does not enable autopilot@#{marketplace}: no session would load the plugin's guards")
end
autopilot = read_json('.claude/settings.autopilot.json')
if autopilot && autopilot.dig('env', 'FACTORY_SESSION') != 'autopilot'
  fail!('.claude/settings.autopilot.json does not set env.FACTORY_SESSION=autopilot: the guards of the autopilot\'s session would read it as the owner\'s')
end
# The plugin's own manifest and root decide what else it loads: a `hooks`, `mcpServers`, `agents`, `commands`, ... field
# of plugin.json, or a default component directory or file at its root (commands/, agents/, skills/, .mcp.json,
# settings.json, ...), would load into every session past every check here (review round 1 of #0-346, FAC-A04). So
# plugin.json holds only the fields that load nothing, and the root only the directories this plugin is made of;
# hooks/hooks.json, checked above, is its one wiring place. agents/ is one of them since backlog #0-347 (step 4b.1):
# the factory's agents, `autopilot:<agent>`, each read by rules 3, 5 and 6 below. skills/ and workflows/ since step 4b.2:
# the factory's skills and workflows, `/autopilot:<name>`; each skill read by rule 3 below as the product's are.
# rules/ since step 4c.2 (#0-348): the factory's core rules, which agents read by path; it is no component Claude Code
# loads (a plugin's layout has no `rules/`, and a project's `.claude/rules/` loading does not apply to plugins).
# bin/ and settings/ since step 5a (#0-349): settings/ is the core of the session's settings, read by the generator only;
# bin/ holds that generator, and Claude Code puts a plugin's bin/ on the Bash tool's PATH (after the user's own
# entries, so it shadows no command), where a session's permission rules still apply to it.
PLUGIN_FIELDS = %w[name version description].freeze
# README.md since step 5b: how a product runs a pinned copy (#0-349); Claude Code loads no README. tests/ since #0-393:
# the plugin's own tests, and checks/ since its step 2: these checks; neither is a component's name.
PLUGIN_ROOT_ENTRIES = %w[.claude-plugin README.md agents bin checks hooks profiles rules schemas scripts settings skills tests workflows].freeze
plugin = read_json('plugins/autopilot/.claude-plugin/plugin.json')
if plugin
  extra = plugin.keys - PLUGIN_FIELDS
  fail!("plugins/autopilot/.claude-plugin/plugin.json has #{extra.join(', ')}: only #{PLUGIN_FIELDS.join(', ')}, fields that load nothing") unless extra.empty?
  fail!('plugins/autopilot/.claude-plugin/plugin.json is not the plugin autopilot') unless plugin['name'] == 'autopilot'
end
{ PLUGIN => PLUGIN_ROOT_ENTRIES, File.join(PLUGIN, '.claude-plugin') => %w[plugin.json] }.each do |dir, allowed|
  where = dir.sub("#{ROOT}/", '')
  # The working tree, not git's index: Claude Code loads the plugin from the directory, so an untracked or ignored
  # `commands/` there loads too. Finder's .DS_Store is the one name passed over (review round 2 of #0-346: it failed
  # ci-local on the owner's Mac); it is no component name and loads nothing.
  extra = Dir.children(dir) - allowed - %w[.DS_Store]
  fail!("#{where}/ holds #{extra.sort.join(', ')}: a plugin loads components by name from it; only #{allowed.join(', ')}") unless extra.empty?
rescue SystemCallError => e
  fail!("cannot list #{where}/: #{e.message}")
end

# 3. No frontmatter declares hooks. An agent must have a frontmatter; a skill or a command without one has none, but
# one that opens a frontmatter must close it and be YAML, or Claude Code and this would read it apart.
# <agent>: nil for a skill or a command; for an agent, the prefix of its type: '' for a project agent (.claude/agents/,
# its bare name) and 'autopilot:' for the plugin's (backlog #0-347: Claude Code names a plugin agent
# `<plugin>:<name>`, in the Agent tool, a workflow's agentType and the hooks' agent_type; spike 4b.0).
def check_markdown(file, agent = nil)
  where = file.sub("#{ROOT}/", '')
  lines = File.readlines(file, encoding: 'UTF-8')
  opened = lines.first.to_s =~ /\A---\s*\z/
  if !opened && agent.nil?
    # No frontmatter, unless one was meant: Claude Code may still read one whose --- has a blank line or a character
    # nobody sees (a byte order mark, a no-break space) before or after it, its hooks and allowed-tools with it (rules 3
    # and 7). So a first line of text that is --- and no letter, but not the plain ---, is refused, and so is a line that
    # starts with allowed-tools.
    if lines.find { |l| l.match?(/\S/) }.to_s.match?(/\A\W*---\W*\z/) || lines.any? { |l| l.match?(/\A\W*allowed-tools\W/i) }
      fail!("#{where}: has a frontmatter, or names allowed-tools, but its first line is not a plain ---: rules 3 and 7 cannot read it")
    end
    return
  end

  close = lines.each_index.find { |i| i > 0 && lines[i] =~ /\A---\s*\z/ }
  unless opened && close
    fail!("#{where}: no frontmatter between two --- lines")
    return
  end
  text = lines[1...close].join
  begin
    repeated = repeated_yaml_keys(Psych.parse(text))
    unless repeated.empty?
      fail!("#{where}: the frontmatter repeats the key(s) #{repeated.join(', ')}")
      return
    end
    front = YAML.safe_load(text)
  rescue Psych::Exception => e
    fail!("#{where}: the frontmatter is not YAML (#{e.message})")
    return
  end
  unless front.is_a?(Hash)
    fail!("#{where}: the frontmatter is not a map")
    return
  end
  if front.key?('hooks')
    fail!("#{where}: declares hooks in its frontmatter: since backlog #0-346 every guard is in plugins/autopilot/hooks/hooks.json, keyed on agent_type (ADR-0041 amended)")
  end
  # Claude Code 2.1.346 holds a pattern that ends a frontmatter at any `---`, not only at a line of its own; whether it
  # reads agents by it is not known, so one inside is refused: the fields after it could be lost, `tools:` with them (an
  # agent's; a skill's or a command's `allowed-tools:`, rule 7).
  # A `...` line ends a YAML document, and what follows it is not read above.
  fail!("#{where}: holds --- or a ... line inside its frontmatter") if text.include?('---') || text.match?(/^\.\.\./)

  if agent.nil?
    # Rule 7, the whole value as text, whatever its form (a line, a list, a specifier, another case): a form this read
    # apart from Claude Code would pass.
    if front['allowed-tools'].to_s.match?(/webfetch/i)
      fail!("#{where}: pre-approves WebFetch in its allowed-tools: a page the session reads could have it send a secret out " \
            "in an address, unasked; without the entry Claude Code's own permission check decides (backlog #0-397)")
    end
    return
  end

  # A tool is named by what precedes a specifier (`Bash(git:*)` is Bash, review round 1 of #0-186), and `tools:` that
  # names none (absent, empty, blank) is every tool. So is one that is not a line `tools: <text>` whose text is the parsed
  # value: a list, quotes, a second line, a merge key (`<<: {tools: Read}`) or a line break only YAML 1.1 knows make the
  # two differ, and another parser could take the other one (the review of #0-390, round 3).
  tools = front['tools']
  entries = tools.is_a?(String) && tools == text[/^tools: (.+)$/, 1]&.strip ? tools.scan(/(?:[^,(]|\([^)]*\))+/).map(&:strip).reject(&:empty?) : []
  tools = entries.map { |t| t.sub(/\(.*\z/m, '').strip }
  @agents << { name: agent + (front['name'] || File.basename(file, '.md')).to_s, where: where, tools: tools.empty? ? nil : tools,
               unread: entries.grep_v(TOOL) }
rescue SystemCallError => e
  fail!("cannot read #{where}: #{e.message}")
end

claude = File.join(ROOT, '.claude')
# The plugin's agents (backlog #0-347), and the product's own, if it has any (none here since 4b.1).
# Claude Code also reads subdirectories (and names a plugin's agent after its own, `autopilot:<subdirectory>:<name>`);
# whether it reads dot entries and links is not documented. None is used, so each is refused instead of read (rule 6).
def agent_files(dir)
  return [] unless Dir.exist?(dir)

  # Finder's .DS_Store is passed over, as beside the plugin's components above.
  (Dir.children(dir) - %w[.DS_Store]).sort.map { |name| File.join(dir, name) }.select do |path|
    plain = File.basename(path) =~ /\A[A-Za-z0-9][A-Za-z0-9_-]*\.md\z/ && File.file?(path) && !File.symlink?(path)
    fail!("#{path.sub("#{ROOT}/", '')}: not a plain <name>.md: an agent is a file of agents/ itself, no subdirectory, link or dot name") unless plain
    plain
  end
end
plugin_agents = agent_files(File.join(PLUGIN, 'agents'))
fail!('plugins/autopilot/agents has no agent definition') if plugin_agents.empty?
plugin_agents.each { |file| check_markdown(file, 'autopilot:') }
agent_files(File.join(claude, 'agents')).each { |file| check_markdown(file, '') }
# The plugin's skills (backlog #0-347, step 4b.2) and the product's own (the owner's, `myship`).
plugin_skills = Dir.glob(File.join(PLUGIN, 'skills', '**', 'SKILL.md')).sort
fail!('plugins/autopilot/skills has no skill') if plugin_skills.empty?
# A skill.md spelt another way is not read above, but may be a skill where file names have no case (a Mac's disk).
[File.join(PLUGIN, 'skills'), File.join(claude, 'skills')].each do |dir|
  Dir.glob(File.join(dir, '**', '*')).sort.each do |file|
    name = File.basename(file)
    fail!("#{file.sub("#{ROOT}/", '')}: name it SKILL.md") if name.casecmp?('SKILL.md') && name != 'SKILL.md'
  end
end
(plugin_skills + Dir.glob(File.join(claude, 'skills', '**', 'SKILL.md')) + Dir.glob(File.join(claude, 'commands', '**', '*.md'))).sort.each do |file|
  check_markdown(file)
end

# 4. The required guards.
REQUIRED.each do |hook, tools, args|
  found = @entries.any? { |e| e[:event] == 'PreToolUse' && e[:hook] == hook && e[:args] == args && (tools - e[:tools]).empty? }
  next if found

  fail!("plugins/autopilot/hooks/hooks.json does not run #{([hook] + args).join(' ')} on #{tools.join('|')} before every such call " \
        '(#0-164 AC4): a deleted or moved guard would pass every other rule')
end
# The profiles' hooks (backlog #0-346 AC5): what profile.json names is there, fails closed, and nothing else is there.
profile_rows = fails_closed_rows('PROFILE_FAILS_CLOSED') || []
Dir.glob(File.join(PLUGIN, 'profiles', '*', 'profile.json')).sort.each do |pjson|
  where = pjson.sub("#{ROOT}/", '')
  dir = File.join(File.dirname(pjson), 'hooks')
  hooks = read_json(where)&.fetch('hooks', {}) || {}
  unless hooks.is_a?(Hash) && (hooks.keys - PROFILE_HOOK_KINDS).empty? && hooks.values.all? { |v| v.is_a?(Array) && v.all?(String) }
    fail!("#{where}: hooks is not a map of #{PROFILE_HOOK_KINDS.join(' or ')} to lists of hook file names")
    next
  end
  named = hooks.values.flatten.uniq
  named.each do |h|
    f = File.join(dir, h)
    if h !~ /\A[a-z0-9][a-z0-9.-]*\z/ || h.include?('..') || !File.file?(f)
      fail!("#{where} names the hook #{h}, which is not a file of #{dir.sub("#{ROOT}/", '')}/")
    elsif !File.executable?(f)
      fail!("#{dir.sub("#{ROOT}/", '')}/#{h} is not executable")
    elsif !profile_rows.include?(h)
      fail!("#{dir.sub("#{ROOT}/", '')}/#{h} has no row in PROFILE_FAILS_CLOSED (test-hooks.sh), so nothing shows it fails closed")
    end
  end
  (Dir.exist?(dir) ? Dir.children(dir) : []).sort.each do |f|
    fail!("#{dir.sub("#{ROOT}/", '')}/#{f} is named by no kind of #{where}'s hooks: profile-hook.sh would never run it") unless named.include?(f)
  end
end

# 5. Every agent with Bash or a file tool has its guard keyed on it, or is one of UNGUARDED (backlog #0-186).
keyed = lambda do |e|
  e[:args].first == '--agent' ? e[:args][1].to_s.split(',') : []
end
names = @agents.map { |a| a[:name] }
@entries.each do |e|
  keyed.call(e).each do |n|
    fail!("#{e[:where]}: --agent names #{n}, which is no agent of plugins/autopilot/agents/ (as autopilot:<name>) or .claude/agents/: a stale guard") unless names.include?(n)
  end
end
guarded = 0
@agents.each do |a|
  tools = a[:tools] || (['Bash'] + WRITE_TOOLS)
  mine = @entries.select { |e| e[:event] == 'PreToolUse' && keyed.call(e).include?(a[:name]) }
  writes = tools & WRITE_TOOLS
  missing = []
  if tools.include?('Bash') && mine.none? { |e| BASH_GUARDS.include?(e[:hook]) && e[:tools].include?('Bash') }
    missing << "Bash guard (#{BASH_GUARDS.join(' or ')}) on a matcher with Bash"
  end
  if !writes.empty? && mine.none? { |e| WRITE_GUARDS.include?(e[:hook]) && (writes - e[:tools]).empty? }
    missing << "#{WRITE_GUARDS.join(' or ')} on a matcher with #{writes.join(', ')}"
  end
  what = a[:tools] ? "holds #{(tools & (['Bash'] + WRITE_TOOLS)).join(', ')}" : 'declares no tools: (so holds every tool)'
  if UNGUARDED.key?(a[:name])
    fail!("#{a[:where]}: has its guards, so its entry in UNGUARDED (check-hook-entries.rb) is stale") if missing.empty?
  elsif missing.empty?
    guarded += 1 unless (tools & (['Bash'] + WRITE_TOOLS)).empty?
  else
    fail!("#{a[:where]}: #{what} but hooks.json keys no #{missing.join(', and no ')} on it: add the guard, or name the " \
          'agent in UNGUARDED with the reason it runs without one (backlog #0-186)')
  end
end
# One name, one definition: the guards (agent_type) and UNGUARDED are keyed on it (review round 1 of #0-186).
@agents.group_by { |a| a[:name] }.each do |name, defs|
  next if defs.size == 1

  fail!("#{defs.map { |d| d[:where] }.join(' and ')} are both the agent #{name}: one name, one definition")
end
UNGUARDED.each_key do |name|
  next if @agents.any? { |a| a[:name] == name }

  fail!("UNGUARDED (check-hook-entries.rb) names #{name}, which is no agent of plugins/autopilot/agents/ (as autopilot:<name>) or .claude/agents/: a stale exception")
end

# 6. Only the verifier reaches the web.
@agents.each do |a|
  if a[:tools].nil?
    fail!("#{a[:where]}: declares no tools: as one plain line (tools: Read, Grep; an agent without it gets every tool, WebFetch included)")
    next
  end
  a[:unread].each do |t|
    fail!("#{a[:where]}: cannot read the tool #{t.inspect} of its tools: write plain names with commas (Read, Grep)")
  end
  a[:tools].each do |t|
    name = JUDGED_TOOLS.find { |known| known.casecmp?(t) }
    fail!("#{a[:where]}: names the tool #{t}: write #{name}, the name the checks look for") if name && name != t
  end
  fail!("#{a[:where]}: no agent may have WebSearch") if a[:tools].include?('WebSearch')
  if a[:name] == VERIFIER
    extra = a[:tools] - VERIFIER_TOOLS
    fail!("#{a[:where]}: the verifier may have only #{VERIFIER_TOOLS.join(' and ')}, not: #{extra.join(', ')}") unless extra.empty?
  elsif a[:tools].include?('WebFetch')
    fail!("#{a[:where]}: only the verifier (#{VERIFIER}) may have WebFetch")
  end
  fail!("#{a[:where]}: the verifier is the plugin's agent (#{VERIFIER}), not a project's") if a[:name] == 'verifier'
end
fail!("plugins/autopilot/agents/ has no agent #{VERIFIER}") unless @agents.any? { |a| a[:name] == VERIFIER }

if @failures > 0
  puts "#{@failures} hook entry problem(s)"
  exit 1
end
puts "Hook entries: all #{total} of the plugin's hooks.json block when their hook fails, each a hook of the fail-closed table; " \
     "no settings file or frontmatter carries hooks, the plugin is registered and enabled, the #{REQUIRED.size} required guards are wired, " \
     "and #{guarded} agent(s) with Bash or a file tool have their guards keyed on them (#{UNGUARDED.size} autopilot stage(s) excepted); " \
     'only the verifier has WebFetch, none WebSearch.'
