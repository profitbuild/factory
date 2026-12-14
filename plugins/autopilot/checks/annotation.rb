# ============================================================
# A finding of a check as a GitHub `::error` workflow command, escaped as @actions/core escapes it: in the message %, CR
# and LF, in a property also `:` and `,`. A path, a pattern or a hook's answer carries text of the repository, and a newline
# in one would start another command. The one way the checks of this directory print a finding (the review of factory
# PR #42). The first product's own checks have the same module (its .github/scripts/run-blocks.rb), which the plugin cannot
# load: a fix of the escaping belongs in both. Runs on the Ruby of .ruby-version (ADR-0040).
# ============================================================
module Annotation
  def self.data(text) = text.to_s.gsub('%', '%25').gsub("\r", '%0D').gsub("\n", '%0A')

  def self.error(msg, file: nil, line: nil)
    props = []
    props << "file=#{data(file).gsub(':', '%3A').gsub(',', '%2C')}" if file
    props << "line=#{line}" if line
    "::error#{props.empty? ? '' : ' ' + props.join(',')}::#{data(msg)}"
  end
end
