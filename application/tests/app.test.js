'use strict';

/**
 * CampusEvents automated tests.
 *
 * Run with `npm test` (the Node.js built-in test runner). Supertest drives the
 * Express app in-process, so no port is opened, nothing is written to disk and
 * no network/AWS access is required.
 */

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const request = require('supertest');

const { createApp, APP_NAME, APP_VERSION } = require('../src/app');
const { CATEGORIES, EVENTS } = require('../src/data/events');
const pkg = require('../package.json');

const app = createApp();
const PUBLIC_DIR = path.join(__dirname, '..', 'public');

const REQUIRED_EVENT_FIELDS = [
  'id',
  'title',
  'category',
  'date',
  'startTime',
  'endTime',
  'venue',
  'summary',
  'description',
  'organizer',
  'capacity',
  'seatsLeft',
  'highlights',
  'tags'
];

/**
 * Release identity is asserted against package.json, never against a literal
 * version. V2 will bump the release number, and these tests must keep passing
 * unchanged so that a version bump is never mistaken for a regression.
 */
describe('Release identity', () => {
  it('derives the release version from package.json', () => {
    assert.equal(APP_VERSION, pkg.version);
    assert.match(pkg.version, /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/, 'package.json needs a semver release');
  });

  it('keeps the application name stable across releases', () => {
    assert.equal(APP_NAME, 'CampusEvents');
  });

  it('does not hardcode the release version in the frontend sources', () => {
    const semverLiteral = /\b\d+\.\d+\.\d+\b/;

    for (const file of ['index.html', 'app.js', 'styles.css']) {
      const contents = fs.readFileSync(path.join(PUBLIC_DIR, file), 'utf8');
      assert.ok(
        !contents.includes(APP_VERSION),
        `${file} must read the version from /version instead of hardcoding ${APP_VERSION}`
      );
      assert.ok(
        !semverLiteral.test(contents),
        `${file} must not contain a hardcoded semver literal; read /version instead`
      );
    }
  });

  it('has the frontend fetch its release badge from the version endpoint', () => {
    const client = fs.readFileSync(path.join(PUBLIC_DIR, 'app.js'), 'utf8');

    assert.match(client, /\/version/, 'the client must call /version');
    assert.ok(
      client.includes('data.version'),
      'the client must render the version returned by the API'
    );
  });
});

describe('GET /', () => {
  it('serves the CampusEvents dashboard with HTTP 200', async () => {
    const response = await request(app).get('/');

    assert.equal(response.status, 200);
    assert.match(response.headers['content-type'], /text\/html/);
    assert.match(response.text, /CampusEvents/);
    assert.match(response.text, /ReleaseGuard/);
    assert.match(response.text, /styles\.css/);
  });
});

describe('GET /health', () => {
  it('reports a healthy application for the ALB target group', async () => {
    const response = await request(app).get('/health');

    assert.equal(response.status, 200);
    assert.match(response.headers['content-type'], /application\/json/);
    assert.equal(response.body.status, 'healthy');
    assert.equal(response.body.version, pkg.version);
    assert.equal(response.headers['cache-control'], 'no-store');
  });

  it('responds without any external dependency in well under a second', async () => {
    const startedAt = Date.now();
    const response = await request(app).get('/health');

    assert.equal(response.status, 200);
    assert.ok(Date.now() - startedAt < 1000, 'health check should answer immediately');
  });
});

describe('GET /version', () => {
  it('returns the release version and application name', async () => {
    const response = await request(app).get('/version');

    assert.equal(response.status, 200);
    // Derived, not literal: the release number lives only in package.json.
    assert.equal(response.body.version, pkg.version);
    assert.equal(response.body.version, APP_VERSION);
    assert.equal(response.body.application, APP_NAME);
    assert.equal(response.body.application, 'CampusEvents');
    assert.equal(response.headers['cache-control'], 'no-store');
  });
});

describe('GET /api/events', () => {
  it('returns a valid event collection', async () => {
    const response = await request(app).get('/api/events');

    assert.equal(response.status, 200);
    assert.match(response.headers['content-type'], /application\/json/);
    assert.ok(Array.isArray(response.body.events), 'events must be an array');
    assert.ok(response.body.events.length > 0, 'the collection must not be empty');
    assert.equal(response.body.count, response.body.events.length);
  });

  it('returns every event record with the required fields', async () => {
    const response = await request(app).get('/api/events');

    assert.ok(response.body.events.length >= 6, 'at least six sample events are expected');

    for (const event of response.body.events) {
      for (const field of REQUIRED_EVENT_FIELDS) {
        assert.ok(
          Object.prototype.hasOwnProperty.call(event, field),
          `event ${event.id} is missing the required field "${field}"`
        );
      }

      assert.equal(typeof event.id, 'string');
      assert.match(event.id, /^[a-z0-9]+(?:-[a-z0-9]+)*$/, 'ids must be URL-safe slugs');
      assert.ok(event.title.length > 0);
      assert.match(event.date, /^\d{4}-\d{2}-\d{2}$/, 'dates must be ISO calendar dates');
      assert.match(event.startTime, /^\d{2}:\d{2}$/);
      assert.match(event.endTime, /^\d{2}:\d{2}$/);
      assert.ok(Array.isArray(event.highlights) && event.highlights.length > 0);
      assert.ok(Array.isArray(event.tags));
      assert.ok(Number.isInteger(event.capacity) && event.capacity > 0);
      assert.ok(Number.isInteger(event.seatsLeft) && event.seatsLeft >= 0);
      assert.ok(event.seatsLeft <= event.capacity);
      assert.ok(
        CATEGORIES.some((category) => category.slug === event.category),
        `event ${event.id} uses an unknown category "${event.category}"`
      );
    }
  });

  it('uses unique event ids', async () => {
    const response = await request(app).get('/api/events');
    const ids = response.body.events.map((event) => event.id);

    assert.equal(new Set(ids).size, ids.length, 'event ids must be unique');
  });

  it('filters by category and rejects unknown categories', async () => {
    const filtered = await request(app).get('/api/events').query({ category: 'technical' });

    assert.equal(filtered.status, 200);
    assert.ok(filtered.body.events.length > 0);
    assert.ok(filtered.body.events.every((event) => event.category === 'technical'));

    const rejected = await request(app).get('/api/events').query({ category: 'not-a-category' });

    assert.equal(rejected.status, 400);
    assert.equal(rejected.body.error.code, 'INVALID_CATEGORY');
    assert.ok(Array.isArray(rejected.body.error.allowedCategories));
  });
});

describe('GET /api/events/:id', () => {
  it('returns an existing event', async () => {
    const target = EVENTS[0];
    const response = await request(app).get(`/api/events/${target.id}`);

    assert.equal(response.status, 200);
    assert.equal(response.body.event.id, target.id);
    assert.equal(response.body.event.title, target.title);
    assert.equal(response.body.event.category, target.category);
  });

  it('returns HTTP 404 for a nonexistent event id', async () => {
    const response = await request(app).get('/api/events/this-event-does-not-exist');

    assert.equal(response.status, 404);
    assert.equal(response.body.error.code, 'EVENT_NOT_FOUND');
  });

  it('returns HTTP 404 for a malformed event id', async () => {
    for (const id of ['TECH-FEST', 'tech%20fest', 'x'.repeat(200), '%2e%2e%2fetc%2fpasswd']) {
      const response = await request(app).get(`/api/events/${id}`);

      assert.equal(response.status, 404, `expected 404 for id "${id}"`);
      assert.equal(response.body.error.code, 'EVENT_NOT_FOUND');
    }
  });
});

describe('Unknown routes', () => {
  it('returns a JSON 404 for unknown API routes', async () => {
    const response = await request(app).get('/api/does-not-exist');

    assert.equal(response.status, 404);
    assert.match(response.headers['content-type'], /application\/json/);
    assert.equal(response.body.error.code, 'NOT_FOUND');
  });

  it('returns a JSON 404 for unsupported methods on API routes', async () => {
    const response = await request(app).post('/api/events');

    assert.equal(response.status, 404);
    assert.equal(response.body.error.code, 'NOT_FOUND');
  });

  it('returns an HTML 404 for unknown browser routes', async () => {
    const response = await request(app).get('/some/missing/page');

    assert.equal(response.status, 404);
    assert.match(response.headers['content-type'], /text\/html/);
    assert.match(response.text, /404/);
  });
});

describe('Static frontend assets', () => {
  it('serves the stylesheet and the client script', async () => {
    const css = await request(app).get('/styles.css');
    const js = await request(app).get('/app.js');

    assert.equal(css.status, 200);
    assert.match(css.headers['content-type'], /text\/css/);
    assert.equal(js.status, 200);
    assert.match(js.headers['content-type'], /javascript/);
  });
});

describe('HTTP security headers', () => {
  it('hides the framework banner and sets security headers', async () => {
    const response = await request(app).get('/');

    assert.equal(response.headers['x-powered-by'], undefined);
    assert.equal(response.headers['x-content-type-options'], 'nosniff');
    assert.match(response.headers['content-security-policy'], /default-src 'self'/);
    assert.match(response.headers['content-security-policy'], /script-src 'self'/);
  });
});

describe('Data integrity', () => {
  it('covers every published category with at least one event', () => {
    for (const category of CATEGORIES) {
      assert.ok(
        EVENTS.some((event) => event.category === category.slug),
        `category "${category.slug}" has no sample events`
      );
    }
  });
});
