# ============================================================
# The markers of an agent's command list (backlog #0-207, #0-348): the one `<!-- commands:start -->` …
# `<!-- commands:end -->` block of an agent's definition (plugins/autopilot/agents/*.md) that check-agent-commands.rb
# holds against the hooks and the allow rules, and that check-plugin-neutral.rb lets name the stack. Defined once, here
# (backlog #0-372 AC5): two copies that drifted would have one check exempt a region the other does not police.
# Runs on the Ruby of .ruby-version (ADR-0040).
# ============================================================
module CommandList
  START = '<!-- commands:start -->'
  STOP = '<!-- commands:end -->'
end
