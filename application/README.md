# CampusEvents

College event discovery portal for **ReleaseGuard — UC03: Blue-Green CI/CD Pipeline for a Production Web App**.

CampusEvents is the demonstration application that the pipeline deploys: a small, stateless Node.js
service that serves a polished event dashboard plus the health and version endpoints the load
balancer and CodeDeploy need.

**Release 1.0.0** was the baseline. **Release 2.0.0** (release banner, restyled event cards, extra
tests) is what production is running, deployed as `d-TWOC5SX6M`. **Release 3.0.0** is 2.0.0 plus the
deliberate `AfterAllowTraffic` deployment failure used to demonstrate automatic rollback — it is the
version committed on `main` and it never served production traffic beyond the rollback window. See
[`docs/DEMO-EVIDENCE.md`](../docs/DEMO-EVIDENCE.md).

---

## Requirements

| Tool | Version |
| --- | --- |
| Node.js | 22.x (built and tested on 22.19.0) |
| npm | 10.x |

No database, no Docker, no Redis, no authentication and no outbound network calls are required.

---

## Quick start

```bash
cd application
npm ci          # reproducible install from package-lock.json
npm test        # Node.js built-in test runner + Supertest
npm start       # serves on http://localhost:8080
```

Configure the port with an environment variable (the default is `8080`):

```bash
PORT=3000 npm start          # Linux / macOS
set PORT=3000 && npm start   # Windows cmd
```

The server always binds to `0.0.0.0` so it is reachable from the ALB, and it shuts down gracefully
on `SIGTERM` (sent by CodeDeploy during a blue-green swap) and `SIGINT` (Ctrl+C).

---

## HTTP API

| Method | Path | Purpose | Success |
| --- | --- | --- | --- |
| GET | `/` | CampusEvents dashboard (static frontend) | `200 text/html` |
| GET | `/health` | Liveness probe for the ALB target group and CodeDeploy hooks | `200 {"status":"healthy",...}` |
| GET | `/version` | Release metadata read from `package.json` (the only place the version is written) | `200 {"version":"<version>","application":"CampusEvents"}` |
| GET | `/api/events` | Event collection, optional `?category=<slug>` filter | `200 {"count":9,"events":[...],"categories":[...]}` |
| GET | `/api/events/:id` | Single event by slug id | `200 {"event":{...}}`, `404` when unknown |

Error responses use one envelope:

```json
{ "error": { "code": "EVENT_NOT_FOUND", "message": "No event matches the requested id." } }
```

Unknown `/api/*` routes answer `404` with JSON; unknown browser routes answer `404` with a small HTML
page. `/health` is answered from memory only — no database, no outbound request — so an ALB health
check never waits on another service.

---

## Project structure

```
application/
  package.json          # release version + scripts (single source of truth)
  package-lock.json     # committed for reproducible `npm ci`
  .gitignore            # node_modules, env files, logs
  README.md
  src/
    app.js              # createApp(): routes, security headers, error handling
    server.js           # port/host binding, logging, graceful shutdown
    logger.js           # structured JSON logs on stdout/stderr
    data/events.js      # read-only sample events + category catalogue
  public/
    index.html          # dashboard markup
    styles.css          # design system, layout, responsive rules
    app.js              # fetch, filtering, sorting, event details dialog
    assets/
      favicon.svg
      hero-illustration.svg
  tests/
    app.test.js         # 19 automated tests (node:test + Supertest)
```

---

## Design decisions

**One release number.** `package.json` is the only place the version is written. The API reads it at
startup, and the browser asks `/version` at runtime, so the header badge, hero label, footer and API
payload can never disagree. A test fails if the version string is ever hardcoded into the frontend.

**Stateless by design.** Events are read-only module data; nothing is written to disk or to an
instance-local store. Any Auto Scaling Group instance can answer any request, which is what makes a
blue-green swap safe.

**Creation separate from startup.** `createApp()` returns a configured Express app without opening a
socket. `server.js` owns the port and the process signals, and tests drive the app in-process with
Supertest, so no permanently running server is needed.

**Health first.** `/health` returns `200` with `{"status":"healthy"}` and is cheap enough to be polled
every few seconds by the target group. `/health` and `/version` are sent with `Cache-Control: no-store`
so a load balancer or browser never validates a stale colour.

**Security.** Helmet sets the security headers (CSP, `nosniff`, frame denial, referrer policy) and
`x-powered-by` is disabled. The Content Security Policy allows only same-origin scripts and styles, so
the frontend is deliberately CDN-free; `upgrade-insecure-requests` is disabled because the demo ALB may
listen on plain HTTP. User-controlled input (the event id and the category filter) is validated, stack
traces are only included outside production, and the client writes all dynamic data with `textContent`
rather than `innerHTML`.

**Logging.** One JSON record per line on stdout (stderr for errors) so CloudWatch can parse it. Request
logs contain the method, path, status and duration only — never headers, bodies, cookies or query
strings.

**Frontend.** No framework, no build step, no external fonts or images. SVG icons are local
`<template>` elements, the hero illustration is a local SVG, and system font stacks keep the page fast
and self-contained.

---

## Tests

`npm test` runs `node --test` (Node's built-in runner). Supertest starts no external server and no AWS
or internet access is required. The suite covers:

1. `GET /` returns `200` and the dashboard markup
2. `GET /health` returns `200` with a healthy status, quickly
3. `GET /version` returns `200` and the version from `package.json`
4. `GET /api/events` returns a non-empty collection with a matching count
5. `GET /api/events/:id` returns the requested event
6. Unknown and malformed event ids return `404`
7. Unknown API routes return a JSON `404` (and HTML `404` for browser routes)
8. Every event record carries the required fields, valid categories and unique ids
9. Category filtering works and an unknown category is rejected with `400`
10. Static assets are served and security headers are present
11. The frontend does not hardcode the release version

### Process-level tests and platform support

`tests/process-lifecycle.test.js` spawns the real `src/server.js` and asserts its exit codes, because
signal handling and fatal-error behaviour only exist at process level. Four of its tests send
`SIGTERM`/`SIGINT` to the child, which requires POSIX signal delivery. On Windows `child.kill('SIGTERM')`
calls `TerminateProcess` instead of delivering a signal, so the child dies with `signal: 'SIGTERM'` and
`code: null` and the drain under test never runs
(<https://nodejs.org/api/child_process.html#subprocesskillsignal>). Those four tests are therefore skipped
on Windows with an explicit reason, while the rest of the suite still runs:

| Platform | Result |
| --- | --- |
| Linux / WSL / CodeBuild | 28 tests, 28 passed, 0 skipped |
| Windows | 28 tests, 24 passed, 4 skipped, 0 failed |

The skipped tests are: SIGTERM drain, SIGINT drain, duplicate-SIGTERM guard and fatal-error-during-drain.
They are not weakened or removed — Linux is the deployment target and CodeBuild runs the full suite there.
The uncaught-exception, unhandled-rejection and invalid-`PORT` tests do not depend on signals and stay
active on every platform.

---

## Deployment contract (for the infrastructure work)

| Item | Value |
| --- | --- |
| Start command | `npm start` (runs `node src/server.js`) |
| Install command | `npm ci --omit=dev` for the runtime, `npm ci` when tests run |
| Port | `8080`, overridable with `PORT` |
| Bind address | `0.0.0.0` |
| Health check | `GET /health` → `200`, body `{"status":"healthy",...}` |
| Version check | `GET /version` → `200`, body `{"version":"1.0.0",...}` |
| Signals | `SIGTERM` / `SIGINT` drain in-flight requests, 10 s timeout |
| State | none — no database, no local writes |
| Node runtime | 22.x |

---

## Release history and what is not implemented

| Version | State |
| --- | --- |
| 1.0.0 | Released — first blue-green deployment (`d-1KZ8HYGW9`) |
| 2.0.0 | Released — release banner, restyled event cards, additional tests (`d-TWOC5SX6M`); **running in production** |
| 3.0.0 | 2.0.0 plus the deliberate `AfterAllowTraffic` deployment failure; committed on `main`, never served as the stable production release |

Still **not implemented** — deliberately out of scope for this project:

- Event search across titles, venues and tags
- Registration interface with a validated form
- Authentication, a database, or any write path

The structure is ready for them: the HTTP contract, category catalogue and API layer are already
separated from the rendering code.

---

## Ownership

Member 2 (Tushar) — `feature/application-cicd`. This directory only. Terraform, IAM, networking and
monitoring belong to Member 1 on `feature/infrastructure`.
