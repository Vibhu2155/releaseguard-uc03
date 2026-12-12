'use strict';

/**
 * CampusEvents Express application.
 *
 * `createApp()` builds a fully configured app without opening a socket, so the
 * test suite can drive it with Supertest and `src/server.js` stays responsible
 * for ports, signals and process lifecycle.
 */

const path = require('node:path');
const express = require('express');
const helmet = require('helmet');

const logger = require('./logger');
const {
  CATEGORIES,
  getEventById,
  listEvents,
  resolveCategorySlug
} = require('./data/events');

const pkg = require('../package.json');

const APP_NAME = 'CampusEvents';
const APP_VERSION = pkg.version;
const PUBLIC_DIR = path.join(__dirname, '..', 'public');
const IS_PRODUCTION = process.env.NODE_ENV === 'production';

/**
 * Event identifiers are lowercase slugs. Anything else is treated as "not found"
 * rather than "bad request": a malformed id can never match a real event, and a
 * uniform 404 avoids leaking which identifiers exist.
 */
const EVENT_ID_PATTERN = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const MAX_EVENT_ID_LENGTH = 64;

/**
 * Sends a consistent JSON error envelope.
 * @param {import('express').Response} res
 * @param {number} status
 * @param {string} code
 * @param {string} message
 * @param {Record<string, unknown>} [extra]
 */
function sendError(res, status, code, message, extra) {
  res.status(status).json({ error: { code, message, ...extra } });
}

/**
 * Structured access log. Deliberately logs the path only (never the query
 * string or headers) so user input and personal data stay out of the logs.
 * Health probes are demoted to debug level to keep ALB polling noise down.
 */
function requestLogger(req, res, next) {
  const startedAt = process.hrtime.bigint();
  // Captured now: routers rewrite req.url, so read the original path (query stripped).
  const requestPath = req.originalUrl.split('?')[0];

  res.on('finish', () => {
    const durationMs = Number(process.hrtime.bigint() - startedAt) / 1e6;
    const level = requestPath === '/health' ? 'debug' : 'info';

    logger[level]('http_request', {
      method: req.method,
      path: requestPath,
      status: res.statusCode,
      durationMs: Math.round(durationMs * 100) / 100
    });
  });

  next();
}

/**
 * Small HTML 404 for browser routes. API routes get JSON instead (see below).
 * @param {string} requestPath
 */
function notFoundPage(requestPath) {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>Page not found - ${APP_NAME}</title>
<link rel="stylesheet" href="/styles.css" />
</head>
<body class="not-found-page">
<main class="not-found">
<p class="not-found__code">404</p>
<h1>We could not find that page</h1>
<p>The page <code>${requestPath.replace(/[<>&"]/g, '')}</code> does not exist in ${APP_NAME} release ${APP_VERSION}.</p>
<p><a class="btn btn--primary" href="/">Back to the event dashboard</a></p>
</main>
</body>
</html>`;
}

/**
 * Creates the configured Express application.
 * @returns {import('express').Express}
 */
function createApp() {
  const app = express();

  // Behind the AWS ALB, so honour X-Forwarded-* when building request metadata.
  app.set('trust proxy', 1);

  // Do not advertise the framework.
  app.disable('x-powered-by');

  app.use(
    helmet({
      contentSecurityPolicy: {
        useDefaults: true,
        directives: {
          defaultSrc: ["'self'"],
          scriptSrc: ["'self'"],
          styleSrc: ["'self'"],
          imgSrc: ["'self'", 'data:'],
          fontSrc: ["'self'"],
          connectSrc: ["'self'"],
          objectSrc: ["'none'"],
          baseUri: ["'self'"],
          formAction: ["'self'"],
          frameAncestors: ["'none'"],
          // The demo ALB may terminate plain HTTP; forcing HTTPS upgrades would
          // break asset loading there. TLS is handled by the load balancer config.
          upgradeInsecureRequests: null
        }
      },
      // The portal is a plain server-rendered/static app: no cross-origin isolation needed.
      crossOriginEmbedderPolicy: false
    })
  );

  app.use(requestLogger);

  // Static frontend. No long-lived HTML caching: after a blue-green swap the new
  // colour must serve the new markup on the very next request.
  app.use(
    express.static(PUBLIC_DIR, {
      index: 'index.html',
      etag: true,
      maxAge: 0,
      dotfiles: 'ignore'
    })
  );

  /**
   * Liveness/readiness probe for the ALB target group and CodeDeploy validation
   * hooks. Pure in-process computation: no database, no outbound calls.
   */
  app.get('/health', (req, res) => {
    res.set('Cache-Control', 'no-store');
    res.status(200).json({
      status: 'healthy',
      application: APP_NAME,
      version: APP_VERSION,
      uptimeSeconds: Math.round(process.uptime()),
      timestamp: new Date().toISOString()
    });
  });

  /**
   * Release metadata. The version is read from package.json at require time, so
   * there is exactly one authoritative release number for the whole app.
   */
  app.get('/version', (req, res) => {
    res.set('Cache-Control', 'no-store');
    res.status(200).json({
      version: APP_VERSION,
      application: APP_NAME
    });
  });

  /** Event collection, optionally filtered by category slug. */
  app.get('/api/events', (req, res) => {
    const rawCategory = req.query.category;

    if (rawCategory === undefined) {
      const events = listEvents();
      return res.json({ count: events.length, events, categories: CATEGORIES });
    }

    // Validate user-controlled input: only one scalar, known category slug.
    if (typeof rawCategory !== 'string') {
      return sendError(
        res,
        400,
        'INVALID_CATEGORY',
        'The category parameter must be provided at most once.'
      );
    }

    const category = resolveCategorySlug(rawCategory);

    if (!category) {
      return sendError(res, 400, 'INVALID_CATEGORY', 'Unknown event category.', {
        allowedCategories: CATEGORIES.map((item) => item.slug)
      });
    }

    const events = listEvents({ category });
    return res.json({ count: events.length, events, categories: CATEGORIES, category });
  });

  /** Single event by slug id. */
  app.get('/api/events/:id', (req, res) => {
    const { id } = req.params;

    if (id.length > MAX_EVENT_ID_LENGTH || !EVENT_ID_PATTERN.test(id)) {
      return sendError(res, 404, 'EVENT_NOT_FOUND', 'No event matches the requested id.');
    }

    const event = getEventById(id);

    if (!event) {
      return sendError(res, 404, 'EVENT_NOT_FOUND', 'No event matches the requested id.');
    }

    return res.json({ event });
  });

  /** Unknown API routes answer with JSON, never with the HTML shell. */
  app.use('/api', (req, res) =>
    sendError(res, 404, 'NOT_FOUND', 'The requested API endpoint does not exist.')
  );

  /** Unknown browser routes answer with a small HTML page. */
  app.use((req, res) => {
    res.status(404).type('html').send(notFoundPage(req.path));
  });

  // Central error handler: structured log on stderr, safe body to the client.
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    const status = Number(err.status || err.statusCode) || 500;

    logger.error('request_failed', {
      method: req.method,
      path: req.path,
      status,
      errorName: err.name,
      message: err.message,
      stack: status >= 500 ? err.stack : undefined
    });

    if (res.headersSent) {
      return next(err);
    }

    const body = {
      error: {
        code: status >= 500 ? 'INTERNAL_ERROR' : 'REQUEST_ERROR',
        message: status >= 500 ? 'Internal server error.' : err.message
      }
    };

    // Stack traces are for local debugging only; never in production responses.
    if (status >= 500 && !IS_PRODUCTION) {
      body.error.stack = err.stack;
    }

    return res.status(status).json(body);
  });

  return app;
}

module.exports = {
  createApp,
  APP_NAME,
  APP_VERSION
};
