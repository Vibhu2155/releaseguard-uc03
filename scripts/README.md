# ReleaseGuard UC03 — demonstration tooling

Local tooling for the UC03 blue-green demonstration. Nothing here is part of the
deployed application: these scripts run on a laptop or a bastion host and only
observe the pipeline from the outside.

| File | Purpose |
| --- | --- |
| `measure_availability.py` | Sequential `/health` + `/version` probe loop, writes one CSV row per probe. |
| `.gitignore` | Keeps generated evidence (`evidence/`) and Python bytecode out of Git. |

## Requirements

- Python 3.8 or newer, standard library only.
- No `pip install`, no npm packages, no AWS SDK, no credentials.
- Runs unchanged on Windows (CMD/PowerShell) and Linux. The script opens no
  sockets other than the two HTTP requests per probe and binds nothing.

## `measure_availability.py`

### What it does

Every cycle it issues two independent HTTP GETs, one after the other:

1. `GET {base}/health` — success means **HTTP 200 and a JSON object whose
   `status` field is exactly `healthy`**.
2. `GET {base}/version` — success means **HTTP 200 and a JSON object with a
   nonempty `version` string**.

Health availability and version-probe success are counted separately. A
failing `/version` never reduces the health percentage, and vice versa. That
separation matters during a blue-green switch: the version number changing is
the proof the new revision took traffic, while `/health` is the proof the
service stayed up.

The loop is strictly sequential — no threads, no connection reuse (`Connection:
close` on every request), no concurrent load. The measurement must not perturb
the availability it is measuring.

There are **no retries**. A failed probe is written to the CSV as a failure.
Retrying would hide exactly the events the demonstration needs to show.

### Usage

```bash
# Default: the production ALB, one probe per second, until Ctrl+C
python3 scripts/measure_availability.py

# A timed baseline run with a label so several phases can be compared
python3 scripts/measure_availability.py --duration 300 --label v1-baseline

# The same measurement against a local instance during development
python3 scripts/measure_availability.py \
    --base-url http://127.0.0.1:8081 --interval 0.5 --timeout 2 --duration 60 \
    --csv evidence/local.csv --label local-v1
```

On Windows use `py -3 scripts\measure_availability.py ...` or
`python scripts\measure_availability.py ...` from the repository root.

| Option | Default | Meaning |
| --- | --- | --- |
| `--base-url URL` | `http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com` | Scheme, host and optional port. Must start with `http://` or `https://`. |
| `--interval SECONDS` | `1.0` | **Target** sampling cadence. The probe's own duration is subtracted, so a cycle starts every N seconds while the probes are faster than that, and back-to-back when they are slower. See the cadence caveat below. |
| `--timeout SECONDS` | `3.0` | Socket-operation timeout handed to `urllib` (connect and each read), not a guaranteed total request deadline. See the timeout caveat below. |
| `--duration SECONDS` | none | Stop after this many seconds. Omit to run until Ctrl+C. |
| `--csv PATH` | `scripts/evidence/availability-<UTC>.csv` | Output file. Parent directories are created. |
| `--label TEXT` | empty | Written to every CSV row, e.g. `v2-during-deploy`. |
| `--quiet` | off | Suppress the per-probe status line; the summary is still printed. |

Exit status is `0` for a normal run and for Ctrl+C, `2` for a usage error or an
unwritable output path. A run that observed failures still exits `0` — the
failures are the evidence, and they are in the CSV.

### CSV schema

One header row, then one row per probe cycle:

| Column | Meaning |
| --- | --- |
| `run_label` | The `--label` value (empty if not supplied). |
| `timestamp_utc` | ISO-8601 UTC, millisecond precision, e.g. `2026-12-12T05:12:58.648Z`. |
| `probe` | Sequence number starting at 1. |
| `health_http_status` | Status code, or empty when no response arrived. |
| `health_latency_ms` | Monotonic latency of the health request, 2 decimals. |
| `health_status` | The parsed `status` field, when the body was a JSON object. |
| `health_ok` | `true` / `false` — the authoritative health verdict. |
| `health_error` | Short reason when `health_ok` is false (`http 503`, `timeout`, `invalid json: ...`, `connection refused`, ...). |
| `version_http_status` | Status code, or empty. |
| `version_latency_ms` | Monotonic latency of the version request. |
| `version` | The reported version string, e.g. `1.0.0`. |
| `version_ok` | `true` / `false`. |
| `version_error` | Short reason when `version_ok` is false. |

Example (trimmed):

```csv
run_label,timestamp_utc,probe,health_http_status,health_latency_ms,health_status,health_ok,health_error,version_http_status,version_latency_ms,version,version_ok,version_error
mock-verify,2026-12-12T05:12:57.047Z,1,200,11.26,healthy,true,,200,4.05,1.0.0,true,
mock-verify,2026-12-12T05:12:58.248Z,4,200,2.93,healthy,true,,200,4.11,2.0.0,true,
mock-verify,2026-12-12T05:12:58.648Z,5,503,3.28,unhealthy,false,http 503,200,5.44,1.0.0,true,
mock-verify,2026-12-12T05:12:59.048Z,6,200,3.14,,false,invalid json: Expecting value: line 1 column 1 (char 0),200,3.42,1.0.0,true,
mock-verify,2026-12-12T05:12:59.448Z,7,,1002.98,,false,timeout,200,8.47,1.0.0,true,
```

The file is flushed after every row, so evidence survives an abrupt terminal
close, not just a clean exit.

### Reading the summary

The summary prints at the end of the run (also on Ctrl+C):

```
  health probes          : 20
    successful           : 17
    failed               : 3
    observed success     : 85.00 %

  version probes         : 20
    successful           : 20
    failed               : 0
    versions reported    : 1.0.0 x19, 2.0.0 x1

  health latency (ms, successful probes only)
    min / avg / max      : 2.35 / 8.28 / 14.87
  longest failure streak : 3 consecutive health probe(s)
```

**What the percentage does and does not mean.** It is the share of *the probes
that were actually sent* that succeeded. It is not proof that the service was
continuously available. A short outage can be missed entirely, and how many
probes it costs depends on the sampling cadence and on how long each request
takes to fail:

- With `--interval 1` and a failing endpoint that answers in ~5 ms, a ten-second
  outage costs roughly ten failed probes.
- With `--interval 10`, the same ten-second outage may cost one probe, or none
  at all if both of its samples land outside the outage window.
- A request that stalls until the timeout occupies its own cycle, so a run of
  slow timeouts produces *fewer* samples per minute than the interval suggests.

The failure *count* therefore says nothing on its own about outage *duration*.
For the demonstration, pair the percentage with the raw CSV (which shows *when*
failures happened) and with the ALB/CodeDeploy event history.

**A failed probe is not automatically downtime.** This tool observes from one
client, outside AWS. When a probe fails it means *this client* did not get a
usable answer on that request — the connection timed out, was refused, or
returned an error. That is a fact about the probe, not proof that production
stopped serving everyone. A failure only becomes a downtime claim after it is
correlated with AWS evidence:

- ALB metrics — `TargetResponseTime`, `HTTPCode_Target_5XX_Count`,
  `UnHealthyHostCount` for the same minutes;
- target-group health history (did targets actually leave `healthy`?);
- the CodeDeploy deployment event timeline (was traffic being switched?).

The V1 baseline is the worked example: 203 health probes, 196 successful, 7
timeouts, **no 5xx responses at all**, and the cause of the timeouts is still
unconfirmed pending exactly that correlation. It is reported as "196 of 203
client probes succeeded", not as an outage.

**Zero failures is not a guarantee either.** An absence of failed samples means
no *sample* failed. An outage shorter than the sampling cadence, or one that only
affects some clients, can fall entirely between probes. Never restate a 100 %
observed success rate as "zero downtime" or "100 % availability"; state the
sample count, the cadence and the window, and let the raw CSV carry the rest.

**Redirects are not followed.** `urllib` follows 3xx responses by default; here
the redirect handler is replaced so a 3xx is recorded as a failed probe
(`health_error=http 301`, `http 302`, ...) rather than silently resolving to a
later 200 and being counted as healthy.

**Cadence and timeout semantics.** `--interval` is a *target* cadence, not a
guarantee: each cycle runs the two requests sequentially and sleeps only for the
remaining time, so a cycle takes `max(interval, probe duration)`. `--timeout` is
the socket-operation timeout passed to `urllib` (connect, and each read); it is
not a total wall-clock deadline for the request, because a server that keeps
sending a byte at a time can legitimately extend a single request past it.

**An interrupted cycle is not recorded.** A probe cycle is written to the CSV and
folded into the summary only after *both* requests have completed. If the run is
stopped (Ctrl+C, a kill, a crash) part-way through a cycle, that cycle is absent
from both, so the CSV always contains whole cycles and the summary counts match
the CSV row count exactly.

### Evidence location

Default output is `scripts/evidence/`, which is git-ignored via
`scripts/.gitignore`. Do not commit CSV runs. If you need a run under a
different path, pass `--csv`; keep it outside tracked source or in an ignored
directory.

## Local verification performed

The script was verified against a throwaway mock HTTP server (deleted after the
run; see the reproduction recipe below) covering every branch:

| Scenario | Observed result |
| --- | --- |
| Healthy service | `200` + `healthy` → `health_ok=true` |
| Version 1.0.0 | `200` + `{"version":"1.0.0"}` → `version_ok=true`, counted as `1.0.0` |
| Simulated release change | `/version` returns `2.0.0`; summary reported `1.0.0 x19, 2.0.0 x1` |
| HTTP 503 | `health_ok=false`, `health_error=http 503`, parsed status `unhealthy` |
| Malformed JSON | `health_ok=false`, `health_error=invalid json: Expecting value...` |
| Timeout | `health_ok=false`, no status code, latency `1002.98 ms` with `--timeout 1` |
| Connection refused | every probe `health_ok=false`, `health_error=connection refused`, run continued for the full duration |
| Ctrl+C (`SIGINT`) | exit `0`, CSV closed with 8 contiguous rows, summary printed |
| CSV integrity | 13 columns on every row, probe numbers contiguous from 1 in all three runs |

What is **not** verified locally: behaviour against the real ALB, real ALB
latency, and real outages. Those require the deployed environment and are
tracked in `docs/integration-checklist.md`.

### Reproduction recipe (no files left behind)

```bash
# 1. Start any HTTP server that can script /health and /version responses,
#    for example a 60-line http.server subclass on port 18080.
# 2. Measure it.
python3 scripts/measure_availability.py \
    --base-url http://127.0.0.1:18080 --interval 0.4 --timeout 1 --duration 8 \
    --csv scripts/evidence/verify-mock.csv --label mock-verify
# 3. Check the CSV and the summary, then delete scripts/evidence/.
```
