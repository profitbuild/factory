# ============================================================
# The autopilot plugin's text names no product (backlog #0-348, step 4c.1 of .ai/context/migration/plugin.md).
#
# The plugin (plugins/autopilot/, ADR-0070) is made in profitbuild/factory since backlog #0-351, and products run pinned
# copies of it. Its agents, skills and workflows told every product about the one it was first made in: its modules
# (`incident-service`), its stack (`./mvnw`, Flyway, JaCoCo) and its domain (tenants, Kafka). What they named now lives
# where the product keeps it: the domain and the stack in the product's CLAUDE.md "Commands" (read as `factory`'s
# plugin reads it, #0-299), the base branch and the labels in .factory/autopilot.json, passed to the shipper by the
# workflow. This refuses, in plugins/autopilot/{agents,skills,workflows,rules,hooks,scripts,bin,settings,schemas}/
# (rules/ since step 4c.2; the code since #0-372 part b), README.md and .claude-plugin/plugin.json (since #0-393), a line
# that names
#   - a module of the product: every `modules` entry of .factory/autopilot.json (a name without a hyphen, `shared`,
#     only as a path, `shared/`, or in backticks, since it is also an English word);
#   - the stack of the configured profile (its profile.json's `stackWords`, #0-372 AC5);
#   - the product's domain (DOMAIN below).
# Allowed (the owner's decisions D3 and D4 of #0-348):
#   - the stack's names inside an agent's command list: the one `<!-- commands:start -->` … `<!-- commands:end -->` of an
#     agent's definition (agents/*.md), the list check-agent-commands.rb holds against the hooks and the allow rules,
#     whose forms need a real command (#0-207), with made-up modules (`orders-service`); a module or a domain name there
#     is still refused. A second list in an agent, a list that is never closed, or one in a skill or a workflow (which
#     check-agent-commands.rb does not read) is refused itself (an independent review of #0-348);
#   - the hosts the product's configuration lets the verifier fetch (`verifierDomains`: `repo1.maven.org/maven2/`, …),
#     each host with its configured path prefix taken out before the line is read; the rest of the URL is read
#     (#0-372 b1);
#   - in README.md and plugin.json alone, which a reader meets before any product (#0-393 AC3, AC4): a reference to the
#     backlog the plugin's items are in, exactly `incident-platform backlog #0-<n>` on one line, and the name of a profile
#     the plugin has (a directory of profiles/), which the README tells a product to choose.
# History is not exempt: `backlog #…`, `ADR-…` and `.ai/` paths stay because they are none of these names, but a
# sentence of history that names a module or the stack is refused like any other (D3 keeps the references, not the
# names).
# Since #0-372 part b also the plugin's hooks, scripts, generator, core settings and schemas (DIRS); not its profiles (a
# profile is the stack's on purpose), and not its tests, whose fixtures are a product's: test-hooks.sh (EXCEPT) and
# tests/ (#0-393), nor checks/, where DOMAIN below is.
#
# Usage: ruby check-plugin-neutral.rb [<a product's root>]. profitbuild/factory's CI runs it, where the plugin is made, on
# the made-up product of tests/_product.sh, after its cases (checks/run.sh); a product need not, its copy being the one
# that passed there. Runs on the Ruby of .ruby-version (ADR-0040).
# ============================================================
require 'json'

# Whatever the locale: without one (a bare container) Ruby reads US-ASCII, and the first other character of the plugin's
# text ended the check in an exception, not a finding (backlog #0-393).
Encoding.default_external = Encoding::UTF_8

# A finding as a GitHub `::error` workflow command, escaped as @actions/core escapes it: in the message %, CR and LF, in
# a property also `:` and `,`. A path and a pattern carry text of the repository, and a newline in one would start
# another command.
module Annotation
  def self.data(text) = text.to_s.gsub('%', '%25').gsub("\r", '%0D').gsub("\n", '%0A')

  def self.error(msg, file: nil, line: nil)
    props = []
    props << "file=#{data(file).gsub(':', '%3A').gsub(',', '%2C')}" if file
    props << "line=#{line}" if line
    "::error#{props.empty? ? '' : ' ' + props.join(',')}::#{data(msg)}"
  end
end

ROOT = File.expand_path(ARGV[0] || '.')
# The plugin's text and its code since #0-372 part b (AC3): its hooks, scripts, generator, core settings and schemas.
# Not its profiles, which are the stack's on purpose, and not the whole of test-hooks.sh, whose fixtures are a product's
# calls (EXCEPT, named: by file, so its comments too).
DIRS = %w[agents skills workflows rules hooks scripts bin settings schemas].freeze
FRONT = %w[plugins/autopilot/README.md plugins/autopilot/.claude-plugin/plugin.json].freeze
EXCEPT = %w[plugins/autopilot/hooks/test-hooks.sh].freeze
require_relative 'command-list'
# The markers' one home (backlog #0-372 AC5), shared with check-agent-commands.rb.
START = CommandList::START
STOP = CommandList::STOP

# The stack's words are the configured profile's own (`stackWords` of plugins/autopilot/profiles/<profile>/profile.json,
# backlog #0-372 AC5): a new profile brings its own, and this check holds none. Matched in any case unless a part is
# wrapped in (?-i:...); inside a word too (`-Dmaven.test.skip`, `springframework`), the whole word reported. The
# verifier's hosts are taken out first (above). A build flag is `-D` and a letter not after a word character, a hyphen
# or an opening parenthesis, so a file name such as `BACKLOG(-DONE)` is no flag and `-DSkipTests` still is (#0-372 b1).
# The first product's domain: what its code and rules are about, which another product's agents must not be told. Not
# `alert`: an English word the plugin may use for its own sense ("alert the owner").
DOMAIN = [/\w*tenan(?:t|cy)\w*/i, /[\w-]*incident[\w-]*/i, /\bkafka\b/i, /\bshedlock\b/i, /\bgemini\b/i,
          /\bescalations?\b/i, /\bpostmortems?\b/i, /\bon-?call\b/i, /\bslack\b/i,
          /\balerts\.(?:raw|resolved|dead-letter)\b/i, /\baudit\.events\b/i].freeze

$errors = 0
def fail!(file, line, msg)
  puts Annotation.error("#{msg} (backlog #0-348)", file: file, line: line)
  $errors += 1
end

config_file = File.join(ROOT, '.factory', 'autopilot.json')
begin
  config = JSON.parse(File.read(config_file))
rescue StandardError => e
  puts Annotation.error("cannot read #{config_file}: #{e.message} (backlog #0-348)")
  exit 1
end
modules = Array(config['modules']).map(&:to_s).reject(&:empty?)
profile_file = File.join(ROOT, 'plugins', 'autopilot', 'profiles', config['profile'].to_s, 'profile.json')
# Each cause its own message (the review of #0-372 b1): no list, and a pattern Ruby cannot read, are different fixes.
bad_pattern = nil
profile_error = nil
stack = begin
  words = JSON.parse(File.read(profile_file))['stackWords']
  if words.is_a?(Array) && !words.empty?
    words.map do |w|
      Regexp.new(w.to_s, Regexp::IGNORECASE)
    rescue RegexpError => e
      bad_pattern ||= "#{w.inspect}: #{e.message}"
      nil
    end
  end
rescue StandardError => e
  profile_error = "cannot read #{profile_file}: #{e.message}"
  nil
end
if bad_pattern
  puts Annotation.error("#{profile_file}: stackWords has a pattern Ruby cannot read, #{bad_pattern} (backlog #0-348, " \
                        '#0-372 AC5)')
  exit 1
end
if modules.empty?
  puts Annotation.error("#{config_file} names no modules: nothing to hold the plugin's text against (backlog #0-348)")
  exit 1
end
# A module with a hyphen is a name nobody writes by chance; one without (`shared`) is also a word, so only its path or
# its name in backticks counts.
MODULE_RES = modules.map do |m|
  q = Regexp.escape(m)
  m.include?('-') ? /(?<![\w-])#{q}(?![\w-])/ : /(?<![\w-])#{q}\/|`#{q}`/
end.freeze
# A verifier host and the path prefix the configuration names, nothing after it: a module or a domain name written
# further along the URL is still read (backlog #0-372 AC5, review round 3 of #0-348, security).
HOSTS = Array(config['verifierDomains']).map(&:to_s).reject(&:empty?)
                                        .map { |d| /(https?:\/\/)?#{Regexp.escape(d)}/ }.freeze

# What only FRONT may say (above). The reference ends at its number: `backlog #0-12x` is none.
PROFILES = Dir.glob(File.join(ROOT, 'plugins', 'autopilot', 'profiles', '*')).select { |d| File.directory?(d) }
              .map { |d| /(?<![\w-])#{Regexp.escape(File.basename(d))}(?![\w-])/ }.freeze
FRONT_ALLOWED = [/(?<![\w-])incident-platform backlog #0-\d+(?![\w-])/, *PROFILES].freeze

# Hidden files and directories too (`hooks/.env.sh`, `hooks/.lib/`): a hook or script may source one (the independent
# review of #0-372 b1).
files = DIRS.flat_map { |d| Dir.glob(File.join(ROOT, 'plugins', 'autopilot', d, '**', '*'), File::FNM_DOTMATCH) }
            .reject { |f| %w[. ..].include?(File.basename(f)) }.select { |f| File.file?(f) }
            .reject { |f| EXCEPT.include?(f.delete_prefix("#{ROOT}/")) }.sort
if files.empty?
  puts Annotation.error("no file under #{ROOT}/plugins/autopilot/{#{DIRS.join(',')}}: run from the repository root (backlog #0-348)")
  exit 1
end

if stack.nil? && profile_error
  puts Annotation.error("#{profile_error} (backlog #0-348, #0-372 AC5)")
  exit 1
end
if stack.nil?
  puts Annotation.error("no stack words for #{config['profile'].inspect}, the profile #{config_file} names: add them " \
                        "as `stackWords` to #{profile_file} (backlog #0-348, #0-372 AC5)")
  exit 1
end

# Read, not looked for: a plugin without one is another fault than a neutral plugin.
FRONT.each do |rel|
  next files << File.join(ROOT, rel) if File.file?(File.join(ROOT, rel))

  puts Annotation.error("no #{rel}: the plugin's README and manifest are read too (backlog #0-348, #0-393)")
  exit 1
end

files.each do |path|
  rel = path.delete_prefix("#{ROOT}/")
  agent = rel.match?(%r{\Aplugins/autopilot/agents/[^/]+\.md\z})
  in_commands = false
  lists = 0
  open_line = nil
  File.readlines(path, chomp: true).each_with_index do |raw, i|
    line = i + 1
    text = raw.dup
    if text.include?(START)
      if !agent
        fail!(rel, line, 'holds a command list: only an agent\'s definition has one (check-agent-commands.rb reads ' \
                         'agents/*.md), so here it would only hide the stack from this check')
      elsif lists.positive?
        fail!(rel, line, 'holds a second command list: check-agent-commands.rb reads only the first')
      else
        in_commands = true
        open_line = line
      end
      lists += 1
      text = text.sub(START, '')
    end
    # The line that closes the list is read as outside it: what follows the marker is prose again.
    if text.include?(STOP)
      text = text.sub(STOP, '')
      in_commands = false
      open_line = nil
    end
    HOSTS.each { |re| text = text.gsub(re, '') }
    FRONT_ALLOWED.each { |re| text = text.gsub(re, '') } if FRONT.include?(rel)
    MODULE_RES.each do |re|
      found = text[re] or next
      fail!(rel, line, "names the product's module #{found.inspect}: the plugin's text names none; an example uses a " \
                       'made-up one (`orders-service`), what the product says goes to its CLAUDE.md')
    end
    # One finding per line for the domain: `incident-platform` is also `incident`.
    found = DOMAIN.map { |re| text[re] }.compact.max_by(&:length)
    if found
      fail!(rel, line, "names the product's domain (#{found.inspect}): say it in general terms; the product's rules " \
                       '(.ai/rules/review/<dimension>.md) and CLAUDE.md hold its own words')
    end
    unless in_commands
      stack.each do |re|
        found = text[re] or next
        fail!(rel, line, "names the stack (#{found.inspect}) outside a command list: the product's CLAUDE.md " \
                         '"Commands" says how to build and test; only an agent\'s command list may hold its forms')
      end
    end
  end
  fail!(rel, open_line, "opens a command list (#{START}) it never closes (#{STOP})") if in_commands
end

if $errors.zero?
  puts "the plugin's agents, skills, workflows, core rules, code and README name no module, stack or domain of a product (#{files.size} files)"
else
  exit 1
end
