'use strict';

/**
 * CampusEvents process entrypoint.
 *
 * Responsibilities kept out of `app.js` on purpose: binding the socket, choosing
 * the port, logging lifecycle events and shutting down gracefully. CodeDeploy
 * blue-green sends SIGTERM to the old colour, so a clean drain is required for
 * zero-downtime releases.
 */

const { createApp, APP_NAME, APP_VERSION } = require('./app');
const logger = require('./logger');

const DEFAULT_PORT = 8080;
const HOST = process.env.HOST || '0.0.0.0';
const SHUTDOWN_TIMEOUT_MS = 10_000;

/**
 * Exit codes. systemd and CodeDeploy both read these: 0 means "we stopped
 * because we were asked to", anything else means "this instance is unhealthy".
 * A fatal error must never be laundered into a clean exit, because a zero exit
 * code hides a crashed colour from both the supervisor and the deploy log.
 */
const EXIT_OK = 0;
const EXIT_FAILURE = 1;

/**
 * Parses PORT, falling back to 8080. Invalid values are fatal: silently binding
 * the wrong port behind an ALB target group would look like an unhealthy app.
 * @param {string|undefined} rawPort
 * @returns {number}
 */
function resolvePort(rawPort) {
  if (rawPort === undefined || rawPort.trim() === '') return DEFAULT_PORT;

  const port = Number(rawPort);

  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`Invalid PORT "${rawPort}": expected an integer between 1 and 65535.`);
  }

  return port;
}

function main() {
  let port;

  try {
    port = resolvePort(process.env.PORT);
  } catch (error) {
    logger.error('invalid_configuration', { message: error.message });
    process.exit(EXIT_FAILURE);
  }

  const app = createApp();
  const server = app.listen(port, HOST, () => {
    logger.info('server_started', {
      application: APP_NAME,
      version: APP_VERSION,
      environment: process.env.NODE_ENV || 'development',
      host: HOST,
      port
    });
  });

  server.on('error', (error) => {
    logger.error('server_error', {
      message: error.message,
      code: error.code,
      port,
      host: HOST
    });
    process.exit(EXIT_FAILURE);
  });

  let shuttingDown = false;

  /**
   * Final process status. An orderly stop starts it at 0, but the value may only
   * ever be PROMOTED: if a fatal error lands while that drain is already
   * running, the process must still exit non-zero. Otherwise a crash during
   * shutdown would be recorded as a clean stop by systemd and CodeDeploy, and
   * the broken colour would never be restarted or rolled back.
   */
  let finalExitCode = EXIT_OK;

  /**
   * Stops accepting new connections, lets in-flight requests finish, then exits
   * with the final exit code. Only the first caller starts a drain: a second
   * SIGTERM (systemd escalating, or CodeDeploy stopping a colour twice) must not
   * start a second server.close(), a second force-exit timer or a second exit
   * race. A fatal error arriving mid-drain still promotes the exit code, which
   * is why the code is read at exit time rather than captured on entry.
   * @param {string} reason Signal name or fatal-error event name.
   * @param {number} requestedExitCode 0 for an orderly stop, EXIT_FAILURE for a fault.
   */
  function shutdown(reason, requestedExitCode) {
    const promoted = requestedExitCode > finalExitCode;

    if (promoted) {
      finalExitCode = requestedExitCode;
    }

    if (shuttingDown) {
      logger.warn('shutdown_already_in_progress', {
        reason,
        requestedExitCode,
        exitCode: finalExitCode,
        promoted
      });
      return;
    }

    shuttingDown = true;

    logger.info('shutdown_started', {
      reason,
      exitCode: finalExitCode,
      timeoutMs: SHUTDOWN_TIMEOUT_MS
    });

    // Last resort: a connection that never finishes must not hang the instance
    // past the cap. systemd's TimeoutStopSec is deliberately larger than this.
    const forceExit = setTimeout(() => {
      logger.error('shutdown_forced', { reason, timeoutMs: SHUTDOWN_TIMEOUT_MS });
      if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
      process.exit(EXIT_FAILURE);
    }, SHUTDOWN_TIMEOUT_MS);

    forceExit.unref();

    server.close((error) => {
      clearTimeout(forceExit);

      if (error) {
        logger.error('shutdown_failed', { reason, message: error.message });
        process.exit(EXIT_FAILURE);
      }

      logger.info('shutdown_complete', { reason, exitCode: finalExitCode });
      process.exit(finalExitCode);
    });

    // Idle keep-alive sockets left over from the ALB would otherwise hold the
    // close callback open until the force-exit timer fires. In-flight requests
    // are untouched, so the drain stays graceful.
    if (typeof server.closeIdleConnections === 'function') server.closeIdleConnections();
  }

  // Orderly stops: CodeDeploy sends SIGTERM to the colour being replaced, and
  // `systemctl stop` does the same. Both must exit 0.
  process.on('SIGTERM', () => shutdown('SIGTERM', EXIT_OK));
  process.on('SIGINT', () => shutdown('SIGINT', EXIT_OK));

  // Fatal errors: log, attempt the same bounded drain, then exit non-zero so
  // systemd restarts the unit and CodeDeploy fails the revision instead of
  // recording a clean stop for a broken process.
  process.on('unhandledRejection', (reason) => {
    const error = reason instanceof Error ? reason : new Error(String(reason));
    logger.error('unhandled_rejection', {
      message: error.message,
      stack: error.stack,
      reasonType: typeof reason
    });
    shutdown('unhandledRejection', EXIT_FAILURE);
  });

  process.on('uncaughtException', (error) => {
    logger.error('uncaught_exception', {
      message: error instanceof Error ? error.message : String(error),
      stack: error instanceof Error ? error.stack : undefined
    });
    shutdown('uncaughtException', EXIT_FAILURE);
  });
}

main();
