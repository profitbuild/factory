export const meta = {
  name: 'docs-audit',
  description: 'Whole-repository documentation audit: review-docs in audit mode, drifts written to a report with draft backlog items for the owner.',
  phases: ['Audit', 'Report'],
}

// ============================================================================================
// Run occasionally (with the reviewer audit, every 10–15 items), in an autopilot session:
//   /autopilot:docs-audit 2026-11-12          or args { date: 'YYYY-MM-DD' }
// Drift that a single PR's review cannot see (a README naming a class removed
// three items ago in another PR) shows up here. The owner decides which drafts become backlog items;
// nothing is written to BACKLOG.md by this workflow.
// See backlog-autopilot.js for AGENT_TYPE_OPTION: verify it before the first run.
// ============================================================================================

const AGENT_TYPE_OPTION = 'agentType'
// The factory's agents are the autopilot plugin's (backlog #0-347, step 4b.1): Claude Code names a plugin agent
// `<plugin>:<agent>`, and a bare name selects no agent of the plugin (spike 4b.0). The calls below name the agent;
// the type passed to agent() is `${AGENT_PLUGIN}:<agent>`, the one place that knows the plugin's name.
const AGENT_PLUGIN = 'autopilot'
// Fixed (backlog #0-213): agent() throws when an agent ends without its structured answer (its maxTurns spent,
// the runtime's error), and here it was called bare, so one agent's failure ended the run with no report and
// no reason. As in backlog-autopilot.js's as() since #0-206, it becomes the `null` every caller already
// handles ("… gave no answer"), and the agent and the reason are kept for the outcome (`noAnswer`).
const noAnswer = []
const as = async (type, prompt, opts = {}) => {
  const label = opts.label ?? type
  try {
    return await agent(prompt, { ...opts, [AGENT_TYPE_OPTION]: `${AGENT_PLUGIN}:${type}`, label })
  } catch (e) {
    const why = String(e?.message ?? e).replace(/\s+/g, ' ').trim().slice(0, 300) || 'no reason given'
    noAnswer.push(`${label}: ${why}`)
    log(`${label} ended without an answer: ${why}`)
    return null
  }
}

// Fixed (backlog #0-175, AC1): `/autopilot:docs-audit 2026-11-12` hands the script its word as one string, and the run stopped
// NOT_STARTED, as `/autopilot:seed-bugs`' did (#0-174, seed-bugs.js). The one word is the date, checked as the object's value is;
// the date names the report's file, so it is checked as a date, not only present.
const DATE = /^\d{4}-\d{2}-\d{2}$/
const words = typeof args === 'string' ? args.trim().split(/\s+/).filter(Boolean) : null
const params = words ? (words.length === 1 ? { date: words[0] } : {}) : (args ?? {})
if (typeof params.date !== 'string' || !DATE.test(params.date)) {
  return { outcome: 'NOT_STARTED', reason: 'pass args { date }, or the word "<date>" (YYYY-MM-DD)' }
}

// A factory script's answer, typed as in backlog-autopilot.js (the same ERROR_FIELDS and answerOf, which a test compares,
// as a workflow cannot import; review round 2 of #0-346: an inline copy of the fields would drift unseen).
const ERROR_FIELDS = { error: { type: 'string' }, exitCode: { type: 'number' }, ok: { type: 'boolean' },
  reasons: { type: 'array', items: { type: 'string' } } }
const answerOf = (fields) => ({ type: 'object', additionalProperties: false, properties: { ...fields, ...ERROR_FIELDS } })
const LIVE = answerOf({ live: { type: 'boolean' }, reason: { type: 'string' } })

async function run() {
  phase('Audit')
  // The plugin's hooks are live in this session (backlog #0-346, review round 1): every agent's guard is one of them, and
  // the session that installs the plugin may run without them. plugin-live.sh answers live only when the plugin's probe hook
  // saw its call and the session's Claude Code is the pinned version (backlog #0-365); this workflow starts no agent
  // otherwise (the autopilot's preflight checks the same).
  const live = await as('factory-ops', 'Run the factory script: plugin-live.sh', { schema: LIVE, label: 'plugin hooks' })
  if (live?.live !== true) return { outcome: 'NOT_STARTED', reason: String(live?.reason ?? live?.error ?? 'plugin-live.sh gave no answer').slice(0, 400) }
  const drift = await as('review-docs', [
    'Mode: AUDIT. The whole repository, not a diff: README.md, CLAUDE.md, AGENTS.md, .ai/ (context, decisions index, rules references), BACKLOG*.md references, and Javadoc of public APIs where a doc names a class or behaviour.',
    'Return JSON: {"drifts": [{"file", "line", "level": "A|B|C|D", "issue", "proposedFix", "backlogDraft"}]}.',
    'Level A drifts are for the owner only: propose text, never a task for an agent.',
  ].join('\n'), {
    schema: { type: 'object', required: ['drifts'], properties: { drifts: { type: 'array', items: { type: 'object', required: ['file', 'level', 'issue'] } } } },
    label: 'docs audit',
  })
  if (!drift) return { outcome: 'FAILED', reason: 'review-docs gave no answer' }

  phase('Report')
  const report = await as('audit-synthesis', [
    `Write .ai/audit/${params.date}-docs.md: a documentation audit, not an agent audit. Sections: Summary (counts by level),`,
    'Level A (owner text proposals), Level B and C (drafts of backlog items, Complexity: low, one per file group), Level D (a list).',
    `Drifts (JSON): ${JSON.stringify(drift.drifts)}`,
  ].join('\n'), { schema: { type: 'object', required: ['report'] } })
  // Review round 1 of #0-213: a synthesis with no answer is no report. The drifts stay in the outcome, as audit.js keeps
  // its results, so the owner does not lose them (before #0-213 the run ended with no outcome; with as() returning
  // null, it read as REPORTED with no report).
  if (!report) return { outcome: 'FAILED', reason: 'audit-synthesis gave no answer', drifts: drift.drifts }
  return { outcome: 'REPORTED', drifts: drift.drifts.length, report: report.report ?? null }
}

// The documentation audit, inside its error boundary (backlog #0-213, as seed-bugs.js's measure(), #0-176): an
// exception of this script's own code ends it as FAILED with its reason, not with no outcome. It holds no lock and
// sends nothing on failure: the owner runs it in a session and reads the outcome there.
try {
  const result = await run()
  return noAnswer.length ? { ...result, noAnswer } : result
} catch (e) {
  const why = String(e?.message ?? e).replace(/\s+/g, ' ').trim().slice(0, 300) || 'no message'
  return { outcome: 'FAILED', reason: `the documentation audit stopped on an error: ${why}`, ...(noAnswer.length ? { noAnswer } : {}) }
}
