#!/usr/bin/env python3
"""ReleaseGuard UC03 - continuous HTTP availability measurement.

Probes GET /health and GET /version of a CampusEvents deployment once per
interval and writes one CSV row per probe, so the availability of a blue-green
release can be evidenced before, during and after a deployment.

Design constraints (all deliberate):

  * Standard library only - no pip installs, no npm packages, no AWS SDK. The
    tool has to run on a Windows laptop and a Linux host with nothing but
    Python 3.
  * One probe at a time, sequentially. No threads, no connection reuse and no
    concurrent load generation, so the measurement cannot perturb the
    availability it is trying to observe.
  * Every request has a bounded timeout and there are NO retries. A failed
    probe is written to the CSV as a failure; retrying would hide exactly the
    event the demonstration needs to show.
  * Latencies use time.monotonic(), so an NTP step or a manual clock change
    cannot corrupt them. Timestamps are UTC for the evidence record.

Exit status: 0 when the run ends normally (including Ctrl+C). 2 on a usage or
output-path error. A run that observed failures still exits 0 - the failures
are the evidence, and they are in the CSV.

Usage examples:

    python scripts/measure_availability.py
    python scripts/measure_availability.py --duration 300 --label v1-baseline
    python scripts/measure_availability.py --base-url http://127.0.0.1:8081 \
        --interval 0.5 --timeout 2 --duration 30 --csv evidence/local.csv
"""

from __future__ import annotations

import argparse
import csv
import json
import socket
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

# The production ALB in front of the CampusEvents Auto Scaling Group (ap-south-1).
DEFAULT_BASE_URL = "http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com"

DEFAULT_INTERVAL_SECONDS = 1.0
DEFAULT_TIMEOUT_SECONDS = 3.0

# The one status value that counts as healthy. CampusEvents returns
# {"status":"healthy"} from GET /health; anything else is a failed probe.
HEALTHY_STATUS = "healthy"

USER_AGENT = "releaseguard-availability-probe/1.0"

# CSV columns, in write order. Kept flat and boring so the file can be opened
# in Excel or fed to a spreadsheet/pivot without any parsing step.
CSV_HEADER = [
    "run_label",
    "timestamp_utc",
    "probe",
    "health_http_status",
    "health_latency_ms",
    "health_status",
    "health_ok",
    "health_error",
    "version_http_status",
    "version_latency_ms",
    "version",
    "version_ok",
    "version_error",
]

# Error text is bounded so a hostile or chatty server cannot bloat the CSV.
MAX_ERROR_CHARS = 160

class NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Refuse to follow a 3xx response.

    urllib follows redirects transparently by default. That would let an endpoint
    which is broken but still 302-redirects to some healthy page be recorded as a
    successful 200 probe. Returning None here makes the redirect handler decline
    the redirect, so urllib raises HTTPError carrying the original 3xx code and
    the probe is recorded as a failure ("http 301", "http 302", ...).
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


# Proxies are disabled on purpose: the probe must reach the ALB directly, and a
# proxy that answers on the ALB's behalf would produce meaningless evidence.
# The redirect handler is replaced so a 3xx is measured, never followed.
OPENER = urllib.request.build_opener(
    urllib.request.ProxyHandler({}),
    NoRedirectHandler(),
)


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------
def utc_timestamp() -> str:
    """ISO-8601 UTC timestamp with millisecond precision, e.g. 2026-01-31T09:12:33.123Z."""
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def compact_utc_stamp() -> str:
    """Filesystem-friendly UTC stamp for default evidence filenames."""
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def elapsed_ms(started_ns: int) -> float:
    """Milliseconds elapsed since a time.monotonic_ns() reading."""
    return (time.monotonic_ns() - started_ns) / 1_000_000


def decode_body(raw: bytes) -> str:
    """Decode a response body without ever raising on bad bytes."""
    return raw.decode("utf-8", errors="replace")


def shorten(text: object) -> str:
    """Collapse whitespace and truncate, keeping CSV cells single-line and bounded."""
    cleaned = " ".join(str(text).split())
    return cleaned[:MAX_ERROR_CHARS]


def describe_error(exc: BaseException) -> str:
    """Map a transport failure to a short, stable, non-sensitive label."""
    if isinstance(exc, urllib.error.URLError):
        reason = exc.reason
        if isinstance(reason, (socket.timeout, TimeoutError)):
            return "timeout"
        if isinstance(reason, socket.gaierror):
            return f"dns: {shorten(reason)}"
        if isinstance(reason, ConnectionRefusedError):
            return "connection refused"
        return f"network: {shorten(reason)}"
    if isinstance(exc, (socket.timeout, TimeoutError)):
        return "timeout"
    if isinstance(exc, ConnectionRefusedError):
        return "connection refused"
    if isinstance(exc, ConnectionResetError):
        return "connection reset"
    return shorten(f"{type(exc).__name__}: {exc}")


# ---------------------------------------------------------------------------
# Probing
# ---------------------------------------------------------------------------
def http_get(url: str, timeout: float) -> tuple[int | None, float, str, str]:
    """Perform exactly one GET and never raise.

    Returns (http_status or None, latency_ms, body_text, transport_error).
    A non-2xx response is a measurement, not an error: the status code and body
    are returned so the CSV records what the server actually said.
    """
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
            # No keep-alive: every probe must exercise a fresh connection, so a
            # dead target cannot be masked by a pooled socket.
            "Connection": "close",
        },
        method="GET",
    )
    started_ns = time.monotonic_ns()
    try:
        with OPENER.open(request, timeout=timeout) as response:
            status = int(response.status)
            body = response.read()
        return status, elapsed_ms(started_ns), decode_body(body), ""
    except urllib.error.HTTPError as exc:
        try:
            body = exc.read()
        except Exception:  # noqa: BLE001 - a broken error body must not stop the run
            body = b""
        return int(exc.code), elapsed_ms(started_ns), decode_body(body), ""
    except Exception as exc:  # noqa: BLE001 - DNS, refused, reset, timeout, TLS...
        return None, elapsed_ms(started_ns), "", describe_error(exc)


def parse_json_object(body: str) -> tuple[dict | None, str]:
    """Parse a JSON object body, returning (payload, error_label)."""
    if not body.strip():
        return None, "empty body"
    try:
        payload = json.loads(body)
    except json.JSONDecodeError as exc:
        return None, f"invalid json: {shorten(exc)}"
    if not isinstance(payload, dict):
        return None, "invalid json: not an object"
    return payload, ""


def evaluate_health(status: int | None, body: str, transport_error: str) -> tuple[bool, str, str]:
    """Decide whether one health probe succeeded.

    Success requires HTTP 200 *and* a JSON object whose status field is exactly
    "healthy". A 200 with the wrong body is a failure, not a pass.
    """
    if transport_error:
        return False, "", transport_error

    payload, json_error = parse_json_object(body)
    reported = ""
    if payload is not None:
        value = payload.get("status")
        reported = value if isinstance(value, str) else ""

    if status != 200:
        return False, reported, f"http {status}"
    if json_error:
        return False, reported, json_error
    if reported != HEALTHY_STATUS:
        return False, reported, (f"status={reported!r}" if reported else "missing status")
    return True, reported, ""


def evaluate_version(status: int | None, body: str, transport_error: str) -> tuple[bool, str, str]:
    """Decide whether one version probe succeeded.

    Success requires HTTP 200 *and* a JSON object with a nonempty version
    string. A version failure never counts towards health availability.
    """
    if transport_error:
        return False, "", transport_error

    payload, json_error = parse_json_object(body)
    reported = ""
    if payload is not None:
        value = payload.get("version")
        reported = value.strip() if isinstance(value, str) else ""

    if status != 200:
        return False, reported, f"http {status}"
    if json_error:
        return False, reported, json_error
    if not reported:
        return False, "", "missing version"
    return True, reported, ""


# ---------------------------------------------------------------------------
# Aggregation
# ---------------------------------------------------------------------------
class Stats:
    """Running aggregates for one measurement run.

    Deliberately keeps no per-probe list: a multi-hour demonstration run must
    not grow memory with every sample.
    """

    def __init__(self) -> None:
        self.health_total = 0
        self.health_ok_count = 0
        self.version_total = 0
        self.version_ok_count = 0
        self.versions: Counter = Counter()
        self.latency_min: float | None = None
        self.latency_max: float | None = None
        self.latency_sum = 0.0
        self.current_streak = 0
        self.longest_streak = 0

    def record(self, health_ok: bool, health_latency_ms: float, version_ok: bool, reported_version: str) -> None:
        self.health_total += 1
        if health_ok:
            self.health_ok_count += 1
            self.current_streak = 0
            self.latency_sum += health_latency_ms
            if self.latency_min is None or health_latency_ms < self.latency_min:
                self.latency_min = health_latency_ms
            if self.latency_max is None or health_latency_ms > self.latency_max:
                self.latency_max = health_latency_ms
        else:
            self.current_streak += 1
            if self.current_streak > self.longest_streak:
                self.longest_streak = self.current_streak

        # Version probes are counted separately: a version failure must never
        # be reported as reduced health availability, and vice versa.
        self.version_total += 1
        if version_ok:
            self.version_ok_count += 1
            self.versions[reported_version] += 1

    @property
    def health_failed(self) -> int:
        return self.health_total - self.health_ok_count

    @property
    def version_failed(self) -> int:
        return self.version_total - self.version_ok_count

    def health_rate(self) -> float:
        if not self.health_total:
            return 0.0
        return 100.0 * self.health_ok_count / self.health_total

    def latency_average(self) -> float | None:
        if not self.health_ok_count:
            return None
        return self.latency_sum / self.health_ok_count


def print_summary(
    *,
    stats: Stats,
    args: argparse.Namespace,
    base_url: str,
    csv_path: Path,
    started_at: str,
    ended_at: str,
    wall_seconds: float,
    interrupted: bool,
) -> None:
    rule = "-" * 68
    print("")
    print(rule)
    print("Availability summary" + ("  (interrupted by user)" if interrupted else ""))
    print(rule)
    print(f"  target                 : {base_url}")
    print(f"  run label              : {args.label or '(none)'}")
    print(f"  started (UTC)          : {started_at}")
    print(f"  ended (UTC)            : {ended_at}")
    print(f"  wall duration          : {wall_seconds:.1f} s")
    print(f"  probes                 : {stats.health_total}  (interval {args.interval:g}s, timeout {args.timeout:g}s)")
    print("")
    print(f"  health probes          : {stats.health_total}")
    print(f"    successful           : {stats.health_ok_count}")
    print(f"    failed               : {stats.health_failed}")
    print(f"    observed success     : {stats.health_rate():.2f} %")
    print("")
    print(f"  version probes         : {stats.version_total}")
    print(f"    successful           : {stats.version_ok_count}")
    print(f"    failed               : {stats.version_failed}")
    if stats.versions:
        seen = ", ".join(f"{name} x{count}" for name, count in sorted(stats.versions.items()))
        print(f"    versions reported    : {seen}")
    else:
        print("    versions reported    : (none)")
    print("")
    average = stats.latency_average()
    if average is None:
        print("  health latency         : no successful health probe, nothing to report")
    else:
        print("  health latency (ms, successful probes only)")
        print(f"    min / avg / max      : {stats.latency_min:.2f} / {average:.2f} / {stats.latency_max:.2f}")
    print(f"  longest failure streak : {stats.longest_streak} consecutive health probe(s)")
    print(f"  csv                    : {csv_path}")
    print(rule)
    print("  Note: the success percentage covers only the probes actually sent.")
    print("  It does not prove the service was continuously available between")
    print("  samples, and an outage shorter than the probe interval can be missed.")
    print(rule)


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def default_csv_path() -> Path:
    """Evidence goes to a git-ignored module-local directory next to this script."""
    return Path(__file__).resolve().parent / "evidence" / f"availability-{compact_utc_stamp()}.csv"


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="measure_availability.py",
        description="Continuously probe CampusEvents /health and /version and record CSV evidence.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--base-url",
        default=DEFAULT_BASE_URL,
        metavar="URL",
        help="scheme, host and optional port of the deployment to measure",
    )
    parser.add_argument(
        "--interval",
        type=float,
        default=DEFAULT_INTERVAL_SECONDS,
        metavar="SECONDS",
        help=(
            "target sampling cadence: the probe's own duration is subtracted, so a "
            "cycle starts every N seconds when the probes are faster than that, and "
            "back-to-back when they are not"
        ),
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=DEFAULT_TIMEOUT_SECONDS,
        metavar="SECONDS",
        help=(
            "socket-operation timeout passed to urllib (connect/read), not a "
            "guaranteed total deadline for the request"
        ),
    )
    parser.add_argument(
        "--duration",
        type=float,
        default=None,
        metavar="SECONDS",
        help="stop after this many seconds; omit to run until Ctrl+C",
    )
    parser.add_argument(
        "--csv",
        default=None,
        metavar="PATH",
        help="CSV output path (default: scripts/evidence/availability-<UTC>.csv)",
    )
    parser.add_argument(
        "--label",
        default="",
        metavar="TEXT",
        help="optional run label written to every CSV row, e.g. v2-during-deploy",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="suppress the per-probe status line (the summary is still printed)",
    )

    args = parser.parse_args(argv)

    if not args.base_url.startswith(("http://", "https://")):
        parser.error("--base-url must start with http:// or https://")
    if args.interval <= 0:
        parser.error("--interval must be greater than 0")
    if args.timeout <= 0:
        parser.error("--timeout must be greater than 0")
    if args.duration is not None and args.duration <= 0:
        parser.error("--duration must be greater than 0")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    base_url = args.base_url.rstrip("/")
    health_url = f"{base_url}/health"
    version_url = f"{base_url}/version"

    csv_path = Path(args.csv).expanduser() if args.csv else default_csv_path()
    try:
        csv_path.parent.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        print(f"error: cannot create output directory {csv_path.parent}: {exc}", file=sys.stderr)
        return 2

    stats = Stats()
    started_at = utc_timestamp()
    start_monotonic = time.monotonic()
    duration_text = "until Ctrl+C" if args.duration is None else f"{args.duration:g}s"

    print("ReleaseGuard availability probe")
    print(f"  target    : {base_url}")
    print(f"  endpoints : GET {health_url}  and  GET {version_url}")
    print(f"  interval  : {args.interval:g}s   timeout: {args.timeout:g}s   duration: {duration_text}")
    print(f"  label     : {args.label or '(none)'}")
    print(f"  csv       : {csv_path}")
    print("  Ctrl+C stops the run cleanly and prints the summary.")
    print("")

    sequence = 0
    interrupted = False
    try:
        with csv_path.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.writer(handle)
            writer.writerow(CSV_HEADER)
            handle.flush()

            try:
                while True:
                    probe_started = time.monotonic()
                    sequence += 1
                    timestamp = utc_timestamp()

                    health_status, health_latency, health_body, health_transport = http_get(health_url, args.timeout)
                    health_ok, health_reported, health_error = evaluate_health(
                        health_status, health_body, health_transport
                    )

                    version_status, version_latency, version_body, version_transport = http_get(version_url, args.timeout)
                    version_ok, version_reported, version_error = evaluate_version(
                        version_status, version_body, version_transport
                    )

                    writer.writerow(
                        [
                            args.label,
                            timestamp,
                            sequence,
                            "" if health_status is None else health_status,
                            f"{health_latency:.2f}",
                            health_reported,
                            "true" if health_ok else "false",
                            health_error,
                            "" if version_status is None else version_status,
                            f"{version_latency:.2f}",
                            version_reported,
                            "true" if version_ok else "false",
                            version_error,
                        ]
                    )
                    # Flushed per row so evidence survives an abrupt kill of the
                    # terminal, not just a clean exit.
                    handle.flush()

                    stats.record(health_ok, health_latency, version_ok, version_reported)

                    if not args.quiet:
                        health_code = "-" if health_status is None else str(health_status)
                        version_code = "-" if version_status is None else str(version_status)
                        health_part = (
                            f"health {health_code:>3} {health_latency:8.2f}ms {'ok  ' if health_ok else 'FAIL'}"
                        )
                        if not health_ok:
                            health_part += f" ({health_error})"
                        version_part = (
                            f"version {version_code:>3} {version_latency:8.2f}ms "
                            f"{'ok  ' if version_ok else 'FAIL'} {version_reported or '-'}"
                        )
                        if not version_ok:
                            version_part += f" ({version_error})"
                        print(
                            f"#{sequence:05d} {timestamp}  {health_part}  |  {version_part}  "
                            f"|  health up {stats.health_rate():6.2f}% of {stats.health_total}",
                            flush=True,
                        )

                    if args.duration is not None and (time.monotonic() - start_monotonic) >= args.duration:
                        break

                    # Keep the cadence honest: subtract the time the probes took
                    # instead of sleeping a fixed interval on top of them.
                    remaining = args.interval - (time.monotonic() - probe_started)
                    if remaining > 0:
                        time.sleep(remaining)
            except KeyboardInterrupt:
                interrupted = True
                print("", file=sys.stderr)
                print("Interrupted - closing the CSV and printing the summary.", file=sys.stderr)
    except OSError as exc:
        print(f"error: cannot write {csv_path}: {exc}", file=sys.stderr)
        return 2

    print_summary(
        stats=stats,
        args=args,
        base_url=base_url,
        csv_path=csv_path,
        started_at=started_at,
        ended_at=utc_timestamp(),
        wall_seconds=time.monotonic() - start_monotonic,
        interrupted=interrupted,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
