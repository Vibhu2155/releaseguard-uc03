'use strict';

/**
 * Process-level tests for src/server.js.
 *
 * These spawn the real entrypoint as a child process, because signal handling
 * and fatal-error exit codes only exist at process level: Supertest cannot see
 * an exit code, and a `process.exit` stub proves nothing about real behaviour.
 *
 * Nothing here touches AWS, the network beyond 127.0.0.1, or the filesystem.
 * Each child binds a free loopback port and is killed before the test ends.
 */

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const net = require('node:net');
const path = require('node:path');
const { spawn } = require('node:child_process');

const APP_DIR = path.join(__dirname, '..');
const SERVER_ENTRY = path.join(APP_DIR, 'src', 'server.js');
const FAULT_INJECTOR = path.join(__dirname, 'helpers', 'fault-injector.js');

const STARTUP_TIMEOUT_MS = 20_000;
const EXIT_TIMEOUT_MS = 20_000;

/**
 * Windows does not deliver POSIX signals. `child.kill('SIGTERM')` there calls
 * TerminateProcess, so the child dies immediately with signal 'SIGTERM' and
 * code null instead of running the drain we want to observe.
 * https://nodejs.org/api/child_process.html#subprocesskillsignal
 *
 * Tests that depend on the child receiving a signal are therefore skipped on
 * Windows, with this string as the reported reason. `false` keeps them running
 * everywhere else, so Linux and CodeBuild still execute the full suite.
 *
 * The fatal-error and invalid-PORT tests do not send signals and stay active on
 * every platform.
 */
const POSIX_SIGNAL_SKIP =
  process.platform === 'win32'
    ? `POSIX signal delivery is unavailable on ${process.platform}: child.kill() terminates the process instead of running the graceful drain`
    : false;

/**
 * Reserves an ephemeral loopback port by binding and immediately releasing it.
 * @returns {Promise<number>}
 */
function getFreePort() {
  return new Promise((resolve, reject) => {
    const probe = net.createServer();

    probe.once('error', reject);
    probe.listen(0, '127.0.0.1', () => {
      const { port } = probe.address();
      probe.close(() => resolve(port));
    });
  });
}

/**
 * Rejects when a promise takes too long, so a hung child cannot stall the run.
 * @template T
 * @param {Promise<T>} promise
 * @param {number} ms
 * @param {string} label
 * @returns {Promise<T>}
 */
function withTimeout(promise, ms, label) {
  /** @type {NodeJS.Timeout} */
  let timer;
  const timeout = new Promise((resolve, reject) => {
    timer = setTimeout(() => reject(new Error(`${label} did not finish within ${ms}ms`)), ms);
    timer.unref();
  });

  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

/**
 * Parses the structured JSON log lines a child wrote.
 * @param {string} text
 * @returns {Array<Record<string, any>>}
 */
function parseLogRecords(text) {
  return text
    .split('\n')
    .filter((line) => line.trim().startsWith('{'))
    .map((line) => {
      try {
        return JSON.parse(line);
      } catch {
        return null;
      }
    })
    .filter(Boolean);
}

/**
 * Spawns `node src/server.js` on a free port.
 * @param {{ faultMode?: 'uncaughtException'|'unhandledRejection'|'fatalDuringShutdown' }} [options]
 */
async function startServer(options = {}) {
  const { faultMode } = options;
  const port = await getFreePort();
  const args = faultMode ? ['--require', FAULT_INJECTOR, SERVER_ENTRY] : [SERVER_ENTRY];

  const child = spawn(process.execPath, args, {
    cwd: APP_DIR,
    env: {
      ...process.env,
      NODE_ENV: 'production',
      HOST: '127.0.0.1',
      PORT: String(port),
      LOG_LEVEL: 'debug',
      ...(faultMode ? { FAULT_MODE: faultMode } : {})
    },
    stdio: ['ignore', 'pipe', 'pipe']
  });

  const stdoutChunks = [];
  const stderrChunks = [];

  child.stdout.setEncoding('utf8');
  child.stderr.setEncoding('utf8');
  child.stdout.on('data', (chunk) => stdoutChunks.push(chunk));
  child.stderr.on('data', (chunk) => stderrChunks.push(chunk));

  const exit = new Promise((resolve) => {
    child.once('exit', (code, signal) => resolve({ code, signal }));
  });

  const server = {
    child,
    port,
    exit,
    stdout: () => stdoutChunks.join(''),
    stderr: () => stderrChunks.join(''),
    logs: () => parseLogRecords(`${stdoutChunks.join('')}${stderrChunks.join('')}`),
    events: () => server.logs().map((record) => record.event)
  };

  return server;
}

/**
 * Waits until the child answers GET /health with 200.
 * @param {number} port
 */
async function waitForHealth(port) {
  const deadline = Date.now() + STARTUP_TIMEOUT_MS;

  while (Date.now() < deadline) {
    const status = await new Promise((resolve) => {
      const request = http.get({ host: '127.0.0.1', port, path: '/health', timeout: 1000 }, (res) => {
        res.resume();
        resolve(res.statusCode);
      });

      request.on('error', () => resolve(0));
      request.on('timeout', () => {
        request.destroy();
        resolve(0);
      });
    });

    if (status === 200) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }

  throw new Error(`server did not become healthy on port ${port} within ${STARTUP_TIMEOUT_MS}ms`);
}

describe('Process lifecycle: graceful shutdown', () => {
  it(
    'exits 0 after a SIGTERM drain and logs it exactly once',
    { skip: POSIX_SIGNAL_SKIP, timeout: 40_000 },
    async () => {
    const server = await startServer();

    try {
      await waitForHealth(server.port);
      server.child.kill('SIGTERM');

      const { code, signal } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'SIGTERM exit');
      const events = server.events();

      assert.equal(signal, null, 'the process must exit on its own, not be killed');
      assert.equal(code, 0, 'an orderly SIGTERM stop must exit 0 so systemd does not mark it failed');
      assert.equal(events.filter((event) => event === 'shutdown_started').length, 1);
      assert.equal(events.filter((event) => event === 'shutdown_complete').length, 1);

      const started = server.logs().find((record) => record.event === 'shutdown_started');
      assert.equal(started.reason, 'SIGTERM');
      assert.equal(started.exitCode, 0);
      assert.ok(!events.includes('shutdown_forced'), 'a clean drain must not hit the force-exit timer');
    } finally {
      server.child.kill('SIGKILL');
    }
  });

  it('exits 0 after a SIGINT drain', { skip: POSIX_SIGNAL_SKIP, timeout: 40_000 }, async () => {
    const server = await startServer();

    try {
      await waitForHealth(server.port);
      server.child.kill('SIGINT');

      const { code } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'SIGINT exit');

      assert.equal(code, 0);
      const started = server.logs().find((record) => record.event === 'shutdown_started');
      assert.equal(started.reason, 'SIGINT');
    } finally {
      server.child.kill('SIGKILL');
    }
  });

  it(
    'does not run the drain twice when two SIGTERMs arrive',
    { skip: POSIX_SIGNAL_SKIP, timeout: 40_000 },
    async () => {
    const server = await startServer();

    try {
      await waitForHealth(server.port);
      server.child.kill('SIGTERM');
      server.child.kill('SIGTERM');

      const { code } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'duplicate SIGTERM exit');
      const events = server.events();

      assert.equal(code, 0);
      assert.equal(events.filter((event) => event === 'shutdown_started').length, 1);
      assert.equal(events.filter((event) => event === 'shutdown_complete').length, 1);
      assert.ok(!events.includes('shutdown_failed'));
    } finally {
      server.child.kill('SIGKILL');
    }
  });
});

describe('Process lifecycle: fatal errors', () => {
  it('exits non-zero after an uncaught exception, even though the drain completes', { timeout: 40_000 }, async () => {
    const server = await startServer({ faultMode: 'uncaughtException' });

    try {
      const { code, signal } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'uncaughtException exit');
      const events = server.events();

      assert.equal(signal, null);
      assert.equal(code, 1, 'a crashed process must exit 1 so systemd restarts it and CodeDeploy fails the revision');
      assert.ok(events.includes('uncaught_exception'), 'the fatal error must be logged');
      assert.ok(events.includes('shutdown_started'), 'the drain must still be attempted');
      assert.ok(events.includes('shutdown_complete'), 'the bounded drain must complete');

      const started = server.logs().find((record) => record.event === 'shutdown_started');
      assert.equal(started.reason, 'uncaughtException');
      assert.equal(started.exitCode, 1);
    } finally {
      server.child.kill('SIGKILL');
    }
  });

  it('exits non-zero after an unhandled rejection instead of logging and continuing', { timeout: 40_000 }, async () => {
    const server = await startServer({ faultMode: 'unhandledRejection' });

    try {
      const { code, signal } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'unhandledRejection exit');
      const events = server.events();

      assert.equal(signal, null);
      assert.equal(code, 1, 'an unhandled rejection leaves unknown state, so the process must not keep serving');
      assert.ok(events.includes('unhandled_rejection'));
      assert.ok(events.includes('shutdown_complete'));
    } finally {
      server.child.kill('SIGKILL');
    }
  });

  it(
    'promotes the exit code when a fatal error arrives during a graceful drain',
    { skip: POSIX_SIGNAL_SKIP, timeout: 40_000 },
    async () => {
    const server = await startServer({ faultMode: 'fatalDuringShutdown' });

    try {
      await waitForHealth(server.port);
      server.child.kill('SIGTERM');

      const { code, signal } = await withTimeout(server.exit, EXIT_TIMEOUT_MS, 'fatal-during-shutdown exit');
      const events = server.events();
      const logs = server.logs();

      assert.equal(signal, null, 'the process must exit on its own, not be killed');
      assert.equal(
        code,
        1,
        'a fatal error during an orderly drain must not be recorded as a clean stop'
      );

      // The second shutdown request must not restart the drain.
      assert.equal(events.filter((event) => event === 'shutdown_started').length, 1);
      assert.equal(events.filter((event) => event === 'shutdown_complete').length, 1);
      assert.ok(!events.includes('shutdown_forced'), 'the drain must finish before the force-exit timer');

      const started = logs.find((record) => record.event === 'shutdown_started');
      assert.equal(started.reason, 'SIGTERM');
      assert.equal(started.exitCode, 0, 'the drain itself began as an orderly stop');

      const duplicate = logs.find((record) => record.event === 'shutdown_already_in_progress');
      assert.ok(duplicate, 'the fatal error must be recorded against the running drain');
      assert.equal(duplicate.reason, 'uncaughtException');
      assert.equal(duplicate.promoted, true);
      assert.equal(duplicate.exitCode, 1);

      const complete = logs.find((record) => record.event === 'shutdown_complete');
      assert.equal(complete.exitCode, 1, 'the promoted code must be the one the process exits with');
    } finally {
      server.child.kill('SIGKILL');
    }
  });

  it('exits non-zero when PORT is not a usable port number', { timeout: 40_000 }, async () => {
    const child = spawn(process.execPath, [SERVER_ENTRY], {

      cwd: APP_DIR,
      env: { ...process.env, PORT: 'not-a-port' },
      stdio: ['ignore', 'pipe', 'pipe']
    });

    const exit = new Promise((resolve) => child.once('exit', (code) => resolve(code)));
    child.stdout.resume();
    child.stderr.resume();

    const code = await withTimeout(exit, EXIT_TIMEOUT_MS, 'invalid PORT exit');

    assert.equal(code, 1);
  });
});
