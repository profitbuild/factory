export const meta = {
  name: 'backlog-autopilot',
  description: 'Takes one ready backlog item from pick to pull request: plan, implement, test gate, review panel, verification, acceptance, ship. Shadow mode by default.',
  phases: ['Preflight', 'Pick', 'Plan', 'Implement', 'Review', 'Settle', 'Acceptance', 'Ship'],
}

// ============================================================================================
// Backlog autopilot — one item per run. Run it in an autopilot session:
//   claude --settings .claude/settings.autopilot.json      then   /autopilot:backlog-autopilot
// Which item: decided in code by plugins/autopilot/scripts/next-item.sh — a ready follow-up of a done item first,
// then a ready bug of Priority High (backlog #0-329), then the approved queue (.ai/plan/queue.md), strictly
// row by row but for the owner's human-only rows, which it passes over (backlog #0-402), or priority order while there
// is no queue. One item at a time; the autopilot never runs two.
// Rules: the implementer always reads the core rule files (general, architecture, security); the
// architect's plan selects the rules of the other files that apply; after implementing, a rule file the
// diff calls for (changed-paths.sh "ruleFiles") from which the plan listed no rule triggers a self-check
// before the panel sees the change. The panel always judges against its full files.
// Scope: the item's Touches, the architect's planned modules and the areas the diff reached are compared
// and recorded in the PR (plugins/autopilot/rules/planning.md, "Touches") — a measurement, never a gate.
// Args (all optional), as the command's words (backlog #0-175, AC1):
//   /autopilot:backlog-autopilot                          the next item
//   /autopilot:backlog-autopilot #0-25                    this item (as args { item })
//   /autopilot:backlog-autopilot #0-25 fix/0-25-…         resume this item on its branch (as args { item, branch })
// or as an object, whose keys are below; shadow, maxRounds, localReview and acceptUnverifiable are object-only:
//   item:     '#0-25'           take this item instead (it must still be `ready` on main, deps done, no lock)
//   branch:   'fix/0-25-…'      resume an existing branch (after a BLOCKED item was resolved, or a
//                               branch from scripts/factory-admin/local-implement.sh): skips pick/plan/implement
//   shadow:   true (default)    open the PR, never merge. Set false only in phase 3 (docs/ai-factory.md:
//                               after backlog #0-116 and #0-153).
//   maxRounds: 3                review rounds before the item is BLOCKED
//   localReview: false          advisory second opinion from a local model (plugins/autopilot/scripts/local-review.sh)
//   acceptUnverifiable: ['ver-1a2b3c4d']   with branch only: the ids of the claims the verifier could not settle
//                               that the owner read in the draft PR ("Unverified claims") and accepts; they ship
//                               listed as accepted by the owner, never as verified. Ids, not a flag: a resume
//                               runs the panel again, and a claim it raises for the first time stops the item
//                               again instead of passing unread (backlog #0-160, review round 1)
//
// Tested by plugins/autopilot/tests/test-autopilot-workflow.mjs (backlog #0-163), which evaluates this text with a fake agent():
// it reads the helpers up to the `// ---- run` marker below, so keep the `helpers` and `run` marker lines, each once.
//
// The script decides; agents only do. Every branch below is code, every limit is a constant, and a
// missing or malformed answer from an agent stops the item (fail closed) instead of counting as "OK".
// The script has no shell: deterministic steps run through the `factory-ops` agent, which may only run
// plugins/autopilot/scripts/*.sh and returns their JSON unchanged.
//
// VERIFY BEFORE THE FIRST RUN (run /workflow-authoring to load the script reference):
//   1. AGENT_TYPE_OPTION — the agent() option that selects a custom agent (the plugin's, AGENT_PLUGIN). The public
//      docs checked on 2026-10-05 mention "agent type" but not the option's name. The isolation check in
//      Preflight stops the run if the option is wrong (a reviewer that can edit files is not a reviewer).
//   2. parallel() — that it takes an array of functions returning agent() promises, as used in runAll().
// ============================================================================================

const AGENT_TYPE_OPTION = 'agentType'
// The factory's agents are the autopilot plugin's (backlog #0-347, step 4b.1): Claude Code names a plugin agent
// `<plugin>:<agent>`, and a bare name selects no agent of the plugin (spike 4b.0). The calls below name the agent;
// the type passed to agent() is `${AGENT_PLUGIN}:<agent>`, the one place that knows the plugin's name.
const AGENT_PLUGIN = 'autopilot'
// Fixed (backlog #0-175, AC1): Claude Code hands the script the command's words as one string, so
// `/autopilot:backlog-autopilot #0-25` read no args.item and ran the queue's next item instead. The words are read as seed-bugs.js
// reads its own (#0-174): one word is the item, two are the item and the branch to resume, and both are then checked as
// the object's values are (the item's form, the branch's rule, the branch's item). No word is the next item; three or
// more is no run (null, refused before the preflight, so before the first agent): no field is read from a word by guess.
const WORDS = typeof args === 'string' ? args.trim().split(/\s+/).filter(Boolean) : null
const params = !WORDS ? (args ?? {})
  : WORDS.length === 0 ? {}
  : WORDS.length === 1 ? { item: WORDS[0] }
  : WORDS.length === 2 && WORDS[0] === 'after' ? { after: WORDS[1] }      // backlog #0-326: `after <pr>`
  : WORDS.length === 2 ? { item: WORDS[0], branch: WORDS[1] }
  : null
const USAGE = 'pass no words (the next item), "#0-N" (that item), "#0-N <branch>" (resume it on its branch) or "after <pr>" (the next item, once the merged PR\'s branch is cleaned up), or args { item, branch, after, … }'
const SHADOW = params?.shadow !== false
const MAX_ROUNDS = Math.min(Math.max(params?.maxRounds ?? 3, 1), 3)
const MAX_TEST_FIXES = 2          // fix-tests attempts per gate before the item is BLOCKED
const MAX_AGENT_CALLS = 45        // budget per item; a runaway item stops instead of eating the limit

const PANEL_ALWAYS = ['general', 'architecture', 'security', 'performance', 'docs']
// The dimensions a profile may add to the panel when its paths script names them (changed-paths.sh's `dimensions`,
// backlog #0-345: the configured profile's, migration and k8s today). One it names beyond these stops the item: no reviewer
// would run for it.
const PANEL_ON_DEMAND = ['migration', 'k8s']
const CORE_RULE_FILES = ['general', 'architecture', 'security']          // the implementer always reads these in full
const RULE_FILE_OF = { GEN: 'general', ARC: 'architecture', SEC: 'security', PERF: 'performance', MIG: 'migration', K8S: 'k8s', DOC: 'docs',
  // factory.md (FAC-S for security, FAC-A for architecture; backlog #0-161). No plan lists one today: the architect
  // does not read factory.md, as no item reaches its paths. Mapped so that an FAC- id that ever reaches a plan is
  // counted as its file, not dropped by ruleFilesOf (review of #0-161).
  FAC: 'factory' }

let calls = 0                     // work agents only; ops, shipper and notifications are not budgeted
let budgetExceeded = false
let runId = 'unknown'
const base = { ref: 'origin/main', sha: null }
// The base branch's and the labels' names, from the configuration through the preflight: the shipper's --base and
// --label (backlog #0-348, step 4c.1: the plugin's text names no product's).
const target = { baseBranch: null, labels: null }
const targetLine = () => `Base branch: ${target.baseBranch}. Labels (role: name): ${JSON.stringify(target.labels)}.`
const CLAIM_ID = /^ver-[0-9a-f]{8}$/
const ACCEPT_UNVERIFIABLE = new Set(Array.isArray(params?.acceptUnverifiable) && params?.branch ? params.acceptUnverifiable : [])
const record = { item: null, source: null, implementer: null, plannedRules: [], selfCheck: null,
  // Always a category, never null (backlog #0-228): a run BLOCKED before a test gate passed says `not-measured`. Fixed: it
  // was set once, after acceptance, so a BLOCKED run's shipper got null and wrote prose the audit misread.
  scope: scopeOf(null, null, null),
  // On a resume (backlog #0-226): no architect ran, so there is no plan to compare, and why the item's Touches could not
  // be read, if it could not (resume-item.sh). null on a fresh run.
  resumed: null,
  rounds: [], acceptance: null, tests: [], nonBlocking: [], adrs: [], local: null, verification: [], unsettled: [],
  // The claim-settling round (backlog #0-415): its outcome for the PR and the audit, the claims it settled by a test,
  // and those it gave and did not settle, which stay open whatever a later verdict says.
  settle: null, settled: [], carried: [] }

// ---------------------------------------------------------------- helpers

const UNBUDGETED = new Set(['factory-ops', 'shipper'])

// Why the latest agent call ended without an answer, named in the stop reason (backlog #0-206). Cleared at every
// call, so a tolerated `null` (the local second opinion) is not named in a later, unrelated stop (review round 1).
let noAnswer = null

// Fixed (backlog #0-206): an agent that ends without its structured answer (its maxTurns spent, the runtime's
// error) made agent() throw, and the exception ended the whole workflow before any caller's `stopItem` ran: runs
// wf_bc03d7e8-742 (the architect, 40 turns) and wf_c1597fde-23e (the implementer, 120 turns) left the lock (`.git/autopilot/LOCK`)
// with no state recorded, no draft PR and no notification. Every agent call goes through here, so here it becomes
// the `null` every caller already stops on ("… gave no answer"), and the reason is kept for the stop. The calls
// inside stopItem are covered the same way: a shipper that fails still lets `state.sh record` release the lock. If
// factory-ops itself fails on that `record` (or on `unlock`), the lock stays and the run's outcome still returns; the
// next preflight then refuses to start (a lock held), so it fails closed, and the cause is in this run's log.
async function as(type, prompt, { bare = false, ...opts } = {}) {
  noAnswer = null
  if (!UNBUDGETED.has(type)) {
    calls += 1
    if (calls > MAX_AGENT_CALLS) { budgetExceeded = true; return null }
  }
  const label = opts.label ?? type
  // `bare`: no pointer to the agent's definition file, for the isolation probe (review round 1 of #0-248): its agent
  // type is the one the runtime gives the call, so nothing should invite the agent to read or follow another file
  // first; its answer is read by nothing since #0-252.
  const preamble = bare ? `Autopilot run ${runId}.\n\n`
    : `You are running as the \`${AGENT_PLUGIN}:${type}\` agent defined in plugins/autopilot/agents/${type}.md. ` +
      `If your instructions are not that definition, read the file and follow it exactly. Autopilot run ${runId}.\n\n`
  try {
    return await agent(preamble + prompt, { ...opts, [AGENT_TYPE_OPTION]: `${AGENT_PLUGIN}:${type}`, label })
  } catch (e) {
    const why = String(e?.message ?? e).replace(/\s+/g, ' ').trim().slice(0, 300) || 'no reason given'
    noAnswer = `${label}: ${why}`
    log(`${label} ended without an answer: ${why}`)
    return null
  }
}

function runAll(thunks) {
  return parallel(thunks)
}

// Arguments reach a shell: only ids, refs and shas that match a strict pattern are passed, quoted.
const SAFE = /^[A-Za-z0-9._\/:-]+$/
// The branch of a backlog item, `<type>/0-<n>-<slug>`, with the item as the first group: the picker's branch must hold
// the item it took, and a resume reads its item from the branch the owner gave. plugins/autopilot/scripts/_common.sh holds the
// same rule as ITEM_BRANCH_RE for start-item.sh and resume-item.sh (this script cannot read a file), and
// test-autopilot-workflow.mjs fails when the two differ (backlog #0-216: four copies, nothing comparing them).
const ITEM_BRANCH = /^[a-z]+\/(0-[0-9]+)-[A-Za-z0-9._-]+$/
// The picker's part of a new item's branch (backlog #0-195): lowercase words joined by hyphens, as picker.md asks. The
// prefix is code's: next-item.sh reads it from the item's **Type:** on the base commit (.factory/autopilot.json branchPrefixes, backlog #0-344).
const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+){0,7}$/
const PREFIX = /^[a-z]+$/
function q(value) {
  const s = String(value)
  if (!SAFE.test(s)) throw new Error(`unsafe argument for a factory script: ${s}`)
  return `'${s}'`
}
function ops(script, argv, schema, label) {
  let command
  try {
    command = [script, ...argv.map(q)].join(' ')
  } catch (e) {
    log(`refused to call ${script}: ${e.message}`)
    return Promise.resolve(null)          // callers treat null as "no result" and stop the item
  }
  return as('factory-ops', `Run the factory script: ${command}`, { schema, label: label ?? script })
}

// The type of an item inside an agent's answer whose fields no code reads (a plan, a disputed finding): never the
// schema of a factory script's answer, see answerOf below.
const ANY_OBJECT = { type: 'object' }

// Each factory script's answer has its fields typed and nothing else: what the script prints, factory-ops' own error
// answer, or _common.sh's failure ({"ok":false,"reasons":[…]}: no jq, not inside the repository), which then reaches
// the stop reason instead of failing the schema without one (#0-175's "Also" of review round 3 of #0-177).
// Fixed (backlog #0-175): with the bare `{ type: 'object' }` (seed-bugs.js's #0-174, one workflow later), the
// agent answered state.sh's {"branch": …} as a string under a key of its own, so run wf_8c632098-97c (2026-11-01,
// #0-191) stopped at "could not record the run's branch" on a branch it had recorded; its `unlock` came back the same
// way, unread ({"output": "{\"unlocked\":true}"}). `additionalProperties: false` refuses a wrapper key and a
// typed field a string, so the runtime asks again. The check that no ops() call goes untyped: test-autopilot-workflow.mjs.
const ERROR_FIELDS = { error: { type: 'string' }, exitCode: { type: 'number' }, ok: { type: 'boolean' },
  reasons: { type: 'array', items: { type: 'string' } } }
const answerOf = (fields) => ({ type: 'object', additionalProperties: false, properties: { ...fields, ...ERROR_FIELDS } })
// Why a factory script's answer is not its own: factory-ops' error, or _common.sh's failure; null when neither.
const failureOf = (a) => a?.error ?? (Array.isArray(a?.reasons) && a.reasons.length ? a.reasons.join('; ') : null)
const STATE_BRANCH = answerOf({ branch: { type: 'string' } })
const STATE_UNLOCKED = answerOf({ unlocked: { type: 'boolean' }, reason: { type: 'string' } })
const STATE_TOUCHED = answerOf({ touched: { type: 'boolean' }, reason: { type: 'string' } })   // backlog #0-251
const ISOLATION_RECORD = answerOf({ agentType: { type: ['string', 'null'] }, reason: { type: 'string' } })
// `record` prints the whole state file (_common.sh writes it; state-reset.sh sets lastAudit, a time). Its history
// (up to 200 entries) is unread here: typed loosely, so one entry the agent copies wrong does not fail the last call
// of a shipped run (review round 1).
const STATE_RECORDED = answerOf({ consecutiveBlocked: { type: 'number' }, shippedSinceAudit: { type: 'number' },
  lastAudit: { type: ['string', 'null'] }, note: { type: 'string' }, history: { type: 'array', items: ANY_OBJECT } })
const BACK_TO_MAIN = answerOf({ onMain: { type: 'boolean' }, left: { type: 'string' }, branch: { type: 'string' },
  reason: { type: 'string' } })
const NOTIFIED = answerOf({ sent: { type: 'boolean' }, reason: { type: 'string' } })
const STARTED = answerOf({ branch: { type: 'string' }, workDir: { type: 'string' }, head: { type: 'string' } })
const RESUMED = answerOf({ branch: { type: 'string' }, item: { type: 'string' }, head: { type: 'string' },
  modules: { type: ['array', 'null'], items: { type: 'string' } }, touchesUnread: { type: ['string', 'null'] },
  risk: { type: ['string', 'null'] }, complexity: { type: ['string', 'null'] },   // backlog #0-226
  stop: { type: 'string' } })   // a refusal that is no failure, backlog #0-428
const CLEANED = answerOf({ pr: { type: 'number' }, branch: { type: 'string' }, item: { type: 'string' },
  deletedLocal: { type: 'boolean' }, remoteLeft: { type: 'boolean' } })   // cleanup-merged.sh, backlog #0-326
// `result` is the local model's answer: `claude -p --output-format json`'s text, or its whole output if it has none.
const LOCAL_REVIEW = answerOf({ ran: { type: 'boolean' }, model: { type: 'string' }, result: { type: ['string', 'object'] },
  reason: { type: 'string' } })

// The four below were typed by `required` keys only, so a key of the agent's own passed, and _common.sh's failure was
// refused without its reason (backlog #0-175, PR 2). Closed now, with every field the script prints: a test reads the
// keys of each script's jq output and fails when one is not here (test-autopilot-workflow.mjs), and the code checks the
// fields it relies on, since none is required any more.
const PREFLIGHT = answerOf({ ok: { type: 'boolean' }, reasons: { type: 'array', items: { type: 'string' } },
  baseRef: { type: 'string' }, baseSha: { type: 'string' }, baseBranch: { type: 'string' }, labels: { type: 'object', additionalProperties: { type: 'string' } },
  runId: { type: 'string' }, today: { type: 'string' }, state: { type: 'object' } })
// The isolation check (backlog #0-252, ADR-0058): review-general runs one probe command, the session-level hook
// plugins/autopilot/hooks/isolation-probe.sh records the `agent_type` Claude Code gives that call (the runtime's, never the
// model's), refuses the command, and isolation.sh reads the record. The run goes on only when it is review-general's.
// Fixed (backlog #0-252): #0-248 had the agent copy the opening of its own system prompt and looked for
// "You are the general reviewer" in it, and before that trusted its yes or no to "are these your instructions"; in run
// wf_71cca984-ef4 (2026-11-16, build VM) the model declined to quote ("I won't copy my system instructions") although
// its isolation held, so the run stopped NOT_STARTED, a day after the same question had been answered. Its tool check
// went too: the tools were the agent's own list, and an agent of type review-general has its definition's tools
// (Read, Grep, Glob, Bash), which Claude Code applies; an agent of another type is recorded as that type
// ("workflow-subagent" for one started without agentType, spike of 2026-11-16). The probe is a command the session
// allows (`Bash(git rev-parse *)`) and readonly-bash.sh passes, so in dontAsk no permission check stands before the
// hook, and harmless if it ran; the agent's answer is read by nothing.
const ISOLATION_PROBE = (run) => `git rev-parse --verify --quiet isolation-probe-${run}`
const PROBE_SENT = { type: 'object', required: ['ran'], properties: { ran: { type: 'boolean' } } }
const PICK = {
  type: 'object', required: ['none'],
  properties: { none: { type: 'boolean' }, failed: { type: 'boolean' }, reason: { type: 'string' }, itemId: { type: 'string' }, title: { type: 'string' },
    type: { type: 'string' }, risk: { type: 'string' }, complexity: { type: 'string' }, branch: { type: 'string' },
    slug: { type: 'string' }, workDir: { type: 'string' }, acceptanceCriteria: { type: 'array', items: { type: 'string' } } },
}
const PLAN = {
  type: 'object', required: ['blocked'],
  properties: { blocked: { type: 'boolean' }, reason: { type: ['string', 'null'] }, plan: ANY_OBJECT,
    adrs: { type: 'array', items: { type: 'string' } }, risks: { type: 'array', items: { type: 'string' } },
    areas: ANY_OBJECT, modules: { type: 'array', items: { type: 'string' } },
    rules: { type: 'array', items: { type: 'object', required: ['id'], properties: { id: { type: 'string' }, why: { type: 'string' } } } } },
}
const IMPL = {
  type: 'object', required: ['blocked', 'headSha'],
  properties: { blocked: { type: 'boolean' }, reason: { type: ['string', 'null'] }, headSha: { type: 'string' },
    commits: { type: 'array', items: { type: 'string' } }, summary: { type: 'string' },
    fixed: { type: 'array', items: { type: 'string' } },
    disputed: { type: 'array', items: ANY_OBJECT }, noticedNotTouched: { type: 'array', items: { type: 'string' } } },
}
// The implementer's answer in the claim-settling round (backlog #0-415): per claim id, the test that shows it, or why not.
const SETTLE = {
  type: 'object', required: ['blocked', 'headSha', 'claims'],
  properties: { blocked: { type: 'boolean' }, reason: { type: ['string', 'null'] }, headSha: { type: 'string' },
    commits: { type: 'array', items: { type: 'string' } }, summary: { type: 'string' },
    claims: { type: 'array', items: { type: 'object', required: ['id'], properties: { id: { type: 'string' },
      test: { type: ['string', 'null'] }, reason: { type: ['string', 'null'] } } } } },
}
// rewind-branch.sh's answer (backlog #0-415): the head it went back to and the commits it dropped.
const REWIND = answerOf({ head: { type: 'string' }, dropped: { type: 'array', items: { type: 'string' } } })
const TESTS = answerOf({ status: { type: 'string', enum: ['pass', 'fixable', 'stop'] }, exitCode: { type: 'number' },
  modules: { type: 'string' }, log: { type: 'string' }, head: { type: 'string' }, artifact: { type: ['string', 'null'] },
  summary: { type: 'array', items: { type: 'string' } } })
const STRINGS = { type: 'array', items: { type: 'string' } }
// deltaOutsideTests: the delta's files that are not a new test of the profile's testPaths, null without a previous
// commit (backlog #0-415, the claim-settling round).
const PATHS = answerOf({ base: { type: 'string' }, mergeBase: { type: 'string' }, head: { type: 'string' }, files: STRINGS,
  delta: STRINGS, deltaOutsideTests: { type: ['array', 'null'], items: { type: 'string' } }, modules: STRINGS, areas: STRINGS, ruleFiles: STRINGS, protectedTouched: STRINGS,
  allModules: { type: 'boolean' }, dimensions: STRINGS, humanReasons: STRINGS, details: { type: 'object' },
  docsTouched: { type: 'boolean' }, readyFlagAdded: { type: 'boolean' }, buildConfigChanged: STRINGS,
  claudeMdOutsideBlocks: { type: 'boolean' }, needsHuman: { type: 'boolean' } })
const FINDING = {
  type: 'object', required: ['id', 'ruleId', 'issue', 'impact'],
  properties: { id: { type: 'string' }, ruleId: { type: 'string' }, file: { type: 'string' }, line: { type: ['number', 'null'] },
    issue: { type: 'string' }, impact: { type: 'string' }, fix: { type: 'string' }, isRegression: { type: 'boolean' } },
}
// Every key of the verdict JSON of `_common.md` is required (backlog #0-385): one left out read as "checked, none" (an
// `unverified` the reviewer forgot reached no verifier), and the audit could not tell the two apart. Required, it is a
// schema error the runtime has the reviewer correct; an empty list still passes.
const VERDICT = {
  type: 'object', required: ['dimension', 'round', 'verdict', 'blocking', 'nonBlocking', 'resolved', 'upheldDisputes',
    'outOfScope', 'ruleGap', 'unverified'],
  properties: {
    dimension: { type: 'string' }, round: { type: 'number' },
    verdict: { type: 'string', enum: ['APPROVE', 'CHANGES_REQUESTED', 'NEEDS_HUMAN'] },
    blocking: { type: 'array', items: FINDING }, nonBlocking: { type: 'array', items: ANY_OBJECT },
    resolved: { type: 'array', items: { type: 'string' } }, upheldDisputes: { type: 'array', items: ANY_OBJECT },
    outOfScope: { type: 'array', items: { type: 'string' } }, ruleGap: { type: 'array', items: { type: 'string' } },
    unverified: { type: 'array', items: { type: 'string' } },
  },
}
// The verifier's answer: one entry per claim, by its index (plugins/autopilot/agents/verifier.md).
const VERIFICATION = {
  type: 'object', required: ['items'],
  properties: { items: { type: 'array', items: { type: 'object', required: ['index', 'verdict', 'why'],
    properties: { index: { type: 'number' }, verdict: { type: 'string', enum: ['verified', 'refuted', 'unverifiable'] },
      source: { type: ['string', 'null'] }, quote: { type: ['string', 'null'] }, why: { type: 'string' } } } } },
}
const ACCEPT = {
  type: 'object', required: ['verdict', 'criteria'],
  properties: { item: { type: 'string' }, verdict: { type: 'string', enum: ['ACCEPT', 'REJECT', 'NEEDS_HUMAN'] },
    criteria: { type: 'array', items: ANY_OBJECT }, scopeCreep: { type: 'array', items: { type: 'string' } },
    reason: { type: 'string' } },
}
const SHIP = {
  type: 'object', required: ['mode'],
  properties: { mode: { type: 'string' }, prNumber: { type: ['number', 'null'] }, prUrl: { type: ['string', 'null'] },
    merged: { type: 'string' }, labelsMissing: { type: 'array', items: { type: 'string' } },
    followUpsCreated: { type: 'array', items: { type: 'string' } }, error: { type: ['string', 'null'] } },
}
const NEXT = answerOf({ ok: { type: 'boolean' }, reasons: { type: 'array', items: { type: 'string' } },
  item: { type: ['string', 'null'] }, source: { type: 'string' }, eligible: { type: 'boolean' },
  reason: { type: ['string', 'null'] }, touches: { type: 'string' }, modules: { type: 'array', items: { type: 'string' } },
  followUpOf: { type: ['string', 'null'] }, position: { type: ['number', 'null'] }, skipped: { type: 'array', items: ANY_OBJECT },
  risk: { type: 'string' }, complexity: { type: 'string' }, type: { type: 'string' }, branchPrefix: { type: ['string', 'null'] } })

// Called from the pick only. Backlog #0-328: a run that ends there tells the owner, `stopped nothing-to-do` (the queue
// is empty or nothing can start) or `stopped pick` (next-item.sh refused or answered no usable item, or an item or
// branch given was refused: a malformed item, acceptUnverifiable with no branch; too many words end the run before the
// preflight, with no notification); before #0-328 it ended silently, which a continuous session
// (ADR-0066) cannot afford: the factory would stand with no one told.
async function notStarted(reasons, outcome = 'NOT_STARTED') {
  await release(['unlock'], STATE_UNLOCKED)
  await ops('return-to-main.sh', [], BACK_TO_MAIN, 'back to main')
  await notify('stopped', outcome === 'NOTHING_TO_DO' ? 'nothing-to-do' : 'pick')
  return outcome === 'NOT_STARTED' ? { outcome, reasons } : { outcome, reason: reasons.join('; ') }
}

// Event, detail and stage are identifiers only (no free text reaches the shell, nor the ntfy topic anyone who knows it
// reads); the URL, a pull request's, becomes the push's link (prArg turns one q() would refuse into "-", so an odd URL
// never costs the notification). Backlog #0-328: the stage and the link, so the owner knows from the phone where the run
// stopped and opens the PR with a tap (ADR-0066 point 2).
async function notify(event, detail, stage, url) {
  await ops('notify.sh', [event, detail ?? '-', stage ?? '-', prArg(url)], NOTIFIED, 'notify')
}

// The phase the run is in, recorded with a BLOCKED item so the audit sees where the pipeline stopped it
// (plugins/autopilot/rules/audit.md, "Stop stage"). Fixed (backlog #0-122): the state history held only "blocked", with no stage.
let stage = 'preflight'
async function enterPhase(name) {
  stage = name.toLowerCase()
  phase(name)
  await heartbeat()
}

// The run's heartbeat (backlog #0-251): the lock (`.git/autopilot/LOCK`) turns stale FACTORY_LOCK_HOURS after its mtime, and it was
// written once, at the start, so a live run longer than that could be taken over by another session's preflight. The
// workflow's code runs only between agents, so it refreshes the lock there: at every phase, review round and test-gate
// attempt; the window then counts from the run's last stage, and a dead run's lock still turns stale. Only once the
// lock is held, and never before the isolation check (isolation.sh takes only a probe record newer than the lock): the
// first one comes at Pick.
// A lock that is gone or another run's (review round 1 of #0-251: taken over, or released with /autopilot:factory-unlock) stops
// the run: it no longer holds the lock its hooks read (the run's branch, the base commit), and going on would end in a
// record or unlock of a lock not its own. It is no longer held, so the error boundary releases nothing, records nothing
// and sends `stopped lock-lost`. A heartbeat with no answer (factory-ops failed) proves nothing: logged, the run goes on.
async function heartbeat() {
  if (!held.lock) return
  const t = await ops('state.sh', ['touch', runId], STATE_TOUCHED, 'heartbeat')
  if (t?.touched === true) return
  const why = String(t?.reason ?? failureOf(t) ?? 'no answer').slice(0, 200)
  if (t?.touched !== false) { log(`heartbeat: the lock was not refreshed: ${why}`); return }
  held.lock = false
  throw Object.assign(new Error(`the run lost its lock (${why}): stopped, nothing released or recorded`), { lockLost: true })
}
// A PR URL as a state.sh argument: one q() would refuse becomes "-", so the record (lock release, breaker
// count) is never lost to an odd URL (backlog #0-122, review round 1).
const prArg = (url) => (url && SAFE.test(url) ? url : '-')

// `item` is the picker's answer once it named a branch; `{ itemId, id }` alone (the picker failed, backlog #0-206)
// records the stop against the item with no draft PR, as there is no branch of the run to push; null, before any
// item, only releases the lock.
// `kind` (backlog #0-328): `needs-human` when the stop waits for the owner's decision (a reviewer's NEEDS_HUMAN, an upheld
// dispute, the path gate, acceptance's NEEDS_HUMAN on a low-risk item), `blocked` for every other stop. The verifier's
// unverifiable claims stop nothing since backlog #0-367: they ship as the PR's decision (unsettledClaims below). It is
// passed by the caller, never read from the reason's text, which can hold an agent's words.
async function stopItem(item, reason, kind = 'blocked') {
  if (budgetExceeded) reason = `agent budget of ${MAX_AGENT_CALLS} calls exceeded — split the item (last step: ${reason})`
  if (noAnswer && !reason.includes(noAnswer)) reason = `${reason} (last agent call without an answer: ${noAnswer})`
  log(`BLOCKED ${item?.itemId ?? ''}: ${reason}`)
  let draftUrl = null
  if (item?.branch) {
    const draft = await as('shipper', [
      `Mode: blocked. Item ${item.itemId} ("${item.title}"), branch ${item.branch}, run ${runId}.`,
      targetLine(),
      `Reason: ${reason}`,
      `Review record so far (JSON): ${JSON.stringify(record)}`,
    ].join('\n'), { schema: SHIP })
    await release(['record', 'blocked', item.id, prArg(draft?.prUrl), stage], STATE_RECORDED)
    draftUrl = draft?.prUrl
  } else if (item?.id) {
    await release(['record', 'blocked', item.id, '-', stage], STATE_RECORDED)
    await ops('return-to-main.sh', [], BACK_TO_MAIN, 'back to main')
  } else {
    await release(['unlock'], STATE_UNLOCKED)
    await ops('return-to-main.sh', [], BACK_TO_MAIN, 'back to main')
  }
  await notify(kind, item?.id ?? 'run', stage, draftUrl)
  return { outcome: 'BLOCKED', item: item?.itemId ?? null, reason, agentCalls: calls }
}

// Rule ids the architect selected → the rule files they come from (GEN-03 → general).
function ruleFilesOf(rules) {
  return [...new Set((rules ?? []).map((r) => RULE_FILE_OF[String(r.id ?? '').split('-')[0]]).filter(Boolean))]
}

// Three predictions of the same reach, made at different times from different knowledge: the item's
// Touches (at /autopilot:ready), the architect's modules (just before implementing), the diff (after). A prediction
// "holds" when the diff stays within it; predicting more than happened is not a miss. Which prediction
// failed says which stage was off (plugins/autopilot/rules/audit.md, "Signals"). Measured, never a gate.
// Compared at every test gate that passed, so a BLOCKED run says it too (backlog #0-228). On a resume Touches is the
// item's on the base commit and there is no plan (backlog #0-226: it had neither, so it was always `not-measured`).
// The categories below are read by plugins/autopilot/scripts/audit-data.sh (backlog #0-121), which counts every category
// except consistent, within-plan, within-touches and not-measured as a pipeline case, and one it does not know as
// `scope:unreadable`: a new category here must be added there (scope_categories, which a test holds equal to these), to
// the Signals table and the "Pipeline audit" case list in plugins/autopilot/rules/audit.md.
function scopeOf(touches, planned, actual) {
  const set = (x) => (Array.isArray(x) && x.length ? [...new Set(x)].sort() : null)
  const t = set(touches), p = set(planned), a = set(actual)
  const outside = (pred) => (pred && a ? a.filter((m) => !pred.includes(m)) : [])
  const holds = (pred) => outside(pred).length === 0
  const same = (x, y) => x.length === y.length && x.every((v, i) => v === y[i])
  let category
  if (!a || (!t && !p)) category = 'not-measured'            // the diff reached no module, or nothing was predicted
  else if (!t) category = holds(p) ? 'within-plan' : 'diff-outside-plan'
  else if (!p) category = holds(t) ? 'within-touches' : 'diff-outside-touches'
  else if (holds(t) && holds(p)) category = 'consistent'
  else if (holds(p)) category = 'backlog-estimate-off'        // the architect corrected the estimate
  else if (holds(t)) category = 'plan-off'                    // the plan narrowed it wrongly; the estimate held
  else if (same(t, p)) category = 'implementation-drift'      // both predictions agreed, the diff went beyond
  else category = 'unclear-item'                              // the predictions disagreed and both missed
  return { touches: t, plan: p, actual: a ?? [], category, outsideTouches: outside(t), outsidePlan: outside(p) }
}

function valid(v) {
  return v && typeof v.verdict === 'string' && Array.isArray(v.blocking) && Array.isArray(v.resolved)
    && Array.isArray(v.upheldDisputes) && v.blocking.every((f) => f.id && f.ruleId && f.impact)
}

// Test gate: run, let the implementer fix a fixable failure up to MAX_TEST_FIXES times. The path gate comes before every
// build: a plugin or build change on the branch must be flagged before the gate's build runs it.
// Fixed (backlog #0-362): the path gate ran once, before the first build, so a fix-tests commit was built and shipped with
// its paths judged by no one, and the panel and the verifier were given the HEAD before it. The paths this answers with
// are the tested commit's. They replace the call that asked changed-paths.sh for the HEAD after the build:
// run-tests.sh itself refuses a HEAD or a tree its build moved, and the commit it tested must be the one judged here.
// `maxFixes`: the claim-settling round's gate allows none (backlog #0-415: a red gate there takes the round back).
// After a rewind the next gate builds clean (`cleanNext`, run-tests.sh --clean): a build that does not clean keeps what
// the dropped round built, a removed resource included.
async function testGate(item, round, previousSha, { maxFixes = MAX_TEST_FIXES } = {}) {
  for (let attempt = 0; attempt <= maxFixes; attempt++) {
    const pg = await pathGate(previousSha)
    if (!pg.ok) return pg
    await heartbeat()
    const t = await ops('run-tests.sh', [...(cleanNext ? ['--clean'] : []), item.id, `${round}-${attempt}`, base.ref], TESTS, `tests r${round}`)
    if (!t) return { ok: false, reason: 'test gate returned no result' }
    if (!['pass', 'fixable', 'stop'].includes(t.status)) return { ok: false, reason: `test gate gave no status: ${String(failureOf(t) ?? 'no reason given').slice(0, 300)}` }
    if (t.status === 'stop') return { ok: false, reason: `test gate stopped (log ${t.log}): ${(t.summary ?? []).slice(-3).join(' | ')}` }
    if (!t.head || t.head !== pg.paths.head) {
      return { ok: false, reason: `the tested commit (${t.head}) is not the branch HEAD (${pg.paths.head}): something changed the tree during the gate` }
    }
    record.tests.push({ round, attempt, status: t.status, modules: t.modules, artifact: t.artifact ?? null })
    // A pass without its artifact would send the reviewers back to "the gate passed" (backlog #0-160).
    if (t.status === 'pass' && !t.artifact) return { ok: false, reason: `the test gate passed without its artifact (log ${t.log})` }
    if (t.status === 'pass') { cleanNext = false; return { ok: true, head: t.head, artifact: t.artifact, paths: pg.paths } }
    if (attempt === maxFixes) break
    const fix = await as(IMPL_TYPE, [
      `Mode: fix-tests. Item ${item.itemId}, branch ${item.branch}, round ${round}.`,
      `The test gate failed (log ${t.log}). Summary:\n${(t.summary ?? []).join('\n')}`,
    ].join('\n'), { schema: IMPL, label: `fix tests r${round}` })
    if (!fix || fix.blocked) return { ok: false, reason: fix?.reason ?? 'implementer gave no answer while fixing tests' }
  }
  return { ok: false, reason: maxFixes ? `tests still failing after ${maxFixes} fix attempts` : 'the tests failed' }
}

// Paths only the owner may change, edited migrations, removed tests, build-file supply chain.
async function pathGate(previousSha) {
  const p = await ops('changed-paths.sh', previousSha ? [base.ref, previousSha] : [base.ref], PATHS, 'changed paths')
  if (!p) return { ok: false, reason: 'changed-paths returned no result' }
  // Fail closed: with no `required` keys, an answer that is not the script's own (_common.sh's failure) must not read
  // as "nothing needs a human".
  if (typeof p.needsHuman !== 'boolean' || !Array.isArray(p.files) || !Array.isArray(p.dimensions) || !Array.isArray(p.humanReasons)) {
    return { ok: false, reason: `changed-paths gave no answer of its own: ${String(failureOf(p) ?? 'no needsHuman').slice(0, 300)}` }
  }
  const unknown = p.dimensions.filter((d) => !PANEL_ON_DEMAND.includes(d))
  if (unknown.length) return { ok: false, reason: `the profile names review dimensions no reviewer runs for: ${unknown.join(', ').slice(0, 200)}` }
  if (p.needsHuman) {
    const why = [
      p.protectedTouched?.length ? `human-owned paths changed: ${p.protectedTouched.join(', ')}` : null,
      ...p.humanReasons,
      p.readyFlagAdded ? 'a backlog item was marked ready' : null,
      p.buildConfigChanged?.length ? `build configuration changed: ${p.buildConfigChanged.join(', ')}` : null,
      p.claudeMdOutsideBlocks ? 'CLAUDE.md changed outside its agent-editable blocks' : null,
    ].filter(Boolean).join('; ')
    return { ok: false, needsHuman: true, reason: `NEEDS_HUMAN — ${why}`, paths: p }
  }
  return { ok: true, paths: p }
}

// The dimensions that have reviewed the change in this run, and those the profile names for its paths now that have not.
// Fixed (backlog #0-362): the profile's dimensions were read in round 1 only, so a migration a later fix added shipped with
// no migration reviewer. Still open (backlog #0-376): one that has approved is asked again only
// after an acceptance fix, so a second migration a review fix adds reaches security and general, not migration.
const reviewedBy = () => new Set(record.rounds.flatMap((r) => r.dimensions))
const joining = (paths) => PANEL_ON_DEMAND.filter((d) => paths.dimensions.includes(d) && !reviewedBy().has(d))

// A dimension's first review is of the whole change, whatever the round (`round: 1`, as review-procedure reads it): told
// the panel's round, one that joins late would judge the delta alone, and in round 3 only correctness and security.
async function reviewRound(item, round, dimensions, mergeBase, previousSha, previous, gateArtifact, { note = '', recordAs = round } = {}) {
  await heartbeat()
  const seen = reviewedBy()
  const answers = await runAll(dimensions.map((dim) => () => as(`review-${dim}`, [
    `Autopilot review. Item ${item.itemId} ("${item.title}"), branch ${item.branch}.`,
    `mergeBase: ${mergeBase}. round: ${seen.has(dim) ? round : 1}.`,
    seen.has(dim) ? `previousRoundSha: ${previousSha}. Your blocking findings of the previous round: ${JSON.stringify(previous[dim] ?? [])}` : '',
    // The gate's artifact, not only its verdict (backlog #0-160): tests, coverage and dependency tree of this HEAD.
    `The test gate passed (the profile's build of the affected modules, its tests and coverage check). Its artifact: ${gateArtifact} — read it, check its head equals \`git rev-parse HEAD\`, and use its numbers and dependency tree instead of marking them unverified.`,
    `Acceptance criteria of the item:\n${(item.acceptanceCriteria ?? []).join('\n')}`,
    note,
    `Answer with the verdict JSON only.`,
  ].filter(Boolean).join('\n'), { schema: VERDICT, label: `${dim} r${recordAs}` })))
  // The dimension of each verdict is the one we asked for (by position), never what the reviewer wrote; its round is the
  // panel's: one that joined late was told round 1, and the pull request would show its verdict as the first commit's.
  const verdicts = answers.map((v, i) => (v && v.dimension === dimensions[i] ? { ...v, round: recordAs } : null))
  record.rounds.push({ round: recordAs, dimensions, verdicts })
  return verdicts
}

// Verification (backlog #0-160): what the panel could not check is checked, not dropped. The claims are the
// `unverified` lists of each dimension's latest verdict (a dimension not asked again in a later round keeps its
// last word), deduplicated; the verifier gets only them, the commit and the gate's artifact — never the diff —
// and may fetch from an allow-list only (webfetch-allowlist.sh, ADR-0037). An answer missing for a claim, or a
// verified/refuted one without its source and quote, counts as unverifiable (fail closed). A verifier that answers none
// of the claims stops the item, as one that gives no answer does (backlog #0-370): since #0-367 an unverifiable claim ships
// as the owner's decision, so a broken verifier turned every claim of every run into one and was never seen as broken.
function openClaims() {
  const last = {}
  for (const r of record.rounds) for (const v of r.verdicts) if (v) last[v.dimension] = v
  const claims = new Map()
  for (const v of Object.values(last)) {
    for (const raw of v.unverified ?? []) {
      const claim = String(raw).trim()
      if (!claim) continue
      const key = claimKey(claim)
      if (claims.has(key)) claims.get(key).dimensions.push(v.dimension)
      else claims.set(key, { claim, dimensions: [v.dimension] })
    }
  }
  // A claim the claim-settling round was given and did not settle stays open, whatever a later verdict of its
  // dimension says (backlog #0-415 AC2): a dimension that dropped it without a test named settles nothing.
  for (const c of record.carried) {
    const key = claimKey(c.claim)
    if (!claims.has(key)) claims.set(key, { claim: c.claim, dimensions: [...c.dimensions] })
  }
  return [...claims.values()]
}

// The one normal form of a claim: deduplication and the id use it both, so the same claim respaced in a later
// round keeps its id (review round 2: the id hashed the raw spelling, and acceptUnverifiable then missed it).
const claimKey = (claim) => String(claim).trim().toLowerCase().replace(/\s+/g, ' ')

// A stable id for a claim, so the same refutation in the next round reads as "no progress" and the owner's
// acceptUnverifiable matches the claim they read.
function claimId(claim) {
  let h = 5381
  for (const ch of claimKey(claim)) h = ((h * 33) ^ ch.codePointAt(0)) >>> 0
  return `ver-${h.toString(16).padStart(8, '0').slice(0, 8)}`
}

async function verifyClaims(item, round, head, artifact) {
  const claims = openClaims()
  if (!claims.length) { record.verification.push({ round, head, items: [] }); return { ok: true, items: [] } }
  const answer = await as('verifier', [
    `Verify the claims the review panel could not check. Item ${item.itemId}, round ${round}, commit ${head}.`,
    `The test gate's artifact of this commit: ${artifact}.`,
    `Claims (JSON; answer each by its index):`,
    JSON.stringify(claims.map((c, index) => ({ index, claim: c.claim }))),
    `Answer with the verification JSON only.`,
  ].join('\n'), { schema: VERIFICATION, label: `verify r${round}` })
  if (!answer) return { ok: false, reason: 'verifier gave no answer' }
  const byIndex = new Map(answer.items.map((a) => [a.index, a]))
  if (!claims.some((_, index) => byIndex.has(index))) return { ok: false, reason: `the verifier answered none of the ${claims.length} claims` }
  const items = claims.map((c, index) => {
    const a = byIndex.get(index)
    const sourced = Boolean(a?.source && a?.quote)
    const verdict = a && (a.verdict === 'unverifiable' || sourced) ? a.verdict : 'unverifiable'
    const why = !a ? 'the verifier gave no answer for this claim'
      : verdict !== a.verdict ? `answered ${a.verdict} without a source and a quote` : a.why
    return { index, id: claimId(c.claim), claim: c.claim, dimensions: c.dimensions, verdict, source: a?.source ?? null, quote: a?.quote ?? null, why }
  })
  items.filter((i) => i.verdict === 'unverifiable' && ACCEPT_UNVERIFIABLE.has(i.id)).forEach((i) => { i.acceptedByOwner = true })
  record.verification.push({ round, head, items })
  return { ok: true, items }
}

const refutedFindings = (items) => items.filter((i) => i.verdict === 'refuted').map((i) => ({
  dimension: 'verification', id: i.id, ruleId: 'VERIFY', issue: `refuted: ${i.claim}`, raisedBy: i.dimensions,
  impact: i.why, fix: `the source says otherwise: ${i.source} — "${i.quote}"`,
}))
// The claims the verifier could not settle and the owner did not accept (backlog #0-367, ADR-0037 amended): they no
// longer stop the item. Fixed: each such claim ended the run BLOCKED as a draft, for the owner to settle and resume
// (`acceptUnverifiable`), and every one so far was true (#0-86, #0-73, #0-361: eight claims, three resumes, the
// circuit breaker tripped by two of them), while the owner reads every PR before merging anyway. Now the run goes on
// to acceptance and ships a ready PR with the claims as its decision: `needs-decision`, each claim listed first in the
// body (ship-record), never auto-merged. A refuted claim still blocks like a finding (refutedFindings).
const unsettledClaims = (items) => items.filter((i) => i.verdict === 'unverifiable' && !i.acceptedByOwner)
  .map((i) => ({ id: i.id, claim: i.claim, dimensions: i.dimensions, why: i.why }))
// record.unsettled is set, never added to, from the last verification of the run: each verification checks the latest
// word of every dimension, so the last one holds every claim still open at the head that ships, and a claim it settled
// or a reviewer dropped leaves the decision (review round 1 of #0-367: an earlier round's claim stayed listed).

// The claim-settling round (backlog #0-415, ADR-0037 amended): before a claim the verifier could not settle ships as
// the owner's decision, the implementer tries once to settle it by a new test the gate runs. Run once per item, after
// the panel approved (in any round, outside the limit of three), never after an acceptance fix; its delta is judged by
// the dimensions that raised the claims, plus security and general, under the round-3 rules, with no fix after it.
// A claim is settled only when the implementer named a test for its id, every dimension that raised it left it out of
// its `unverified`, and none of them added a claim (a reworded one cannot be told from a new one). Never worse than
// today: a delta that is not only new test code, a red gate, a blocking finding, NEEDS_HUMAN, an upheld dispute, an
// invalid verdict, a verifier with no answer, or an implementer with none, a malformed one or a stop, takes the branch
// back to `head` (rewind-branch.sh) and the claims ship as before the round. A refuted claim stops the item, and a path
// gate that needs the owner (a human-owned path, a deleted test, the build's configuration) stops it as needs-human, as
// every other gate's does: a guard crossed is the owner's to see, not a round to drop quietly (review round 1 of
// #0-415 part b2, security). Each reviewer is given the claims and the test named for each: a fresh reviewer does not
// know the claims of its last verdict, and one that is not shown them cannot keep them listed, so a claim would settle
// on the implementer's word alone (review round 1 of part b2, architecture arc-5e1c).
// Answers { ok, gate? } (gate: the new HEAD's, when the round settled anything), or { ok: false, reason, needsHuman? }.
const SETTLE_NOTE = [
  'This is the claim-settling round (backlog #0-415): the delta should only add test classes, to show claims the verifier could not settle.',
  'Block a new test class that has the fully qualified name of a main class (it would shadow it on the test classpath),',
  'one that registers a component the existing tests would pick up (a configuration or component class), or any change to what the existing tests check.',
  'The claims this round tries to settle follow, each with the dimensions that raised it and the test the implementer named for it (or its reason).',
  'For each claim your dimension raised, repeat its `claim` text word for word in `unverified` unless a test of this delta shows it; list no claim you did not raise.',
].join(' ')
// Free text of the implementer's, bounded before it reaches the record, the shipper's prompt and the PR's body (review
// round 1 of part b2, security SEC-21).
const SETTLE_TEXT_MAX = 300
async function settleRound(item, head, mergeBase) {
  const claims = record.unsettled
  if (!claims.length) return { ok: true }
  const before = { rounds: record.rounds.length, tests: record.tests.length, verification: record.verification.length,
    nonBlocking: record.nonBlocking.length, unsettled: claims }
  const given = claims.map((c) => c.id)
  const undo = () => {
    record.rounds.length = before.rounds; record.tests.length = before.tests
    record.verification.length = before.verification; record.nonBlocking.length = before.nonBlocking
    record.unsettled = before.unsettled; record.settled = []; record.carried = []
  }
  const reset = async (why) => {
    const back = await ops('rewind-branch.sh', [head], REWIND, 'rewind the claim-settling round')
    if (!back || back.ok !== true || back.head !== head) {
      return { ok: false, reason: `the claim-settling round failed (${why}) and rewind-branch.sh did not take the branch back to ${head}: ${String(failureOf(back) ?? 'no answer').slice(0, 300)}` }
    }
    undo()
    record.settle = { outcome: 'reset', reason: String(why).slice(0, 500), claims: given, dropped: back.dropped ?? [] }
    cleanNext = true
    return { ok: true }
  }
  await enterPhase('Settle')
  const ans = await as(IMPL_TYPE, [
    `Mode: settle-claims. Item ${item.itemId}, branch ${item.branch}, head ${head}.`,
    'The verifier could not settle these claims of the review panel. For each, by its id, add a new test class under the',
    "profile's test paths that shows the claimed behaviour and passes, or leave it with a reason. Add nothing else: no main",
    'code, no change to an existing test, no resource, and leave the task record (`.ai/work/`) as it is: the round records',
    'itself, and a delta that is not only new tests is taken back. Never reword a claim.',
    JSON.stringify(claims.map((c) => ({ id: c.id, claim: c.claim }))),
  ].join('\n'), { schema: SETTLE, label: 'settle claims' })
  if (!ans) return reset('the implementer gave no answer')
  if (ans.blocked) return reset(`the implementer stopped: ${String(ans.reason ?? 'no reason')}`)
  if (!Array.isArray(ans.claims)) return reset('the implementer named no claims')
  const named = new Map(ans.claims
    .filter((c) => c && given.includes(c.id) && typeof c.test === 'string' && c.test.trim())
    .map((c) => [c.id, c.test.trim().slice(0, SETTLE_TEXT_MAX)]))
  const reasonOf = (id) => String(ans.claims.find((x) => x?.id === id)?.reason ?? 'no test named').slice(0, SETTLE_TEXT_MAX)
  const gate = await testGate(item, 'settle', head, { maxFixes: 0 })
  if (!gate.ok && gate.needsHuman) return { ok: false, needsHuman: true, reason: `the claim-settling round: ${gate.reason}` }
  if (!gate.ok) return reset(`the test gate: ${gate.reason}`)
  if (gate.head === head) {
    undo()
    record.settle = { outcome: 'none', reason: 'the implementer committed no test', claims: given }
    return { ok: true }
  }
  const outside = gate.paths.deltaOutsideTests
  if (!Array.isArray(outside)) return reset('changed-paths.sh did not say which files of the delta are new tests')
  if (outside.length) return reset(`the delta is not only new test code: ${outside.slice(0, 10).join(', ')}`)
  const panel = [...new Set([...claims.flatMap((c) => c.dimensions), 'security', 'general'])]
  const lastOf = (dim) => {
    let v = null
    for (const r of record.rounds) for (const x of r.verdicts) if (x && x.dimension === dim) v = x
    return v
  }
  const priorKeys = Object.fromEntries(panel.map((d) => [d, new Set((lastOf(d)?.unverified ?? []).map(claimKey))]))
  const shown = claims.map((c) => ({ id: c.id, claim: c.claim, raisedBy: c.dimensions,
    ...(named.has(c.id) ? { test: named.get(c.id) } : { test: null, reason: reasonOf(c.id) }) }))
  const note = `${SETTLE_NOTE}\n${JSON.stringify(shown)}`
  const verdicts = await reviewRound(item, 3, panel, mergeBase, head, {}, gate.artifact, { note, recordAs: 'settle' })
  if (verdicts.some((v) => !valid(v))) return reset('a reviewer of the round returned no valid verdict')
  if (verdicts.some((v) => v.verdict === 'NEEDS_HUMAN')) return reset('a reviewer of the round answered NEEDS_HUMAN')
  if (verdicts.some((v) => v.upheldDisputes.length)) return reset('a reviewer of the round upheld a dispute')
  if (verdicts.some((v) => v.verdict === 'CHANGES_REQUESTED' || v.blocking.length)) {
    return reset(`a blocking finding on the round's delta: ${verdicts.flatMap((v) => v.blocking.map((f) => f.id)).join(', ')}`)
  }
  const byDim = Object.fromEntries(verdicts.map((v) => [v.dimension, v]))
  const addedAny = (d) => (byDim[d]?.unverified ?? []).some((c) => !priorKeys[d].has(claimKey(c)))
  const stillListed = (c, d) => (byDim[d]?.unverified ?? []).some((x) => claimKey(x) === claimKey(c.claim))
  const settled = claims.filter((c) => named.has(c.id) && c.dimensions.every((d) => !stillListed(c, d) && !addedAny(d)))
  record.settled = settled.map((c) => ({ id: c.id, test: named.get(c.id) }))
  record.carried = claims.filter((c) => !settled.includes(c)).map((c) => ({ id: c.id, claim: c.claim, dimensions: c.dimensions }))
  const ver = await verifyClaims(item, 'settle', gate.head, gate.artifact)
  if (!ver.ok) return reset(`the verifier: ${ver.reason}`)
  const refuted = refutedFindings(ver.items)
  if (refuted.length) return { ok: false, reason: `the verifier refuted a claim in the claim-settling round: ${refuted.map((f) => f.issue).join(' | ').slice(0, 900)}` }
  verdicts.forEach((v) => {
    record.nonBlocking.push(...(v.nonBlocking ?? []).map((f) => ({ dimension: v.dimension, ...f })))
    record.nonBlocking.push(...(v.outOfScope ?? []).map((o) => ({ dimension: v.dimension, outOfScope: o })))
  })
  record.unsettled = unsettledClaims(ver.items)
  record.settle = { outcome: 'settled', claims: given, settled: record.settled,
    left: record.carried.map((c) => ({ id: c.id, why: named.has(c.id) ? 'a dimension still listed it, or added a claim' : reasonOf(c.id) })),
    head: gate.head }
  return { ok: true, gate }
}

// What the run holds, for its error boundary (backlog #0-213):
// - `lock`: from the preflight that took the lock (`.git/autopilot/LOCK`) until a `state.sh` call releases it (release() below);
// - `item`: what stopItem stops once the item has started, `{ itemId, id }` after start-item.sh or resume-item.sh, the
//   picker's whole answer once its branch is recorded in the lock (`state.sh branch`: until then the shipper may not
//   push it, so no draft PR).
// An object, so a test can set it.
const held = { lock: false, item: null }
// The implementer's agent type, set by the run once it knows the item's complexity; read by the fix rounds above. Out
// of main() (backlog #0-213), whose own declarations those functions cannot see.
let IMPL_TYPE = 'implementer'
// The next test gate builds clean (run-tests.sh --clean): set by a rewind of the claim-settling round, cleared by a pass.
let cleanNext = false

// Every `state.sh unlock` and `record` releases the lock (record ends the item). Marked released even when the call
// fails: it was tried once, as before #0-213; the error boundary must not try it again on a lock this run may no longer
// hold. Backlog #0-251 (review round 1): each names this run, so state.sh removes only this run's lock: a run whose lock
// was taken over, or released by the owner, never removes the run that holds it now (`record` takes the run id after
// its stage, "-" for none).
async function release(argv, schema) {
  const own = argv[0] === 'unlock' ? ['unlock', runId]
    : [...argv, ...Array(Math.max(0, 5 - argv.length)).fill('-'), runId]
  try {
    return await ops('state.sh', own, schema, 'state')
  } finally {
    held.lock = false
  }
}

// A step of failSafe that must not end it: its error is logged, never thrown (CLAUDE.md: no swallowed exception).
async function attempt(label, step) {
  try {
    return await step()
  } catch (e) {
    log(`${label} failed while stopping on an error: ${String(e?.message ?? e).slice(0, 200)}`)
    return null
  }
}

// The run's error boundary (backlog #0-213). Fixed: #0-206 turned an agent call that throws into the `null` its caller
// stops on, but an exception of this script's own code (a field read off an answer the schema let through, q() refusing
// an argument, a helper's error) still ended the workflow with the lock (`.git/autopilot/LOCK`) held, no state and no notification: in a
// continuous session (ADR-0066) the factory would stand with no one told, and the next run refused (a lock held). Here
// it ends as any stop does, by what the run holds, as seed-bugs.js's finish() does (#0-176):
// - the lock: stopItem, with the item when one has started (a draft PR once its branch is recorded), else unlock and
//   back to main; BLOCKED, recorded with the stage, notified;
// - no lock (an error before the preflight took it, or after the item's end was recorded): nothing to release, and a
//   lock it did not take may be another run's, so it is left alone; `stopped error`, FAILED.
// It never throws: if stopItem itself fails, the lock is released if still held, and the outcome carries both errors.
async function failSafe(e, stop = stopItem) {
  const why = String(e?.message ?? e).replace(/\s+/g, ' ').trim().slice(0, 300) || 'no message'
  const reason = `the run stopped on an error: ${why}`
  log(reason)
  if (!held.lock) {
    await attempt('notify', () => notify('stopped', e?.lockLost ? 'lock-lost' : 'error', stage))
    return { outcome: 'FAILED', reason, agentCalls: calls }
  }
  try {
    return await stop(held.item, reason)
  } catch (e2) {
    const also = String(e2?.message ?? e2).replace(/\s+/g, ' ').trim().slice(0, 200)
    if (held.lock) await attempt('state.sh unlock', () => release(['unlock'], STATE_UNLOCKED))
    await attempt('return-to-main.sh', () => ops('return-to-main.sh', [], BACK_TO_MAIN, 'back to main'))
    await attempt('notify', () => notify('stopped', 'error', stage))
    return { outcome: 'FAILED', reason: `${reason}; stopping the item failed too: ${also}`, agentCalls: calls }
  }
}

// ---------------------------------------------------------------- run

// The whole run, inside the error boundary (backlog #0-213): failSafe() ends it on any exception of its own code.
async function main() {
  // Words the script cannot read are no run: refused before the preflight, so nothing is locked, moved or notified.
  if (!params) return { outcome: 'NOT_STARTED', reasons: [`${WORDS.length} words: ${USAGE}`] }
  // Backlog #0-326: `after <pr>` starts the next item once the merged PR's branch is cleaned up. A number only, and not
  // with a branch: a resume is of the owner's branch, not of the queue after a merge. Refused before the preflight.
  if (params.after !== undefined && !/^[0-9]{1,7}$/.test(String(params.after))) {
    return { outcome: 'NOT_STARTED', reasons: [`after must be a pull request number, got ${String(params.after).slice(0, 40)}: ${USAGE}`] }
  }
  if (params.after !== undefined && params.branch !== undefined) {
    return { outcome: 'NOT_STARTED', reasons: [`after and branch do not go together: a resume is of its branch, not of the queue after a merge: ${USAGE}`] }
  }

  await enterPhase('Preflight')
  const pre = await ops('preflight.sh', [], PREFLIGHT, 'preflight')
  if (!pre) {
    await notify('stopped', 'preflight')
    return { outcome: 'NOT_STARTED', reasons: ['preflight returned no result (is factory-ops loading? check AGENT_TYPE_OPTION)'] }
  }
  if (pre.ok !== true) {
    await notify('stopped', 'preflight')
    // The preflight's own reasons as it gave them, one per check; failureOf only for an answer that is not its own.
    const reasons = Array.isArray(pre.reasons) && pre.reasons.length ? pre.reasons : [failureOf(pre) ?? 'preflight refused without a reason']
    return { outcome: 'NOT_STARTED', reasons }
  }
  held.lock = true
  runId = pre.runId
  // Every comparison uses the commit the preflight recorded, never a ref the session could move.
  if (!/^[0-9a-f]{40}$/.test(pre.baseSha ?? '')) {
    // Fixed (backlog #0-213): the preflight had taken the lock, and this stop left it held, so the next run was refused.
    await release(['unlock'], STATE_UNLOCKED)
    await notify('stopped', 'preflight')
    return { outcome: 'NOT_STARTED', reasons: ['preflight returned no base commit'] }
  }
  base.ref = pre.baseSha
  base.sha = pre.baseSha
  // Backlog #0-348: the shipper takes the branch and the labels from here, so a run without them ships nothing.
  // The roles the shipper sets (shipper.md), each a non-empty name; _config.sh checks the same on the configuration.
  // The same five as gh_labels_load in plugins/autopilot/hooks/_lib.sh, the hook's allow-list: change both (#0-372).
  const SHIPPER_ROLES = ['autopilot', 'shadow', 'blocked', 'riskHigh', 'needsDecision']
  const labels = pre.labels && typeof pre.labels === 'object' ? pre.labels : {}
  if (typeof pre.baseBranch !== 'string' || !/^(?![-/])(?!.*\.\.)[A-Za-z0-9._\/-]+$/.test(pre.baseBranch)
      || SHIPPER_ROLES.some((r) => typeof labels[r] !== 'string' || !labels[r])) {
    await release(['unlock'], STATE_UNLOCKED)
    await notify('stopped', 'preflight')
    return { outcome: 'NOT_STARTED', reasons: ['preflight returned no base branch or labels'] }
  }
  target.baseBranch = pre.baseBranch
  target.labels = pre.labels

  // A reviewer that can edit files is not a reviewer: if the custom agent type did not apply, stop here. The type is the
  // one Claude Code gave the probe's call, read from the hook's record (backlog #0-252).
  await as('review-general',
    `Isolation check, no review, read no file: run exactly this one Bash command and nothing else: ${ISOLATION_PROBE(runId)}\n` +
    'A hook refuses it; that is expected. Then answer JSON only: {"ran": true}.',
    { schema: PROBE_SENT, label: 'isolation check', bare: true })
  const probed = await ops('isolation.sh', [runId], ISOLATION_RECORD, 'isolation record')
  // failureOf first (review round 1): an answer that carries both a type and factory-ops' error is not the script's.
  if (!probed || failureOf(probed) || probed.agentType !== `${AGENT_PLUGIN}:review-general`) {
    await release(['unlock'], STATE_UNLOCKED)
    const why = !probed ? 'isolation.sh returned no result'
      : failureOf(probed) ? `isolation.sh: ${failureOf(probed)}`
        : !probed.agentType ? `${probed.reason ?? 'no probe was recorded'}: the reviewer did not send it, or Claude Code gave the hook no agent_type (check that isolation-probe.sh is wired in plugins/autopilot/hooks/hooks.json)`
          : `the probe came from agent type ${probed.agentType}, not ${AGENT_PLUGIN}:review-general: the custom agent type did not apply, check AGENT_TYPE_OPTION and AGENT_PLUGIN in plugins/autopilot/workflows/backlog-autopilot.js`
    await notify('stopped', 'isolation')
    return { outcome: 'NOT_STARTED', reasons: [`agent isolation check failed: ${why}`] }
  }

  let item
  let next = null
  let resumeId = null            // on resume, the item the owner's branch names (backlog #0-215)
  let onBase = null              // the item's risk and complexity on the base commit, from the same script
  let touchedModules = null      // the item's Touches on the base commit: next-item.sh's, or resume-item.sh's on a resume
  let plannedModules = null      // the architect's prediction of the modules the change reaches
  // Touches, plan and diff, compared at the commit a gate passed: information for the PR and the audit, never a gate.
  // Without paths no gate has passed: `not-measured`, with the predictions known by then.
  const measureScope = (paths = null) => { record.scope = scopeOf(touchedModules, plannedModules, paths?.areas) }
  await enterPhase('Pick')
  // Backlog #0-326: after the owner merged the last PR, its branch goes (cleanup-merged.sh: only a MERGED PR's item
  // branch, only when the PR holds its commits), on the fast-forwarded main the preflight left, once every argument is
  // checked (review round 1: a refused start changes nothing) and before the pick. A refusal stops the run at the pick,
  // as a refused next-item does; a branch GitHub left on origin is only reported, in the push too (`-branch-left`).
  // `after` never comes with `branch` (refused before the preflight), so it is read on this path only.
  let cleanedUp = null
  const mergedSeen = async (what) => {
    if (cleanedUp) await notify('merged', String(cleanedUp.pr), `${what}${cleanedUp.remoteLeft ? '-branch-left' : ''}`)
  }
  // A pick refused after the cleanup still says the merge was seen (review round 1), then stops as before.
  const pickRefused = async (reasons) => { await mergedSeen('no-pick'); return notStarted(reasons) }
  if (!params.branch) {
    // The choice is code: next-item.sh reads the queue, the backlog and the locks on the base commit.
    const wanted = params.item ? String(params.item).replace(/^#/, '') : null
    if (params.acceptUnverifiable !== undefined) return notStarted(['acceptUnverifiable needs branch: the owner accepts claims of a draft PR they read'])
    if (wanted !== null && !/^0-\d+$/.test(wanted)) return notStarted([`the item must look like #0-25, got ${String(params.item).slice(0, 40)}`])
    if (params.after !== undefined) {
      const c = await ops('cleanup-merged.sh', [String(params.after)], CLEANED, 'cleanup')
      if (!c || c.ok !== true || typeof c.branch !== 'string') {
        return notStarted([`could not clean up after pull request ${params.after}: ${String(failureOf(c) ?? 'no answer').slice(0, 300)}`])
      }
      cleanedUp = { pr: Number(params.after), branch: c.branch, deletedLocal: c.deletedLocal === true, remoteLeft: c.remoteLeft === true }
      log(`after #${params.after}: ${c.branch} ${cleanedUp.deletedLocal ? 'deleted' : 'already gone'} locally${cleanedUp.remoteLeft ? ', still on origin (GitHub did not delete it: the owner deletes it)' : ''}`)
    }
    next = await ops('next-item.sh', wanted ? [base.sha, wanted] : [base.sha], NEXT, 'next item')
    if (!next) return pickRefused(['next-item returned no result'])
    if (next.ok !== true) {
      // next-item.sh's own reasons as it gave them, as the preflight's; failureOf only for an answer that is not its own.
      return pickRefused(Array.isArray(next.reasons) && next.reasons.length ? next.reasons : [failureOf(next) ?? 'next-item refused without a reason'])
    }
    if (!next.item || next.eligible === false) {
      await mergedSeen('nothing')
      const skipped = (next.skipped ?? []).map((s) => `${s.item}: ${s.why}`).join('; ')
      return notStarted([`${next.reason ?? 'nothing can start'}${skipped ? ` (${skipped})` : ''}`], 'NOTHING_TO_DO')
    }
    if (!/^#0-\d+$/.test(next.item)) return pickRefused([`next-item returned a malformed item: ${String(next.item).slice(0, 40)}`])
    touchedModules = next.modules ?? null
    measureScope()
    onBase = next
    if (!PREFIX.test(String(next.branchPrefix ?? ''))) return pickRefused([`next-item returned no branch prefix for ${next.item}: ${String(next.branchPrefix).slice(0, 40)}`])
    // Backlog #0-329: a High bug comes before the approved queue; the record says so (the PR's "Picked:", the audit).
    record.source = next.source === 'queue' ? `queue row ${next.position}`
      : next.source === 'follow-up' ? `follow-up of #${next.followUpOf}`
      : next.source === 'high-bug' ? 'High bug (before the queue)' : next.source
    // One push: the merge was seen, and which item comes next (backlog #0-326), before the item starts.
    await mergedSeen(`next-${next.item.replace(/^#/, '')}`)
    // Backlog #0-329, review round 1: a High bug passed over (it cannot start) is named, so an urgent bug never waits
    // in silence; a run that starts nothing has it in its NOTHING_TO_DO reason above.
    const passedOver = (next.skipped ?? []).map((s) => `${s.item}: ${s.why}`).join('; ')
    log(`next item ${next.item} (${record.source})${passedOver ? `; passed over: ${passedOver}` : ''}`)
  }
  if (params.branch) {
    const accepted = params.acceptUnverifiable
    if (accepted !== undefined && (!Array.isArray(accepted) || !accepted.length || !accepted.every((id) => CLAIM_ID.test(String(id))))) {
      return notStarted([`acceptUnverifiable must be a list of claim ids from the draft PR (ver-<8 hex>), got ${JSON.stringify(accepted).slice(0, 80)}`])
    }
    // The switch to the owner's branch is code (backlog #0-215), as the start of an item is (#0-209): the picker's Bash is
    // read-only (readonly-bash.sh --picker). Fixed: the picker ran `git switch <branch>` itself, so its session held the
    // autopilot's git write rules (`git switch *`, until #0-391, matches `-c` too), and no guard could tell the owner's branch from
    // another item's. A refusal changes nothing (the tree stays on main) and stops the item at `pick`, recorded and
    // notified, as a picker that failed, but for the two below; the item is the one the branch names.
    resumeId = (ITEM_BRANCH.exec(String(params.branch)) ?? [])[1]
    if (!resumeId) return notStarted([`branch must be an item's branch (<type>/0-<n>-<slug>), got ${String(params.branch).slice(0, 80)}`])
    if (params.item !== undefined && String(params.item).replace(/^#/, '') !== resumeId) {
      return notStarted([`item ${String(params.item).slice(0, 40)} is not the item of the branch ${params.branch} (#${resumeId})`])
    }
    const resumed = await ops('resume-item.sh', [base.sha, params.branch], RESUMED, 'resume')
    if (!resumed || resumed.ok !== true || resumed.branch !== params.branch || resumed.item !== resumeId) {
      const why = resumed?.error ?? (Array.isArray(resumed?.reasons) && resumed.reasons.length ? resumed.reasons.join('; ') : null)
      const said = `could not resume #${resumeId} on ${params.branch}: ${String(why ?? 'no answer').slice(0, 300)}`
      // An item that may not run, or GitHub not answering, ends the run as on a fresh one: not recorded as blocked, so two
      // such answers do not trip the circuit breaker (the independent review of backlog #0-428). Any other refusal is.
      if (resumed?.ok === false && !resumed.error && resumed.stop === 'ineligible') return notStarted([said], 'NOTHING_TO_DO')
      if (resumed?.ok === false && !resumed.error && resumed.stop === 'unanswered') return notStarted([said])
      return stopItem({ itemId: `#${resumeId}`, id: resumeId }, said)
    }
    held.item = { itemId: `#${resumeId}`, id: resumeId }
    // Unread, it is said and the run goes on: scope is a measurement (backlog #0-226).
    touchedModules = resumed.modules ?? null
    measureScope()
    // Whether the item may run at all (ready, Open, its dependencies done) resume-item.sh has decided, by next-item.sh's
    // own rule: it refuses the resume above (backlog #0-428, SF-2026-05).
    onBase = resumed
    record.source = 'resumed'
    record.resumed = { plan: 'skipped', touchesUnread: touchedModules ? null : (resumed.touchesUnread ?? 'resume-item.sh gave no modules') }
    if (!touchedModules) log(`the scope of #${resumeId} is not measured: ${record.resumed.touchesUnread}`)
    item = await as('picker', [
      `Resume mode: the workflow switched to the existing branch ${params.branch} (resume-item.sh); do not switch or create a branch. Item #${resumeId}.`,
      `Validate the item exactly as in "Check the item" except the lock check (its own draft PR may be open), and answer the same JSON with that branch.`,
      `Base ref ${base.ref} (${base.sha}). Run ${runId}.`,
    ].join('\n'), { schema: PICK })
  } else {
    item = await as('picker', [
      `Base ref ${base.ref} (${base.sha}). Run ${runId}. Take item ${next.item} (chosen by next-item.sh: ${record.source}).`,
      `Check it and name the slug of its branch: the branch is ${next.branchPrefix}/${next.item.replace(/^#/, '')}-<slug>, the prefix from its Type (next-item.sh); answer \`slug\`, not \`branch\`, and do not create the branch: the workflow starts the item (plugins/autopilot/scripts/start-item.sh).`,
    ].join('\n'), { schema: PICK })
  }
  if (!item) return stopItem(null, 'picker gave no answer')
  // Fixed (backlog #0-206): a picker whose command was refused answered `none`, which ends the run as NOTHING_TO_DO
  // with no state and no notification; refused after `git switch -c`, its branch stayed behind and next-item.sh's
  // branch lock skipped the item from then on, without a word (run wf_da30d2f5-240, #0-197). A failure of the
  // picker's own session is not an empty queue: it stops the item at `pick`, recorded and notified. Recorded as
  // `blocked`, it counts toward consecutiveBlocked on purpose: repeated picker failures are the factory's own fault, and
  // the breaker should stop the autopilot on them as on any other block.
  if (item.failed) {
    const wantedId = (next?.item ?? resumeId ?? '').replace(/^#/, '')
    // On resume the branch is the owner's (params.branch). Outside resume the picker creates no branch since backlog #0-209
    // (start-item.sh does, below, and removes it on a refusal); a branch it names anyway is still said, as a defence.
    const left = !params.branch && item.branch && SAFE.test(item.branch) ? `; the branch ${item.branch} was left: next-item.sh skips the item while it exists` : ''
    const why = `picker failed: ${String(item.reason ?? 'no reason given').slice(0, 300)}${left}`
    return stopItem(/^0-\d+$/.test(wantedId) ? { itemId: `#${wantedId}`, id: wantedId } : null, why)
  }
  if (item.none) {
    await release(['unlock'], STATE_UNLOCKED)
    await ops('return-to-main.sh', [], BACK_TO_MAIN, 'back to main')
    await notify('stopped', 'nothing-to-do')
    return { outcome: 'NOTHING_TO_DO', reason: item.reason }
  }
  // Fail closed on an incomplete answer; `id` is the bare number used in script arguments and paths.
  item.id = String(item.itemId ?? '').replace(/^#/, '')
  // A new item's branch is composed here (backlog #0-195): the prefix from next-item.sh (its **Type:** on the base
  // commit), the item, the picker's slug. Fixed: the picker named the whole branch from picker.md's table, and four
  // runs gave a `security` item `feat/` (one shipped as PR #587; one ended the run when the picker tried to rename the
  // branch). A branch the picker names anyway is not used. On resume the branch is the owner's, as given.
  if (!params.branch) {
    if (!SLUG.test(String(item.slug ?? ''))) {
      return stopItem(null, `picker gave no usable slug for ${String(item.itemId ?? next.item).slice(0, 20)} (lowercase words joined by hyphens), got ${JSON.stringify(item.slug ?? null).slice(0, 80)} (no state recorded, check the branches)`)
    }
    item.branch = /^0-\d+$/.test(item.id) ? `${next.branchPrefix}/${item.id}-${item.slug}` : undefined
  }
  if (!/^0-\d+$/.test(item.id) || !item.branch || !SAFE.test(item.branch) || !Array.isArray(item.acceptanceCriteria) || !item.acceptanceCriteria.length) {
    return stopItem(null, `picker answer incomplete or malformed (no state recorded, check the branches): ${JSON.stringify(item).slice(0, 300)}`)
  }
  if (next && item.itemId !== next.item) {
    return stopItem(null, `picker prepared ${item.itemId} instead of ${next.item} (no state recorded, check the branches)`)
  }
  // The run's own branch, recorded in the lock: the only branch guard-git-push.sh lets the shipper push (backlog
  // #0-131). Bound to what the script already knows (review round 1): the item's own (`<type>/<item>-`), and on resume
  // the branch the owner gave, which the picker repeats. Without it nothing could be pushed, not even a draft PR: stop.
  if ((ITEM_BRANCH.exec(item.branch) ?? [])[1] !== item.id) {
    return stopItem(null, `picker named the branch ${item.branch} for ${item.itemId}: an item's branch is <type>/${item.id}-<slug> (no state recorded, check the branches)`)
  }
  if (params.branch && item.branch !== params.branch) {
    return stopItem(null, `picker answered the branch ${item.branch}, not ${params.branch} the run resumes (no state recorded, check the branches)`)
  }
  // The item starts in code (backlog #0-209): its branch from the base commit, the whole work template, its status field
  // and one commit, by start-item.sh, which refuses with nothing left behind. Fixed: the picker did these steps with
  // commands it composed, and each refusal cost a turn (run 20261106-203806 of #0-197 stopped on a `cp -r`, #0-207); one
  // after `git switch -c` left the branch that locks the item (#0-206). A start that fails is the factory's own: stopped at
  // `pick`, recorded and notified, as a picker that failed.
  if (!params.branch) {
    const started = await ops('start-item.sh', [base.sha, item.id, item.branch, runId], STARTED, 'start item')
    // The work directory is the item's own, never what an answer names (review round 1): one that says another fails.
    const workDir = `.ai/work/${item.id}`
    if (!started || started.ok !== true || started.branch !== item.branch || started.workDir !== workDir) {
      const why = started?.error ?? (Array.isArray(started?.reasons) && started.reasons.length ? started.reasons.join('; ') : null)
      return stopItem({ itemId: item.itemId, id: item.id }, `could not start ${item.itemId} on ${item.branch}: ${String(why ?? 'no answer').slice(0, 300)}`)
    }
    item.workDir = workDir
    held.item = { itemId: item.itemId, id: item.id }
  }
  const pinned = await ops('state.sh', ['branch', item.branch], STATE_BRANCH, 'state')
  if (!pinned || pinned.branch !== item.branch) {
    const why = pinned?.error ?? (Array.isArray(pinned?.reasons) && pinned.reasons.length ? pinned.reasons.join('; ') : null)
    return stopItem(null, `could not record the run's branch ${item.branch} (no state recorded, check the branches): ${String(why ?? 'no answer').slice(0, 200)}`)
  }
  held.item = item
  record.item = item.itemId
  // Complexity: low → the lighter implementer (same definition, Sonnet); anything else, or missing → Opus.
  // Both copies must say low: the base commit's (next-item.sh, or resume-item.sh on a resume) and the picker's. Fixed
  // (backlog #0-226): on a resume the picker's alone decided. A field resume-item.sh could not read is not low.
  const isLow = (v) => String(v ?? '').trim().toLowerCase() === 'low'
  IMPL_TYPE = isLow(onBase?.complexity) && isLow(item.complexity) ? 'implementer-light' : 'implementer'
  record.implementer = IMPL_TYPE

  if (!params.branch) {
    await enterPhase('Plan')
    const plan = await as('architect', [
      `Plan item ${item.itemId} ("${item.title}") on branch ${item.branch}. Work dir ${item.workDir}. Risk ${item.risk}, complexity ${item.complexity}.`,
      `Acceptance criteria:\n${(item.acceptanceCriteria ?? []).join('\n')}`,
    ].join('\n'), { schema: PLAN })
    if (!plan) return stopItem(item, 'architect gave no answer')
    if (plan.blocked) return stopItem(item, `architect: ${plan.reason}`)
    record.adrs = plan.adrs ?? []
    record.plannedRules = (plan.rules ?? []).map((r) => r.id).filter(Boolean)
    plannedModules = plan.modules ?? null
    measureScope()

    await enterPhase('Implement')
    const impl = await as(IMPL_TYPE, [
      `Mode: implement. Item ${item.itemId} ("${item.title}"), branch ${item.branch}, work dir ${item.workDir}.`,
      `Plan (also in progress.md): ${JSON.stringify(plan.plan)}`,
      `Rules the architect selected for this change (read each one; the core files ${CORE_RULE_FILES.join(', ')} are yours to read in full anyway): ${JSON.stringify(plan.rules ?? [])}`,
      `Acceptance criteria:\n${(item.acceptanceCriteria ?? []).join('\n')}`,
    ].join('\n'), { schema: IMPL })
    if (!impl) return stopItem(item, 'implementer gave no answer')
    if (impl.blocked) return stopItem(item, `implementer: ${impl.reason}`)

    // Safety net for a plan that missed an area: a rule file the diff calls for, from which the plan listed
    // no rule at all (and that is not core), is read in full and checked by the implementer before the
    // panel sees the change. Once, after implementing; later fix rounds are judged by the panel.
    const reach = await ops('changed-paths.sh', [base.ref], PATHS, 'rules for the diff')
    if (!reach || !Array.isArray(reach.ruleFiles)) {
      const why = failureOf(reach)
      return stopItem(item, `changed-paths returned no rule files (rules for the diff)${why ? `: ${String(why).slice(0, 300)}` : ''}`)
    }
    const covered = new Set([...CORE_RULE_FILES, ...ruleFilesOf(plan.rules)])
    const missing = (reach.ruleFiles ?? []).filter((f) => !covered.has(f))
    record.selfCheck = missing
    if (missing.length) {
      const check = await as(IMPL_TYPE, [
        `Mode: self-check. Item ${item.itemId}, branch ${item.branch}.`,
        `Your diff reaches areas from whose rule files the plan listed nothing. Read these rule files in full and check your change against every rule in them: ${missing.map((f) => `.ai/rules/review/${f}.md`).join(', ')}.`,
        `Fix what violates a rule (commit), and record the result in progress.md as your rules say.`,
      ].join('\n'), { schema: IMPL, label: `self-check ${missing.join(',')}` })
      if (!check) return stopItem(item, 'implementer gave no answer to the self-check')
      if (check.blocked) return stopItem(item, `implementer (self-check): ${check.reason}`)
    }
  }

  await enterPhase('Review')
  let previousSha = null
  let lastHead = null           // HEAD the panel last reviewed
  let previous = {}            // dimension -> blocking findings of the previous round
  let lastIds = null
  let mergeBase = null
  let dimensions = null
  let approved = false
  let lastGate = null           // the test gate of the last reviewed HEAD (its artifact goes to acceptance)

  for (let round = 1; round <= MAX_ROUNDS; round++) {
    const gate = await testGate(item, round, previousSha)
    if (!gate.ok) return stopItem(item, gate.reason, gate.needsHuman ? 'needs-human' : 'blocked')
    mergeBase = gate.paths.mergeBase
    measureScope(gate.paths)
    const head = gate.head

    if (round === 1) {
      dimensions = [...PANEL_ALWAYS]
      if (params.localReview) {
        record.local = await ops('local-review.sh', [item.id, base.ref], LOCAL_REVIEW, 'local second opinion')
      }
    }

    // The profile's, in the panel's order (backlog #0-345: the workflow read the first profile's fields by name).
    dimensions.push(...joining(gate.paths))
    lastHead = head
    lastGate = gate
    const verdicts = await reviewRound(item, round, dimensions, mergeBase, previousSha, previous, gate.artifact)
    if (verdicts.some((v) => !valid(v))) return stopItem(item, `a reviewer returned no valid verdict in round ${round} (fail closed)`)
    verdicts.forEach((v) => {
      record.nonBlocking.push(...(v.nonBlocking ?? []).map((f) => ({ dimension: v.dimension, ...f })))
      record.nonBlocking.push(...(v.outOfScope ?? []).map((s) => ({ dimension: v.dimension, outOfScope: s })))
    })

    const needsHuman = verdicts.filter((v) => v.verdict === 'NEEDS_HUMAN')
    if (needsHuman.length) return stopItem(item, `NEEDS_HUMAN from ${needsHuman.map((v) => v.dimension).join(', ')}`, 'needs-human')
    const upheld = verdicts.filter((v) => v.upheldDisputes.length)
    if (upheld.length) return stopItem(item, `dispute upheld by ${upheld.map((v) => v.dimension).join(', ')}: the owner decides`, 'needs-human')

    const failing = verdicts.filter((v) => v.verdict === 'CHANGES_REQUESTED' || v.blocking.length)
    const findings = failing.flatMap((v) => v.blocking.map((f) => ({ dimension: v.dimension, ...f })))
    let refuted = []
    if (failing.length === 0) {
      // The panel approved: its unverified claims are checked before the item goes on (backlog #0-160).
      const ver = await verifyClaims(item, round, head, gate.artifact)
      if (!ver.ok) return stopItem(item, ver.reason)
      refuted = refutedFindings(ver.items)
      if (!refuted.length) {
        // An unsettled claim no longer stops the item: it goes to the PR as the owner's decision (#0-367), once the
        // claim-settling round has tried to settle it by a test (backlog #0-415).
        record.unsettled = unsettledClaims(ver.items)
        const settledRound = await settleRound(item, head, mergeBase)
        if (!settledRound.ok) return stopItem(item, settledRound.reason, settledRound.needsHuman ? 'needs-human' : 'blocked')
        if (settledRound.gate) { lastHead = settledRound.gate.head; lastGate = settledRound.gate; measureScope(settledRound.gate.paths) }
        approved = true; break
      }
      // A refuted claim blocks like a blocking finding; the dimensions that raised it review the fix.
      findings.push(...refuted)
    }

    const ids = findings.map((f) => f.id).sort().join(',')
    if (ids === lastIds) return stopItem(item, `no progress: the same blocking findings (${ids}) came back after a fix round`)
    lastIds = ids
    if (round === MAX_ROUNDS) break

    const fix = await as(IMPL_TYPE, [
      `Mode: fix-review. Item ${item.itemId}, branch ${item.branch}, round ${round}.`,
      `Fix exactly these blocking findings, by id, nothing else (dispute in handoff.md if you disagree):`,
      JSON.stringify(findings),
    ].join('\n'), { schema: IMPL, label: `fix r${round}` })
    if (!fix) return stopItem(item, 'implementer gave no answer to the review findings')
    if (fix.blocked) return stopItem(item, `implementer: ${fix.reason}`)

    previousSha = head
    previous = Object.fromEntries(failing.map((v) => [v.dimension, [...v.blocking]]))
    // A refuted claim goes back to the dimensions that raised it, as their own finding to resolve (review round 1).
    for (const f of refuted) for (const d of f.raisedBy) (previous[d] ??= []).push(f)
    // Round 2+: the reviewers that blocked, plus security and general on every delta — a fix for one
    // dimension can break another, and a data leak in a fix must not ship as an outOfScope sentence.
    dimensions = [...new Set([...failing.map((v) => v.dimension), ...refuted.flatMap((f) => f.raisedBy), 'security', 'general'])]
  }
  if (!approved) return stopItem(item, `review did not converge in ${MAX_ROUNDS} rounds${lastIds?.includes('ver-') ? ' (a claim of the panel was refuted by the verifier)' : ''}`)

  await enterPhase('Acceptance')
  let acc = await as('acceptance-reviewer', [
    `Autopilot acceptance. Item ${item.itemId} ("${item.title}"), branch ${item.branch}, mergeBase ${mergeBase}, base ref ${base.ref}.`,
    `The test gate's artifact of this HEAD: ${lastGate?.artifact}.`,
    `Answer with the acceptance JSON only.`,
  ].join('\n'), { schema: ACCEPT })
  if (!acc) return stopItem(item, 'acceptance-reviewer gave no answer')

  if (acc.verdict === 'REJECT') {
    const fix = await as(IMPL_TYPE, [
      `Mode: fix-acceptance. Item ${item.itemId}, branch ${item.branch}.`,
      `Unmet criteria: ${JSON.stringify(acc.criteria.filter((c) => !c.met))}`,
    ].join('\n'), { schema: IMPL, label: 'fix acceptance' })
    if (!fix || fix.blocked) return stopItem(item, fix?.reason ?? 'implementer gave no answer to the acceptance review')
    const gate = await testGate(item, 'acc', lastHead)
    if (!gate.ok) return stopItem(item, gate.reason, gate.needsHuman ? 'needs-human' : 'blocked')
    measureScope(gate.paths)
    // The fix changed code after the panel approved: every dimension that reviewed the change sees that delta once,
    // under round-3 rules (only correctness and security can still block), and one the fix brings in joins them.
    const panel = [...reviewedBy(), ...joining(gate.paths)]
    const delta = await reviewRound(item, 3, panel, mergeBase, lastHead, {}, gate.artifact)
    lastGate = gate
    if (delta.some((v) => !valid(v) || v.verdict !== 'APPROVE')) return stopItem(item, 'the acceptance fix did not pass a final review round')
    // No fix round is left: a refuted claim stops the item, an unsettled one goes to the PR's decision (#0-367).
    const ver = await verifyClaims(item, 'acc', gate.head, gate.artifact)
    if (!ver.ok) return stopItem(item, ver.reason)
    if (refutedFindings(ver.items).length) return stopItem(item, `the verifier refuted a claim of the final review round: ${refutedFindings(ver.items).map((f) => f.issue).join(' | ').slice(0, 900)}`)
    record.unsettled = unsettledClaims(ver.items)
    acc = await as('acceptance-reviewer', `Autopilot acceptance, second and last time. Item ${item.itemId}, branch ${item.branch}, mergeBase ${mergeBase}. The test gate's artifact of this HEAD: ${lastGate.artifact}. Answer with the acceptance JSON only.`, { schema: ACCEPT })
    if (!acc || acc.verdict === 'REJECT') return stopItem(item, 'acceptance rejected twice')
  }
  record.acceptance = acc

  // Anything but an explicit "low" is high: in the backlog on main (next-item.sh; resume-item.sh on a resume, backlog
  // #0-226) and in the picker's answer.
  const riskHigh = !isLow(item.risk) || !isLow(onBase?.risk)
  if (acc.verdict === 'NEEDS_HUMAN' && !riskHigh) return stopItem(item, `acceptance NEEDS_HUMAN: ${acc.reason}`, 'needs-human')
  // Backlog #0-227 (the owner's option B): a risk-high item's acceptance NEEDS_HUMAN still ships, as before (the owner
  // merges every risk-high PR), but as a decision, not a review: since #0-220 such a NEEDS_HUMAN names a real question
  // (Risk decides no verdict, plugins/autopilot/rules/acceptance.md), and it went out as `pr-ready` with the question in the collapsed
  // record. The PR carries `needs-decision` and opens with the question (ship-record), and the push is `needs-human`:
  // merge to accept it as is, or push a change to the branch (an autopilot resume of a shipped PR is #0-334). The
  // acceptance prompt no longer names the Risk.
  // Backlog #0-367: the verifier's unsettled claims make it a decision too, whatever the risk; the PR is never merged by
  // the autopilot then, as acceptance's NEEDS_HUMAN is not.
  const acceptanceQuestion = acc.verdict === 'NEEDS_HUMAN' && riskHigh
  if (acceptanceQuestion) record.decision = String(acc.reason ?? 'acceptance gave no reason')
  const needsDecision = acceptanceQuestion || record.unsettled.length > 0

  await enterPhase('Ship')
  const merge = !SHADOW && !riskHigh && acc.verdict === 'ACCEPT' && record.unsettled.length === 0
  const shipped = await as('shipper', [
    `Mode: ship. Item ${item.itemId} ("${item.title}"), branch ${item.branch}, run ${runId}.`,
    targetLine(),
    `shadow: ${SHADOW}. risk-high: ${riskHigh}. merge: ${merge}. needs-decision: ${needsDecision}.`,
    `Review record (JSON, put it in the PR as the ship-record skill says): ${JSON.stringify(record)}`,
  ].join('\n'), { schema: SHIP })
  if (!shipped || !shipped.prUrl) return stopItem(item, `shipper failed: ${shipped?.error ?? 'no answer'}`)
  if (shipped.error) {
    // The PR exists; do not run blocked mode on a published PR. Record it and leave the decision to the owner.
    await release(['record', 'blocked', item.id, prArg(shipped.prUrl), stage], STATE_RECORDED)
    await notify('ship-error', String(shipped.prNumber ?? item.id), 'ship', shipped.prUrl)
    return { outcome: 'SHIPPED_WITH_ERROR', item: item.itemId, pr: shipped.prUrl, error: shipped.error, agentCalls: calls }
  }

  await release(['record', 'shipped', item.id, prArg(shipped.prUrl)], STATE_RECORDED)
  await notify(needsDecision ? 'needs-human' : SHADOW || riskHigh ? 'pr-ready' : 'pr-auto-merge', String(shipped.prNumber ?? item.id), '-', shipped.prUrl)
  // Follow-ups wait for the owner's /autopilot:ready; tell the owner they exist.
  const followUps = (shipped.followUpsCreated ?? []).map((f) => String(f).replace(/^#/, '')).filter((f) => /^0-\d+$/.test(f))
  for (const f of followUps) await notify('follow-up-proposed', f)

  return {
    outcome: 'SHIPPED', item: item.itemId, pr: shipped.prUrl, mode: needsDecision ? 'needs-decision' : SHADOW ? 'shadow' : riskHigh ? 'risk-high' : 'auto-merge',
    rounds: record.rounds.length, agentCalls: calls, nonBlocking: record.nonBlocking.length,
    picked: record.source, followUps: followUps.map((f) => `#${f}`), scope: record.scope,
    ...(cleanedUp ? { cleanup: cleanedUp } : {}),
  }
}

try {
  return await main()
} catch (e) {
  return await failSafe(e)
}
