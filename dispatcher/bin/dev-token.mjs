#!/usr/bin/env node
/**
 * Mints an app's hour token on the owner's Mac and writes it where that app's devcontainer reads it. `--app` names the
 * app, one of APPS below:
 * - `factory-dev`, the default: `profitbuild-factory-dev`, for the sessions that write this repository's code
 *   (incident-platform backlog #0-269, ADR-0060 D5 as amended);
 * - `autopilot`: `profitbuild-autopilot`, for the autopilot's runs on the product, in place of a bot account's classic
 *   PAT (incident-platform backlog #0-330, ADR-0034 as amended).
 * Run on the host, from the owner's clone on `main`, never inside a container: the key stays on the host, and neither
 * container mounts it or this file (the factory's has a workspace volume of its own, the product's mounts the product's
 * clone). That is no boundary for the product's container: it holds the host's Docker, and whoever holds that mounts
 * any directory Docker Desktop shares (incident-platform backlog #0-116). So share neither the keys' directories nor
 * the clone this runs from.
 *
 *   node dispatcher/bin/dev-token.mjs [--app <name>]            one token, then exit
 *   node dispatcher/bin/dev-token.mjs [--app <name>] --watch    a new token 10 minutes before the last one expires;
 *                                                Ctrl-C, SIGTERM or SIGHUP (the terminal closed) waits for a token
 *                                                being minted, then revokes the current one and deletes the file
 *
 * Before writing a token it checks what GitHub says, and refuses otherwise, with the checks builder-app's token passes
 * (src/github/checked-token.mjs and url-policy.mjs, incident-platform backlog #0-273), given the named app's values:
 * - the key is a regular file of this process's user (not a symlink, not a FIFO), readable by its owner only;
 * - the installation on the app's repository is its `installationId`, of the app `appId`, and holds exactly its
 *   `permissions`;
 * - the token reaches exactly one repository, that one (the installation's scope, proven on every token
 *   rather than once by eye: a token is not narrowed to the repository for that reason, since a narrowed one would
 *   always list one);
 * - the token's permissions are the same. A permission short is refused as one too many is: without Issues read GitHub
 *   answers a list of issues with none and no error, and the autopilot would start past an open stop (#0-330).
 * The token goes to `<out>/token` (directory 700, file 600, written to a temporary file and renamed, so a reader never
 * sees half of one), never to argv, the environment, stdout or stderr. `<out>` must not hold the key, symlinks
 * resolved: it is mounted into the container. `--api` is GitHub's API, https://api.github.com, its default, or a test's
 * http:// origin on a loopback address, and no other host, HTTPS or not (url-policy.mjs, incident-platform #0-276):
 * the app's JWT goes to it.
 *
 * In `--watch`, a refusal (one of the checks above) revokes the last token and deletes the file, so the container is
 * left with none rather than with one GitHub's answers no longer back; a failure to reach GitHub keeps the last token,
 * still valid, and tries again. `--retry-seconds` (default 60) is the wait before another try, the shortest wait before a
 * refresh and the longest between two looks at the clock; the tests shorten it. A Mac that slept past the expiry leaves
 * the file with a dead token until the first look after it wakes.
 */
import { realpathSync } from 'node:fs';
import { chmod, mkdir, realpath, rename, rm, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, relative, resolve, isAbsolute } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

import {
  GITHUB_API, createAppJwt, createInstallationToken, findRepositoryInstallation, listInstallationRepositories,
  revokeInstallationToken,
} from '../src/github/app-token.mjs';
import autopilotPermissions from '../src/github/autopilot-permissions.json' with { type: 'json' };
import {
  RefusedError, checkApiUrl, checkInstallation, checkTokenPermissions, checkTokenRepositories, readAppKey,
} from '../src/github/checked-token.mjs';

/** The app `profitbuild-factory-dev` (an id, not a secret). */
const APP_ID = 5822112;
/**
 * The app's installation on profitbuild/factory (an id, not a secret; read from GET /orgs/profitbuild/installations on
 * 2026-11-20). Should the app be installed again, its installation gets another id, and every token is refused until
 * this constant (or --installation-id) names the new one: fail-closed, on purpose.
 */
const INSTALLATION_ID = 183439507;
/** What the app holds, and the only thing its token may hold (ADR-0060 D5 as amended). */
export const EXPECTED_PERMISSIONS = Object.freeze({ contents: 'write', metadata: 'read', pull_requests: 'write' });
/**
 * The apps this script mints for, by the name `--app` takes. `name` is the app's slug, and of its directories on the
 * host: the key's (~/.config/<name>/app.pem) and the token's (~/.local/state/<name>/). An installation id is refused
 * once the app is installed again, as INSTALLATION_ID says. The autopilot's permissions are a file, as builder-app's
 * are, so that incident-platform can hold them equal to its apps/profitbuild-autopilot.json (#0-330 AC6).
 */
export const APPS = Object.freeze({
  'factory-dev': Object.freeze({
    name: 'profitbuild-factory-dev', appId: APP_ID, installationId: INSTALLATION_ID, owner: 'profitbuild', repo: 'factory',
    permissions: EXPECTED_PERMISSIONS,
  }),
  autopilot: Object.freeze({
    name: 'profitbuild-autopilot', appId: 6197411, installationId: 192440965, owner: 'profitbuild',
    repo: 'incident-platform', permissions: Object.freeze({ ...autopilotPermissions }),
  }),
});

const REFRESH_BEFORE_EXPIRY_MS = 10 * 60 * 1000;
const DEFAULT_RETRY_SECONDS = 60;

const log = (message) => process.stderr.write(`dev-token: ${message}\n`);
// A terminal that hung up (SIGHUP) makes a write to stderr fail; unhandled, that error would end the process before
// the token is revoked (review round 4). The message is lost, the revoke is not.
process.stderr.on('error', () => {});

/** When the next token is minted: 10 minutes before `expiresAt`, and never sooner than `floorMs` from now. */
export function refreshDelayMs(expiresAt, now = Date.now(), floorMs = DEFAULT_RETRY_SECONDS * 1000) {
  return Math.max(new Date(expiresAt).getTime() - REFRESH_BEFORE_EXPIRY_MS - now, floorMs);
}

/** The real path of `path`, or of its nearest existing ancestor with the rest appended (a directory not made yet). */
async function realPathOf(path) {
  try {
    return await realpath(path);
  } catch (error) {
    if (error.code !== 'ENOENT' || dirname(path) === path) {
      throw error;
    }
    return join(await realPathOf(dirname(path)), relative(dirname(path), path));
  }
}

/** The option `name` of `values`, as a positive integer; throws otherwise. */
function positiveInteger(values, name) {
  const value = Number(values[name]);
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error(`--${name} must be a positive integer, not ${values[name]}`);
  }
  return value;
}

/** The options of a run: the app's values of APPS, each but its permissions replaced by the option that names it. */
export async function options(argv) {
  const { values: given } = parseArgs({
    args: argv,
    options: {
      watch: { type: 'boolean', default: false },
      app: { type: 'string', default: 'factory-dev' },
      'app-id': { type: 'string' },
      'installation-id': { type: 'string' },
      owner: { type: 'string' },
      repo: { type: 'string' },
      key: { type: 'string' },
      out: { type: 'string' },
      api: { type: 'string', default: GITHUB_API },
      'retry-seconds': { type: 'string', default: String(DEFAULT_RETRY_SECONDS) },
    },
    strict: true,
    allowPositionals: false,
  });
  if (!Object.hasOwn(APPS, given.app)) {
    throw new Error(`--app must be one of ${Object.keys(APPS).join(', ')}, not ${given.app}`);
  }
  const app = APPS[given.app];
  const values = {
    'app-id': String(app.appId),
    'installation-id': String(app.installationId),
    owner: app.owner,
    repo: app.repo,
    key: join(homedir(), '.config', app.name, 'app.pem'),
    out: join(homedir(), '.local', 'state', app.name),
    ...given,
  };
  const appId = positiveInteger(values, 'app-id');
  const installationId = positiveInteger(values, 'installation-id');
  const retrySeconds = Number(values['retry-seconds']);
  if (!(retrySeconds > 0)) {
    throw new Error(`--retry-seconds must be a positive number, not ${values['retry-seconds']}`);
  }
  checkApiUrl(values.api, '--api');
  // The key is read at the path given, not at its real path: readAppKey's lstat must see a symlink to refuse it. The
  // real path serves only the check that <out> does not hold the key.
  const key = resolve(values.key);
  const keyReal = await realPathOf(key);
  const out = await realPathOf(resolve(values.out));
  const fromOut = relative(out, dirname(keyReal));
  if (fromOut === '' || (!fromOut.startsWith('..') && !isAbsolute(fromOut))) {
    throw new Error(`--out ${out} holds the key ${keyReal}, and it is mounted into the container: `
      + 'choose another directory');
  }
  // No uid, from an option or the environment: readAppKey then requires the key to be this process's user's own.
  return { ...values, appId, installationId, permissions: app.permissions, key, out, retryMs: retrySeconds * 1000 };
}

async function writeToken(out, token) {
  await mkdir(out, { recursive: true, mode: 0o700 });
  await chmod(out, 0o700);
  const temporary = join(out, `.token.${process.pid}.tmp`);
  await writeFile(temporary, token, { mode: 0o600, flag: 'wx' });
  await rename(temporary, join(out, 'token'));
}

/**
 * One token: checked against GitHub's answers as the header says, then written. Returns it for the watch loop.
 *
 * The checks are checked-token.mjs's, called one by one rather than through mintCheckedToken, which narrows its token
 * to the repository: this one is not narrowed, on purpose (the header says why). `opts.uid`, the key's owner required,
 * is set by no option of the command line and by no environment variable, only by a test calling mint; unset, it is
 * this process's user.
 */
export async function mint(opts, fetchImpl) {
  const repository = `${opts.owner}/${opts.repo}`;
  const privateKey = await readAppKey(opts.key, { uid: opts.uid });
  const jwt = createAppJwt({ appId: opts.appId, privateKey });
  const installation = await findRepositoryInstallation({
    baseUrl: opts.api, jwt, owner: opts.owner, repo: opts.repo, fetchImpl,
  });
  checkInstallation(installation, {
    appId: opts.appId, installationId: opts.installationId, installationIdFrom: 'INSTALLATION_ID / --installation-id',
    permissions: opts.permissions, repository,
  });
  const answer = await createInstallationToken({
    baseUrl: opts.api, jwt, installationId: opts.installationId, permissions: { ...opts.permissions }, fetchImpl,
  });
  const { token } = answer;
  try {
    const repositories = await listInstallationRepositories({ baseUrl: opts.api, token, fetchImpl });
    try {
      checkTokenRepositories(repositories, repository);
    } catch (error) {
      // The token is not narrowed, so a second repository means the app is installed on it: say so to the owner.
      throw new RefusedError(`${error.message}: the app is installed on more than this repository; no token written`);
    }
    checkTokenPermissions(answer.permissions, opts.permissions);
    await writeToken(opts.out, token);
  } catch (error) {
    await revokeQuietly(opts, token, fetchImpl);
    throw error;
  }
  log(`a token for ${opts.owner}/${opts.repo} in ${join(opts.out, 'token')}, expires ${answer.expires_at}`);
  return { token, expiresAt: answer.expires_at };
}

/** Revokes a token; a failure is logged, not thrown (it expires within the hour anyway). */
async function revokeQuietly(opts, token, fetchImpl) {
  try {
    await revokeInstallationToken({ baseUrl: opts.api, token, fetchImpl });
  } catch (error) {
    log(`could not revoke a token (it expires within the hour): ${error.message}`);
  }
}

async function watch(opts, fetchImpl) {
  const tokenPath = join(opts.out, 'token');
  let current = null;
  let timer = null;
  let inFlight = Promise.resolve();
  let stopping = false;
  /** Revokes the current token and deletes its file; false when the file could not be deleted. */
  const dropCurrent = async () => {
    if (current) {
      await revokeQuietly(opts, current.token, fetchImpl);
      current = null;
    }
    try {
      await rm(tokenPath, { force: true });
      return true;
    } catch (error) {
      log(`could not delete ${tokenPath} (${error.code ?? error.message}): delete it by hand`);
      return false;
    }
  };
  // Fixed (incident-platform backlog #0-330): one timer of some 50 minutes. Timers stand still while the Mac sleeps, so
  // the refresh came late by as long as it slept, and the file held an expired token (2026-12-13). The clock does not
  // stand still: it is looked at every `retryMs` at the latest.
  const refreshAt = (due) => {
    const wait = Math.min(Math.max(due - Date.now(), 0), opts.retryMs);
    timer = setTimeout(() => (Date.now() >= due ? schedule() : refreshAt(due)), wait);
  };
  const round = async () => {
    try {
      const previous = current;
      current = await mint(opts, fetchImpl);
      if (previous) {
        await revokeQuietly(opts, previous.token, fetchImpl);
      }
      if (!stopping) {
        const now = Date.now();
        refreshAt(now + refreshDelayMs(current.expiresAt, now, opts.retryMs));
      }
    } catch (error) {
      if (error instanceof RefusedError) {
        log(`${error.message}; the last token is revoked and ${tokenPath} deleted`);
        await dropCurrent();
      } else {
        log(`${error.message}; the last token, if any, is kept`);
      }
      if (!stopping) {
        log(`next try in ${opts.retryMs / 1000} s`);
        timer = setTimeout(schedule, opts.retryMs);
      }
    }
  };
  function schedule() {
    inFlight = round();
  }
  const stop = async (signal) => {
    // A second Ctrl-C while the first waits is ignored, not left to Node's default exit, which would skip the revoke.
    if (stopping) {
      log(`${signal}: already stopping`);
      return;
    }
    stopping = true;
    clearTimeout(timer);
    log(`${signal}: revoking the current token and deleting ${tokenPath}`);
    // A token being minted is written after this point otherwise, and outlives the session.
    // Exit 1 when the file is left behind (its token revoked), so a wrapper can tell it from a clean stop.
    let deleted = false;
    try {
      await inFlight;
      deleted = await dropCurrent();
    } finally {
      process.exit(deleted ? 0 : 1);
    }
  };
  // SIGHUP too: closing the terminal window sends it, and Node's default would exit without the revoke (review round 3).
  for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) {
    process.on(signal, () => stop(signal));
  }
  schedule();
  await inFlight;
}

export async function main(argv, fetchImpl = fetch) {
  const opts = await options(argv);
  if (opts.watch) {
    await watch(opts, fetchImpl);
  } else {
    await mint(opts, fetchImpl);
  }
}

// import.meta.main is Node 24.2's; the comparison is the same test for a Node without it, which would otherwise exit 0
// having written nothing.
const isMain = import.meta.main
  ?? (process.argv[1] !== undefined && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url));
if (isMain) {
  main(process.argv.slice(2)).catch((error) => {
    log(error.message);
    process.exit(1);
  });
}
