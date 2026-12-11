'use strict';

/**
 * Minimal structured logger.
 *
 * Every record is a single JSON line on stdout (or stderr for errors) so that
 * CloudWatch Logs can parse and filter it without an agent-side pattern. Only
 * operational metadata is logged: no headers, no request bodies, no cookies and
 * no query strings, so secrets and personal data never reach the log stream.
 */

const LEVELS = Object.freeze({ debug: 10, info: 20, warn: 30, error: 40 });

const configuredLevel = String(process.env.LOG_LEVEL || 'info').toLowerCase();
const threshold = LEVELS[configuredLevel] ?? LEVELS.info;

/**
 * Writes one structured record.
 * @param {'debug'|'info'|'warn'|'error'} level
 * @param {string} event Short machine-readable event name, for example "server_started".
 * @param {Record<string, unknown>} [fields] Additional non-sensitive context.
 */
function write(level, event, fields = {}) {
  if (LEVELS[level] < threshold) return;

  let line;
  try {
    line = JSON.stringify({
      timestamp: new Date().toISOString(),
      level,
      event,
      ...fields
    });
  } catch {
    // Never let logging break a request (for example on circular metadata).
    line = JSON.stringify({ timestamp: new Date().toISOString(), level, event });
  }

  const stream = level === 'error' ? process.stderr : process.stdout;
  stream.write(`${line}\n`);
}

module.exports = {
  debug: (event, fields) => write('debug', event, fields),
  info: (event, fields) => write('info', event, fields),
  warn: (event, fields) => write('warn', event, fields),
  error: (event, fields) => write('error', event, fields)
};
