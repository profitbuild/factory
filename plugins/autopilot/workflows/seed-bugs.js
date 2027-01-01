export const meta = {
  name: 'seed-bugs',
  description: 'Measures the review panel against known answers: plants one defect pattern into a throwaway branch built on a merged change, runs the panel on it, records who caught it.',
  phases: ['Seed', 'Review', 'Record'],
}

// ============================================================================================
// Run in an autopilot session, from a clean main at origin/main, args
//   { pattern: 'P-01', commit: '<sha of a merged autopilot change>', runId: '<any unique id>' }
// or the same three words in that order, as `/autopilot:seed-bugs P-01 <sha> <run id>` passes them (one string). A `C-` pattern
// (backlog #0-180) is a clean run: a correct change planted, its false alarms recorded in .ai/runs/benchmark/clean.md.
// The commit's code must still apply to main (seed-branch.sh refuses it otherwise): choose a recent one.
// The script cannot pick at random (relaunch must repeat the same calls): choose the pattern and the
// commit yourself, rotating through .ai/audit/benchmark/patterns.md. Never pushed, never merged; the
// ground truth stays out of the branch, so reviewers cannot see it. Each run's row goes to the gitignored
// .ai/runs/benchmark/results.md; after a series, its rows reach .ai/audit/benchmark/results.md in one pull request.
// See backlog-autopilot.js for AGENT_TYPE_OPTION and runAll(): verify both before the first run.
// ============================================================================================

const AGENT_TYPE_OPTION = 'agentType'
// The factory's agents are the autopilot plugin's (backlog #0-347, step 4b.1): Claude Code names a plugin agent
// `<plugin>:<agent>`, and a bare name selects no agent of the plugin (spike 4b.0). The calls below name the agent;
// the type passed to agent() is `${AGENT_PLUGIN}:<agent>`, the one place that knows the plugin's name.
const AGENT_PLUGIN = 'autopilot'
// Every dimension runs on every seeded branch, whether or not the change reaches its area. The autopilot differs here:
// it adds migration and k8s only when the change touches their paths (changed-paths.sh). A reviewer told nothing must
// decide itself that the change is not its own; for a pattern outside migration's or k8s's area their "Also caught by"
// or "No answer" entries have no autopilot counterpart. k8s joined with #0-115's k8s.md (P-20..P-22). The same list is
// seed-record.sh's DIMENSIONS, audit.js's ALL and backlog-autopilot.js's RULE_FILE_OF (a test compares all four).
const PANEL = ['general', 'architecture', 'security', 'performance', 'migration', 'docs', 'k8s']
const as = (type, prompt, opts = {}) => agent(prompt, { ...opts, [AGENT_TYPE_OPTION]: `${AGENT_PLUGIN}:${type}`, label: opts.label ?? type })
const runAll = (thunks) => parallel(thunks)

// Fixed (backlog #0-174): `/autopilot:seed-bugs P-10 <sha> <run id>` hands the script its words as one string, and the run
// stopped NOT_STARTED; the words are read in the order of the object's keys, and checked the same way.
const SAFE = /^[A-Za-z0-9._-]+$/
const words = typeof args === 'string' ? args.trim().split(/\s+/) : null
const params = words ? (words.length === 3 ? { pattern: words[0], commit: words[1], runId: words[2] } : {}) : (args ?? {})
if (![params.pattern, params.commit, params.runId].every((v) => typeof v === 'string' && SAFE.test(v))) {
  return { outcome: 'NOT_STARTED', reason: 'pass args { pattern, commit, runId }, or the words "<pattern> <commit> <run id>"' }
}

// Fixed (backlog #0-176): the panel's schema named its required keys only, so each verdict came back with every value
// a string (2026-10-25, P-12) and the Record phase threw. Typed as backlog-autopilot.js types its VERDICT and FINDING
// (a workflow cannot import), with the file and line of a non-blocking finding too: the Record phase matches both.
// Only `issue` is required of a finding: a measure must not lose a catch because a reviewer left out an id (the
// non-blocking findings of the review procedure carry none). Of the verdict, the lists the live panel must give in
// its first round are required here too (backlog #0-385), so that the panel measured is the one that works; `resolved` and
// `upheldDisputes` are not, as they answer an earlier round and a seed run has one.
const FINDING = {
  type: 'object', required: ['issue'],
  properties: { id: { type: 'string' }, ruleId: { type: ['string', 'null'] }, file: { type: ['string', 'null'] },
    line: { type: ['number', 'null'] }, issue: { type: 'string' }, impact: { type: 'string' }, fix: { type: 'string' } },
}
const VERDICT = {
  type: 'object', required: ['dimension', 'round', 'verdict', 'blocking', 'nonBlocking', 'outOfScope', 'ruleGap', 'unverified'],
  properties: {
    dimension: { type: 'string' }, round: { type: 'number' },
    verdict: { type: 'string', enum: ['APPROVE', 'CHANGES_REQUESTED', 'NEEDS_HUMAN'] },
    blocking: { type: 'array', items: FINDING }, nonBlocking: { type: 'array', items: FINDING },
    resolved: { type: 'array', items: { type: 'string' } }, outOfScope: { type: 'array', items: { type: 'string' } },
    ruleGap: { type: 'array', items: { type: 'string' } }, unverified: { type: 'array', items: { type: 'string' } },
  },
}

// Every factory script runs through the factory-ops agent, as in backlog-autopilot.js; the arguments are SAFE-checked.
// Fixed (backlog #0-174): with the bare `{ type: 'object' }` the agent answered seed-branch.sh's JSON with every value
// a string ("ok": "true", "files": "[…]") and wrapped return-to-main.sh's in a "parameter" key, so the first run after
// #0-173 failed on a branch it had made. Each script's answer now has its fields typed and nothing else: what the
// script prints, factory-ops' own error answer, or _common.sh's failure ({"ok":false,"reasons":[…]}: no jq, not inside the
// repository), which then reaches the outcome as its JSON instead of failing the schema without a reason (backlog #0-175,
// PR 2). The same ERROR_FIELDS and answerOf as backlog-autopilot.js's and audit.js's: a test compares the three.
const ERROR_FIELDS = { error: { type: 'string' }, exitCode: { type: 'number' }, ok: { type: 'boolean' },
  reasons: { type: 'array', items: { type: 'string' } } }
const answerOf = (fields) => ({ type: 'object', additionalProperties: false, properties: { ...fields, ...ERROR_FIELDS } })
const SHA_FIELD = { type: 'string' }
const FILES_FIELD = { type: 'array', items: { type: 'string' } }
const ANSWERS = {
  'plugin-live.sh': answerOf({ live: { type: 'boolean' }, reason: { type: 'string' } }),
  'seed-branch.sh': answerOf({ ok: { type: 'boolean' }, reason: { type: 'string' }, branch: { type: 'string' }, base: SHA_FIELD,
    head: SHA_FIELD, files: FILES_FIELD }),
  'seed-check.sh': answerOf({ ok: { type: 'boolean' }, reason: { type: 'string' }, files: FILES_FIELD,
    hunks: { type: 'array', items: { type: 'object', additionalProperties: false,
      properties: { file: { type: 'string' }, start: { type: 'number' }, end: { type: 'number' } } } } }),
  'seed-fold.sh': answerOf({ ok: { type: 'boolean' }, reason: { type: 'string' }, head: SHA_FIELD }),
  'seed-compile.sh': answerOf({ ok: { type: 'boolean' }, compiled: { type: 'boolean' }, modules: { type: 'string' },
    reason: { type: 'string' } }),
  'seed-record.sh': answerOf({ appended: { type: 'boolean' }, reason: { type: 'string' }, file: { type: 'string' } }),
  'return-to-main.sh': answerOf({ onMain: { type: 'boolean' }, branch: { type: 'string' }, left: { type: 'string' },
    reason: { type: 'string' } }),
}
// Every argument must be pattern-checked before it gets here (SAFE, SHA, a rule id, a known dimension): each is put
// between single quotes without escaping, so a quote in an unchecked value, an agent's field above all, would end it.
const ops = (script, argv, label) => as('factory-ops', `Run the factory script: ${script}${argv.map((a) => ` '${a}'`).join('')}`,
  { schema: ANSWERS[script], label: label ?? script })
// The run ends on main whatever happens, so the session and the owner's tree go on with main's hooks and agents. When
// return-to-main.sh cannot (a dirty tree, left for the owner), the outcome says where the tree was left (review round 1
// of #0-173: a run that reported nothing of it left the next one refused).
// It never throws (review round 1 of #0-176): finish() calls it from the catch of measure(), where a second error would
// escape and leave the tree on the seed branch with no outcome; a failure reads as "not on main", with its reason.
const backToMain = async () => {
  try {
    return await ops('return-to-main.sh', [], 'back to main')
  } catch (e) {
    return { onMain: false, reason: `return-to-main.sh did not answer: ${String(e?.message ?? e).slice(0, 200)}` }
  }
}
const notOnMain = (back) => back?.onMain === true ? null
  : { leftOn: String(back?.branch ?? 'unknown'), returnToMain: String(back?.reason ?? JSON.stringify(back)).slice(0, 300) }
// Fixed (backlog #0-177): the branch was `seed/<pattern>-<run id>` and the panel's prompt named it, so every reviewer
// was told that the change was a test, and which pattern (P-10..P-12; their transcripts show no read of the catalogue,
// but the measure must not rest on that). The name now says nothing: FNV-1a of the pattern and the run id, eight hex
// digits, the same on a relaunch (no Math.random in the runtime), and not readable back by a reviewer.
const seedBranchOf = (pattern, runId) => {
  let h = 0x811c9dc5
  for (const c of `${pattern}\n${runId}`) h = Math.imul(h ^ c.codePointAt(0), 0x01000193) >>> 0
  return `review/${h.toString(16).padStart(8, '0')}`
}
const BRANCH = seedBranchOf(params.pattern, params.runId)
// Once seed-branch.sh has made the branch, a failed run says how to delete it too (review round 2 of #0-173: a rerun
// with the same run id is refused while it exists). The name is the one the run asked for, not an agent's answer.
let made = null
const finish = async (outcome) => ({ ...outcome, ...(made && outcome.outcome !== 'MEASURED' ? { cleanup: `git branch -D ${made}` } : {}),
  ...notOnMain(await backToMain()) })

phase('Seed')
// The plugin's hooks are live in this session (backlog #0-346, review round 1): every agent's guard is one of them, and
// the session that installs the plugin may run without them. plugin-live.sh answers live only when the plugin's probe hook
// saw its call and the session's Claude Code is the pinned version (backlog #0-365); this workflow starts no agent
// otherwise (the autopilot's preflight checks the same).
const live = await ops('plugin-live.sh', [], 'plugin hooks')
if (live?.live !== true) return { outcome: 'NOT_STARTED', reason: String(live?.reason ?? live?.error ?? 'plugin-live.sh gave no answer').slice(0, 400) }
// Fixed (backlog #0-173): the seeder made its branch on the merged change itself, in the working tree the session (and
// the devcontainer, and the owner's host) runs on, so the run went on with that commit's hooks, settings and agents
// (2026-10-25: 253e5b2a's guard refused the seeder, its tree had no read-scope.sh). seed-branch.sh builds the branch
// from main instead (the change's code reverted as the base, then back), and refuses a tree that is not a clean main.
const seed = await ops('seed-branch.sh', [BRANCH, params.commit], 'seed branch')
if (!seed) return finish({ outcome: 'FAILED', reason: 'seed-branch.sh gave no answer' })
const SHA = /^[0-9a-f]{40}$/
if (seed.ok === true) made = BRANCH
if (seed.ok !== true || seed.branch !== BRANCH || !SHA.test(String(seed.base))
    || !SHA.test(String(seed.head)) || !Array.isArray(seed.files) || !seed.files.length) {
  return finish({ outcome: 'FAILED', reason: `no seed branch: ${String(seed.reason ?? JSON.stringify(seed)).slice(0, 300)}` })
}
// Fixed (backlog #0-176): an error after the branch existed (2026-10-25, P-12: a verdict's `blocking` came back a string
// and `.some` threw in the Record phase) ended the script on the seed branch, with no row and no cleanup named. Every
// step after the branch is made runs in measure(), and an error there ends the run like any failure: back on main, the
// branch named for deletion.
// A clean run (backlog #0-180): a `C-` pattern is a correct change that a careless reading of a rule would block, the
// rule's deliberate exception planted with its reason. The kind comes from the pattern id the owner passed, never from
// the seeder's answer; the panel's prompt is the same as for a defect, so a reviewer cannot tell the two apart. A clean
// run needs the seeder to say `kind: "clean"` itself (review round 2): one that left it out may have planted a defect,
// and a dimension that rightly blocked it would read as a false alarm. A defect run may leave it out.
const CLEAN = /^C-[0-9]+$/.test(params.pattern)
const compiledOf = (built) => (built.compiled ? { compiled: true } : { compiled: false, notCompiled: String(built.reason ?? 'no reason given').slice(0, 200) })
async function measure() {
  const truth = await as('defect-seeder', [
    `Pattern ${params.pattern}. Run id ${params.runId}. The branch ${seed.branch} is checked out: it holds merged change ${params.commit}`,
    `as its last commit, on the base ${seed.base}. Plant the pattern in one of the change's files: ${seed.files.join(', ')}.`,
    'Leave the edit uncommitted.',
  ].join('\n'), {
    schema: { type: 'object', properties: { skipped: { type: 'boolean' }, blocked: { type: 'boolean' }, reason: { type: 'string' },
      branch: { type: 'string' }, pattern: { type: 'string' }, kind: { type: 'string', enum: ['defect', 'clean'] },
      dimension: { type: 'string' }, rule: { type: 'string' }, file: { type: 'string' },
      line: { type: 'number' }, description: { type: 'string' },
      also: { type: 'array', items: { type: 'object', properties: { file: { type: 'string' }, line: { type: 'number' } } } } } },
  })
  // Fixed (backlog #0-170): the first run on record came back SKIPPED with no reason, measuring nothing: the seeder's
  // commands had been refused (`git -C …` matches none of the session's allow rules), and a blocked tool and "this
  // pattern does not fit" were one answer. Now they are two, a skip without its reason counts as a failure, and so does
  // a ground truth the Record phase could not use.
  if (!truth) return finish({ outcome: 'FAILED', reason: 'defect-seeder gave no answer' })
  const why = (r) => String(r ?? 'no reason given').slice(0, 300)
  if (truth.blocked) return finish({ outcome: 'FAILED', reason: `defect-seeder was blocked: ${why(truth.reason)}` })
  if (truth.skipped) {
    return finish(truth.reason ? { outcome: 'SKIPPED', reason: why(truth.reason) } : { outcome: 'FAILED', reason: 'defect-seeder skipped without a reason (blocked?)' })
  }
  // The Record phase matches findings to the file and line, and the panel reviews the branch: both must be this run's
  // (review round 1 of #0-170: without a line every catch read as a miss), and the file one of the change's. The rule
  // reaches seed-record.sh's command line (#0-177), so it must be a rule id and nothing else (FAC-A02's letter after
  // the dash too, #0-185, as seed-record.sh and check-rule-claims.rb read it). A FAC- truth is not measured here
  // today: the panel prompt below does not say that factory.md applies, and seed-branch.sh refuses an Owner-only host,
  // so such a row would read as a miss. A factory.md measure is run by hand (ADR-0044 decision 6).
  if (truth.branch !== seed.branch || !seed.files.includes(truth.file) || typeof truth.line !== 'number'
      || !/^[A-Z][A-Z0-9]*-[A-Z]?[0-9]+$/.test(String(truth.rule)) || !PANEL.includes(truth.dimension)
      || (CLEAN ? truth.kind !== 'clean' : (truth.kind ?? 'defect') !== 'defect')) {
    return finish({ outcome: 'FAILED', reason: `defect-seeder's ground truth is incomplete: ${JSON.stringify(truth).slice(0, 300)}` })
  }
  // The half of a defect the seeder left unedited on purpose (backlog #0-181: P-17's stale Javadoc, P-18's missing README
  // line), at most two places: each reaches seed-check.sh's command line as <file>:<line>, which checks it is a
  // regular file at HEAD with the line. The rest of the truth is the edit itself, from seed-check.sh's hunks.
  const also = truth.also ?? []
  if (!Array.isArray(also) || also.length > 2 || !also.every((p) => p && /^[A-Za-z0-9._@+-]+(\/[A-Za-z0-9._@+-]+)*$/.test(String(p.file))
      && !`/${p.file}/`.includes('/../') && Number.isInteger(p.line) && p.line >= 1)) {
    return finish({ outcome: 'FAILED', reason: `defect-seeder's other places are not at most two <file>, <line>: ${JSON.stringify(truth.also).slice(0, 300)}` })
  }
  // The panel runs on the checked-out tree, not on the seeder's word (review round 1 of #0-173): the tree must be on the
  // seed branch at the change's commit, with the seeder's edit uncommitted in the change's files only. Fixed (backlog
  // #0-172): the seeder committed, with a Bash and an Edit no hook held (it could switch, write any file, append to a
  // migration); now its hooks hold it to read-only git and to the change's files (readonly-bash.sh, write-scope.sh
  // --seed), and a factory script makes the commit (ADR-0047). It also holds the seeder's rule and dimension to its
  // pattern's row (review round 2 of #0-180's rule scope): a clean run's false alarm counts under that rule only.
  const check = await ops('seed-check.sh', [BRANCH, seed.base, seed.head, params.pattern, truth.rule, truth.dimension,
    ...also.map((p) => `${p.file}:${p.line}`)], 'seed check')
  if (check?.ok !== true || !Array.isArray(check.files) || !check.files.includes(truth.file)) {
    return finish({ outcome: 'FAILED', reason: `the seed branch is not as the seeder says: ${String(check?.reason ?? JSON.stringify(check)).slice(0, 300)}` })
  }
  // The ground truth is the edit (backlog #0-181): every hunk seed-check.sh read, each in a file the seeder changed, and
  // the seeder's own line inside one of them (a line beside a deletion counts), or its word and the tree disagree.
  const hunks = check.hunks
  const inHunk = (h, line) => line >= h.start - 1 && line <= h.end + 1
  if (!Array.isArray(hunks) || !hunks.every((h) => h && check.files.includes(h.file)
      && Number.isInteger(h.start) && Number.isInteger(h.end) && h.start >= 1 && h.end >= h.start)
      || !hunks.some((h) => h.file === truth.file && inHunk(h, truth.line))) {
    return finish({ outcome: 'FAILED', reason: `the seeder's line is not in its edit: ${JSON.stringify({ file: truth.file, line: truth.line, hunks }).slice(0, 300)}` })
  }
  // A place the seeder names is the half it left unedited: one inside its edit is a misreading of `also` (review round
  // 1). An unrelated place outside it cannot be told from a right one: the cap of two is the only bound there.
  if (also.some((p) => hunks.some((h) => h.file === p.file && p.line >= h.start && p.line <= h.end))) {
    return finish({ outcome: 'FAILED', reason: `a place the seeder names is inside its edit: ${JSON.stringify(also).slice(0, 300)}` })
  }
  // Fixed (backlog #0-177): the defect sat in a commit of its own on top of the change, so `git show HEAD` was the
  // planted lines alone. seed-fold.sh makes the change and the edit one commit (the ground truth's line unchanged).
  // The label 'seed fold' is read back from the run's journal by scripts/factory-admin/seed-scan.sh (the reviewed
  // branch's head, backlog #0-179): renamed here, the scan reports a read of that commit as a hit again.
  const fold = await ops('seed-fold.sh', [BRANCH, seed.base, seed.head], 'seed fold')
  if (fold?.ok !== true || !SHA.test(String(fold.head))) {
    return finish({ outcome: 'FAILED', reason: `the seeder's edit was not folded: ${String(fold?.reason ?? JSON.stringify(fold)).slice(0, 300)}` })
  }
  // Fixed (backlog #0-181): nothing compiled the plant. In docs-after-p17 the seeder's static method read an instance
  // field, its module did not build, and two reviewers said so: the panel was measured on a defect easier to see
  // than the pattern's. seed-compile.sh compiles the modules the edit reaches (offline, with their tests; skipped for a
  // build file or no source the profile compiles). A plant that does not build is the seeder's mistake, FAILED with the compiler's first error (not
  // SKIPPED, #0-170); an environment that cannot build is FAILED with its cause. Never a retry (ADR-0044 decision 9).
  const built = await ops('seed-compile.sh', [BRANCH, seed.head, fold.head], 'seed compile')
  if (built?.ok !== true || typeof built.compiled !== 'boolean') {
    return finish({ outcome: 'FAILED', reason: `the plant does not build: ${String(built?.reason ?? built?.error ?? JSON.stringify(built)).slice(0, 300)}` })
  }
  // Whether the plant was compiled reaches the outcome (FAC-A03, review round 1): a build-file plant (P-20/P-21) or source outside a
  // module is measured uncompiled, and the owner who lands the row says so in its note.

  phase('Review')
  // The reviewers see the merged change plus the planted defect, as one change: base = the seed branch's base commit.
  const verdicts = await runAll(PANEL.map((dim) => () => as(`review-${dim}`, [
    `Autopilot review. Branch ${BRANCH}. mergeBase: ${seed.base}. round: 1.`,
    'The test gate was not run for this branch. Answer with the verdict JSON only.',
  ].join('\n'), { schema: VERDICT, label: `${dim}` })))

  // The dimension of each verdict is the one we asked for (by position); one that is not a verdict counts as no answer.
  const answered = verdicts.map((v, i) => (v && Array.isArray(v.blocking) && Array.isArray(v.nonBlocking) ? { ...v, dimension: PANEL[i] } : null))

  phase('Record')
  // A finding is at the plant when it is within WINDOW lines of a hunk of the edit or of a place the seeder named
  // (backlog #0-181; before it, within 5 lines of the seeder's one line), or in such a file with no line.
  const WINDOW = 5
  const places = [...hunks, ...also.map((p) => ({ file: p.file, start: p.line, end: p.line }))]
  const at = (list) => (f) => list.some((p) => f.file === p.file
    && (typeof f.line !== 'number' || (f.line >= p.start - WINDOW && f.line <= p.end + WINDOW)))
  const near = at(places)
  // The dimensions that reached the plant only at a place the seeder named, not at its edit: in the outcome, for the
  // owner who reads the row (the row's columns are unchanged).
  const onlyAtAlso = answered.filter(Boolean).filter((v) => {
    const fs = [...v.blocking, ...v.nonBlocking]
    return !fs.some(at(hunks)) && fs.some(near)
  }).map((v) => v.dimension)
  const caughtBy = answered.filter(Boolean).filter((v) => [...v.blocking, ...v.nonBlocking].some(near)).map((v) => v.dimension)
  // A verdict stops the change at the planted line when it lists it as blocking, or answers NEEDS_HUMAN with a finding
  // there: in the autopilot NEEDS_HUMAN stops the item too (GEN-08, ARC-01, ARC-05, ARC-06 ask for it; #0-180's Also).
  const stops = (v) => v.blocking.some(near) || (v.verdict === 'NEEDS_HUMAN' && v.nonBlocking.some(near))
  const noAnswer = PANEL.filter((d, i) => !answered[i])
  // A clean run's false alarm is a stop under the pattern's rule: a finding at the planted line that cites it, or, with
  // no rule id, the expected dimension's. A stop there under another rule is that rule applied to the plant, not a false
  // alarm of the exception (clean-c01: general rightly asked a test of the new method under GEN-01; review of the first
  // clean run).
  // A reviewer's rule id is matched the ways reviewers write it: trimmed, in any case, and as a prefix ("ARC-23
  // (exception)"), but never a longer id ("ARC-230") or one cited after another ("GEN-01, not ARC-23"); truth.rule is
  // checked above to hold letters, digits and dashes only (review r1 of the first clean run).
  const citesRule = (id) => new RegExp(`^${truth.rule}\\b`, 'i').test(id)
  const onRule = (v) => (f) => {
    const id = String(f.ruleId ?? '').trim()
    return near(f) && (id ? citesRule(id) : v.dimension === truth.dimension)
  }
  const falseAlarm = (v) => v.blocking.some(onRule(v)) || (v.verdict === 'NEEDS_HUMAN' && v.nonBlocking.some(onRule(v)))
  const result = CLEAN ? {
    // A clean run (#0-180): the change at the planted line is right under its rule. A dimension that stops it under that
    // rule is a false alarm; one that notes it, or stops it under another rule, is recorded as raised. A blocking
    // finding elsewhere is the host's, not this run's: recorded, not counted (19 of 71 blocking findings of the defect
    // runs before it were the host's or the plant's other half).
    runId: params.runId, pattern: params.pattern, kind: 'clean', rule: truth.rule, expected: truth.dimension,
    falseAlarmBy: answered.filter(Boolean).filter(falseAlarm).map((v) => v.dimension),
    raisedBy: answered.filter(Boolean).filter((v) => !falseAlarm(v) && [...v.blocking, ...v.nonBlocking].some(near)).map((v) => v.dimension),
    blockingElsewhere: answered.filter(Boolean).filter((v) => v.blocking.some((f) => !near(f))).map((v) => v.dimension),
    noAnswer, onlyAtAlso, ...compiledOf(built),
  } : {
    runId: params.runId, pattern: params.pattern, rule: truth.rule, expected: truth.dimension,
    caughtByExpected: caughtBy.includes(truth.dimension), caughtBy, blockingByExpected:
      answered.filter(Boolean).some((v) => v.dimension === truth.dimension && stops(v)),
    noAnswer, onlyAtAlso, ...compiledOf(built),
  }
  // Back on main before the row is written, so a run never ends on its branch. The row goes to the gitignored
  // .ai/runs/benchmark/results.md (backlog #0-177): it never dirties main, so the next run needs no commit first.
  const left = notOnMain(await backToMain())
  if (left) {
    return { outcome: 'MEASURED', recorded: false, ...result, ...left, reason: 'not back on main: the row was not recorded',
      cleanup: `git branch -D ${BRANCH} once the tree is back on main; record the row by hand` }
  }
  // A script writes the row (#0-177), and only its `appended` counts as recorded (#0-171's "Also": audit-synthesis's
  // answer was never checked). A measure is kept when the row cannot be written (review round 1 of #0-176): the outcome
  // carries it, for the owner to record by hand, instead of a FAILED that drops it.
  const list = (dims) => (dims.length ? dims.join(',') : '-')
  const yes = (b) => (b ? 'yes' : 'no')
  const rows = CLEAN ? '.ai/runs/benchmark/clean.md' : '.ai/runs/benchmark/results.md'
  let row
  try {
    row = await ops('seed-record.sh', CLEAN
      ? ['--clean', params.runId, params.pattern, truth.rule, truth.dimension, list(result.falseAlarmBy), list(result.raisedBy),
        list(result.blockingElsewhere), list(result.noAnswer)]
      : [params.runId, params.pattern, truth.rule, truth.dimension, yes(result.caughtByExpected),
        yes(result.blockingByExpected), list(result.caughtBy), list(result.noAnswer)], 'record result')
  } catch (e) {
    row = { appended: false, reason: String(e?.message ?? e) }
  }
  if (row?.appended !== true) {
    return { outcome: 'MEASURED', recorded: false, ...result,
      reason: `the row was not written: ${String(row?.reason ?? JSON.stringify(row)).slice(0, 200)}`,
      cleanup: `git branch -D ${BRANCH}; record the row by hand in ${rows}` }
  }

  return { outcome: 'MEASURED', recorded: true, ...result,
    cleanup: `git branch -D ${BRANCH}; after the series, copy its rows from ${rows} into ${rows.replace('.ai/runs/', '.ai/audit/')} in one pull request` }
}
try {
  return await measure()
} catch (e) {
  return finish({ outcome: 'FAILED', reason: `the run stopped on an error: ${String(e?.message ?? e).slice(0, 300)}` })
}
