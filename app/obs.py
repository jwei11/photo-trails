"""Logs and metrics (M13): find out it's broken before users do, and follow one photo through.

Logs are one JSON object per line (LOG_FORMAT=json, as in Docker; plain text otherwise),
so a log store can filter on fields instead of parsing sentences. Every line written while
handling a request carries its request_id; a job started by that request carries it too,
so one upload can be followed from the API's `complete` call through the worker:

    docker compose logs api worker | grep '"request_id": "3f9c0a1b2d4e5f60"'

Metrics are Prometheus counters and histograms, served on their own port (METRICS_PORT)
rather than as an API route: the port isn't published and Caddy doesn't proxy it, so only
the scraper inside the compose network can read them. The API process also reports the
job queue, read from the jobs table at each scrape (the queue lives in Postgres, so any
process can see all of it).

Nothing here records email addresses, IP addresses, file names, or places: a log or
metric is copied to more places than the database is.
"""
import contextvars
import json
import logging
import os
import re
import secrets
import sys
from datetime import UTC, datetime

from prometheus_client import Counter, Histogram, start_http_server
from prometheus_client.core import REGISTRY, GaugeMetricFamily
from prometheus_client.registry import Collector

# The request (or the request that queued the job) this thread is working for.
request_id: contextvars.ContextVar[str | None] = contextvars.ContextVar("request_id", default=None)
job_id: contextvars.ContextVar[int | None] = contextvars.ContextVar("job_id", default=None)

# An id that came with the request (from a proxy, or a client retrying) is kept if it looks
# like one; anything else is replaced, so a log line can't be forged through a header.
_VALID_ID = re.compile(r"[A-Za-z0-9-]{8,64}")


def new_request_id(incoming: str | None = None) -> str:
    if incoming and _VALID_ID.fullmatch(incoming):
        return incoming
    return secrets.token_hex(8)


# ---- Logs -----------------------------------------------------------------------------

class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        entry = {
            "ts": datetime.fromtimestamp(record.created, UTC).isoformat(timespec="milliseconds"),
            "level": record.levelname.lower(),
            "logger": record.name,
            "thread": record.threadName,
            "msg": record.getMessage(),
        }
        if (rid := request_id.get()) is not None:
            entry["request_id"] = rid
        if (jid := job_id.get()) is not None:
            entry["job_id"] = jid
        # log.info("...", extra={"fields": {...}}) adds structured fields.
        entry.update(getattr(record, "fields", {}))
        if record.exc_info:
            entry["exc"] = self.formatException(record.exc_info)
        return json.dumps(entry, default=str)


def setup_logging() -> None:
    handler = logging.StreamHandler(sys.stdout)
    if os.environ.get("LOG_FORMAT", "text") == "json":
        handler.setFormatter(JsonFormatter())
    else:
        handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(threadName)s %(name)s %(message)s"))
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(logging.INFO)
    # Uvicorn's own messages (startup, errors) go through the same handler, so they're JSON too.
    for name in ("uvicorn", "uvicorn.error"):
        logging.getLogger(name).handlers[:] = []
        logging.getLogger(name).propagate = True
    # Our request log replaces uvicorn's access log, which records client IP addresses.
    logging.getLogger("uvicorn.access").disabled = True


# ---- Metrics --------------------------------------------------------------------------

REQUESTS = Counter(
    "http_requests_total", "HTTP requests handled, by route template and status code.",
    ["method", "route", "status"],
)
REQUEST_SECONDS = Histogram(
    "http_request_duration_seconds", "Time to handle a request, by route template.",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10),
)
JOB_SECONDS = Histogram(
    "job_duration_seconds", "Time to run one attempt of a job, by kind and outcome (ok, retry, gave_up).",
    ["kind", "outcome"],
    buckets=(0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60, 120),
)
IMPORT_OUTCOMES = Counter(
    "import_items_finished_total", "Imported files the worker finished, by outcome (done, duplicate, failed).",
    ["outcome"],
)


class QueueCollector(Collector):
    """The job queue as it is at scrape time. Queue depth growing without bound means the
    worker is down or can't keep up; the oldest runnable job's age says how long users wait."""

    def collect(self):
        from sqlalchemy import text

        from app.db import engine

        up = GaugeMetricFamily("jobs_query_up", "1 if the jobs table could be read at this scrape.")
        try:
            with engine.connect() as conn:
                rows = conn.execute(text("SELECT kind, status, count(*) AS n FROM jobs GROUP BY kind, status")).all()
                oldest = conn.execute(
                    text(
                        "SELECT coalesce(extract(epoch FROM now() - min(run_after)), 0) FROM jobs "
                        "WHERE status = 'queued' AND run_after <= now()"
                    )
                ).scalar_one()
        except Exception:  # noqa: BLE001 - the database being down is what this reports
            up.add_metric([], 0)
            yield up
            return
        up.add_metric([], 1)
        yield up
        by_status = GaugeMetricFamily("jobs", "Jobs in the queue table, by kind and status.", labels=["kind", "status"])
        for r in rows:
            by_status.add_metric([r.kind, r.status], r.n)
        yield by_status
        yield GaugeMetricFamily(
            "jobs_oldest_runnable_seconds", "Age of the oldest job that could run now but hasn't started.",
            value=float(oldest),
        )


_queue_registered = False


def start_metrics_server(*, with_queue: bool) -> None:
    """Serve /metrics on METRICS_PORT, if it's set. One process per container, so each
    container uses the same port."""
    global _queue_registered
    port = os.environ.get("METRICS_PORT")
    if not port:
        return
    if with_queue and not _queue_registered:
        REGISTRY.register(QueueCollector())
        _queue_registered = True
    start_http_server(int(port))
    logging.getLogger(__name__).info("metrics on port %s", port)
