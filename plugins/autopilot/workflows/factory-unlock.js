export const meta = {
  name: 'factory-unlock',
  description: "Shows which run holds the autopilot's lock and how long ago it was last refreshed; with that run's id, releases it. The owner's, for a run that died.",
  phases: ['Unlock'],
}

// ============================================================================================
// The owner's release of a dead run's lock, from the session (Remote Control on the phone included), backlog #0-251:
//   /autopilot:factory-unlock               who holds the lock (.git/autopilot/LOCK): the run id, its branch, minutes since its last heartbeat
//   /autopilot:factory-unlock <run id>      releases the lock if it is that run's, nothing else
//   or args { runId: '<run id>' }
// A live run refreshes its lock at every stage (backlog-autopilot.js's heartbeat), so a long time since the last one
// means a run that died (the Mac asleep, the session gone, a workflow stopped with `x`), whose lock would otherwise
// refuse every start until it turns stale (FACTORY_LOCK_HOURS after its last heartbeat). A stage can take long without
// a heartbeat (the implementer, the test gate), so the time alone does not prove the run is dead: check /workflows,
// then name the run. Naming it means a typo, or a run that started since, never loses its lock (state.sh unlock).
// The guards are the autopilot's: factory-ops runs the one script, and only factory-ops may.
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
// A factory script's answer, typed as in backlog-autopilot.js (the same ERROR_FIELDS, answerOf and failureOf, which a test
// compares, as a workflow cannot import): its fields and nothing else, factory-ops' error, or _common.sh's failure.
const ERROR_FIELDS = { error: { type: 'string' }, exitCode: { type: 'number' }, ok: { type: 'boolean' },
  reasons: { type: 'array', items: { type: 'string' } } }
const answerOf = (fields) => ({ type: 'object', additionalProperties: false, properties: { ...fields, ...ERROR_FIELDS } })
const failureOf = (a) => a?.error ?? (Array.isArray(a?.reasons) && a.reasons.length ? a.reasons.join('; ') : null)
const STATE_LOCK = answerOf({ locked: { type: 'boolean' }, runId: { type: 'string' }, branch: { type: ['string', 'null'] },
  minutesSinceHeartbeat: { type: 'number' } })
const STATE_UNLOCKED = answerOf({ unlocked: { type: 'boolean' }, reason: { type: 'string' } })
// Every factory script goes through here, so the test that no answer goes untyped sees each call. Its arguments are
// checked before (RUN_ID), as no other word reaches it.
const ops = (script, argv, schema, label) => as('factory-ops', `Run the factory script: ${script}${argv.map((a) => ` '${a}'`).join('')}`,
  { schema, label })

// A run id as preflight.sh makes it (a time, `YYYYMMDD-HHMMSS`), in the shape isolation.sh accepts.
const RUN_ID = /^[A-Za-z0-9_-]{1,64}$/
const USAGE = 'pass no word (show the lock) or the run id it names (release it): /autopilot:factory-unlock <run id>, or args { runId }'
const words = typeof args === 'string' ? args.trim().split(/\s+/).filter(Boolean) : null
const params = words ? (words.length > 1 ? null : { runId: words[0] }) : (args ?? {})
if (params === null || (params.runId !== undefined && !(typeof params.runId === 'string' && RUN_ID.test(params.runId)))) {
  return { outcome: 'NOT_STARTED', reason: USAGE }
}

async function run() {
  phase('Unlock')
  if (params.runId === undefined) {
    const lock = await ops('state.sh', ['lock'], STATE_LOCK, 'lock')
    if (lock?.locked === false) return { outcome: 'NOT_LOCKED' }
    if (lock?.locked !== true || typeof lock.runId !== 'string') {
      return { outcome: 'FAILED', reason: `state.sh lock gave no answer: ${String(failureOf(lock) ?? 'no reason given').slice(0, 300)}` }
    }
    return {
      outcome: 'LOCKED', runId: lock.runId, branch: lock.branch ?? null,
      minutesSinceHeartbeat: typeof lock.minutesSinceHeartbeat === 'number' ? lock.minutesSinceHeartbeat : null,
      ...(lock.error ? { reason: String(lock.error).slice(0, 200) } : {}),
      next: `a live run refreshes its lock at every stage, but one stage can take long: if /workflows shows no autopilot run, release it with /autopilot:factory-unlock ${lock.runId}`,
    }
  }
  const released = await ops('state.sh', ['unlock', params.runId], STATE_UNLOCKED, 'unlock')
  if (released?.unlocked === true) return { outcome: 'UNLOCKED', runId: params.runId }
  return { outcome: 'REFUSED', runId: params.runId,
    reason: String(released?.reason ?? failureOf(released) ?? 'state.sh unlock gave no answer').slice(0, 300) }
}

// The workflow's error boundary, as the audits' (backlog #0-213): an exception of its own code ends it as FAILED.
try {
  const result = await run()
  return noAnswer.length ? { ...result, noAnswer } : result
} catch (e) {
  const why = String(e?.message ?? e).replace(/\s+/g, ' ').trim().slice(0, 300) || 'no message'
  return { outcome: 'FAILED', reason: `the unlock stopped on an error: ${why}`, ...(noAnswer.length ? { noAnswer } : {}) }
}
