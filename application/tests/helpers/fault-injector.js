'use strict';

/**
 * Test-only preload module, loaded with `node --require`.
 *
 * Process-level tests need a real fatal error inside a real server process, but
 * production code must never contain a fault-injection hook. Loading this file
 * as a preload keeps the injected failure entirely in the test harness: without
 * FAULT_MODE set it does nothing at all.
 *
 * The injector waits until the server answers GET /health before failing, so
 * src/server.js has already registered its signal and fatal-error handlers.
 * Firing earlier would test Node's default crash path instead of ours.
 */

const http = require('node:http');

const HEALTH_TIMEOUT_MS = 15_000;
const POLL_INTERVAL_MS = 100;
/** Small delay so the listen callback and handler registration finish first. */
const INJECT_DELAY_MS = 50;
/**
 * How long the patched server.close() holds its callback open. It stands in for
 * an in-flight request that a graceful drain has to wait for, and it must stay
 * well below the application's 10s force-exit cap.
 */
const HOLD_DRAIN_MS = 400;
/** Delay before the injected fault fires, i.e. after the drain has started. */
const FAULT_AFTER_SIGNAL_MS = 100;

const mode = process.env.FAULT_MODE;

/**
 * Raises the requested fatal condition.
 * @param {string} faultMode
 */
function inject(faultMode) {
  setTimeout(() => {
    if (faultMode === 'uncaughtException') {
      throw new Error('fault-injector: deliberate uncaught exception');
    }

    if (faultMode === 'unhandledRejection') {
      Promise.reject(new Error('fault-injector: deliberate unhandled rejection'));
    }
  }, INJECT_DELAY_MS);
}

/**
 * Polls /health until the server answers, then injects the fault.
 * @param {string} faultMode
 * @param {number} port
 */
function waitForServerThenInject(faultMode, port) {
  const deadline = Date.now() + HEALTH_TIMEOUT_MS;

  const attempt = () => {
    if (Date.now() > deadline) {
      // Nothing to inject into: fail loudly rather than hang the test run.
      process.stderr.write(
        `${JSON.stringify({ event: 'fault_injector_timeout', mode: faultMode })}\n`
      );
      process.exit(97);
    }

    const probe = http.get({ host: '127.0.0.1', port, path: '/health', timeout: 1000 }, (res) => {
      res.resume();

      if (res.statusCode === 200) {
        inject(faultMode);
        return;
      }

      setTimeout(attempt, POLL_INTERVAL_MS);
    });

    probe.on('error', () => setTimeout(attempt, POLL_INTERVAL_MS));
    probe.on('timeout', () => {
      probe.destroy();
      setTimeout(attempt, POLL_INTERVAL_MS);
    });
  };

  attempt();
}

if (mode === 'uncaughtException' || mode === 'unhandledRejection') {
  const port = Number(process.env.PORT);

  if (!Number.isInteger(port) || port < 1) {
    process.stderr.write(`${JSON.stringify({ event: 'fault_injector_invalid_port' })}\n`);
    process.exit(98);
  }

  waitForServerThenInject(mode, port);
}

if (mode === 'fatalDuringShutdown') {
  // Reproduces "a fatal error arrives while a graceful drain is already running".
  // The drain is held open by deferring the server.close() callback (standing in
  // for an in-flight request), and the fault is raised only after SIGTERM has
  // been delivered, so src/server.js has already started shutting down.
  const originalClose = http.Server.prototype.close;

  http.Server.prototype.close = function patchedClose(callback) {
    return originalClose.call(this, (...args) => {
      setTimeout(() => callback(...args), HOLD_DRAIN_MS);
    });
  };

  process.on('SIGTERM', () => {
    setTimeout(() => {
      throw new Error('fault-injector: deliberate uncaught exception during shutdown');
    }, FAULT_AFTER_SIGNAL_MS);
  });
}
