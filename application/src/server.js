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
    process.exit(1);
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
    process.exit(1);
  });

  let shuttingDown = false;

  /**
   * Stops accepting new connections, lets in-flight requests finish, then exits.
   * @param {string} signal
   */
  function shutdown(signal) {
    if (shuttingDown) return;
    shuttingDown = true;

    logger.info('shutdown_started', { signal, timeoutMs: SHUTDOWN_TIMEOUT_MS });

    const forceExit = setTimeout(() => {
      logger.error('shutdown_forced', { signal, timeoutMs: SHUTDOWN_TIMEOUT_MS });
      process.exit(1);
    }, SHUTDOWN_TIMEOUT_MS);

    forceExit.unref();

    server.close((error) => {
      clearTimeout(forceExit);

      if (error) {
        logger.error('shutdown_failed', { signal, message: error.message });
        process.exit(1);
      }

      logger.info('shutdown_complete', { signal });
      process.exit(0);
    });
  }

  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  process.on('unhandledRejection', (reason) => {
    logger.error('unhandled_rejection', { message: String(reason) });
  });

  process.on('uncaughtException', (error) => {
    logger.error('uncaught_exception', { message: error.message, stack: error.stack });
    shutdown('uncaughtException');
  });
}

main();
