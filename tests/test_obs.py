"""Observability (M13): JSON logs with request ids that follow a photo into the worker,
metrics labelled by route template, the queue as metrics, and liveness vs readiness."""
import io
import json
import logging

import pytest
from fastapi.testclient import TestClient
from prometheus_client import REGISTRY
from sqlalchemy import text

from app import main, obs, worker
from app.db import engine
from tests.test_imports import describe, put, start_import
from tests.test_worker import photo


def captured(logger_names=("",)):
    """Collect JSON log lines, formatted as production formats them."""
    stream = io.StringIO()
    handler = logging.StreamHandler(stream)
    handler.setFormatter(obs.JsonFormatter())
    loggers = [logging.getLogger(n) for n in logger_names]
    root = logging.getLogger()
    level = root.level
    root.setLevel(logging.INFO)  # as the app sets it, whatever other tests changed
    for lg in loggers:
        lg.addHandler(handler)

    def lines():
        root.setLevel(level)
        for lg in loggers:
            lg.removeHandler(handler)
        return [json.loads(line) for line in stream.getvalue().splitlines()]

    return lines


# ---- Without a database ---------------------------------------------------------------

def test_a_log_line_is_one_json_object_with_its_context_and_fields():
    lines = captured()
    log = logging.getLogger("test")
    token = obs.request_id.set("abc123def456")
    try:
        log.warning("job %s failed", 7, extra={"fields": {"kind": "process_photo", "attempt": 2}})
    finally:
        obs.request_id.reset(token)
    log.warning("no request here")

    first, second = lines()
    assert first["msg"] == "job 7 failed" and first["level"] == "warning"
    assert first["request_id"] == "abc123def456"
    assert first["kind"] == "process_photo" and first["attempt"] == 2
    assert "request_id" not in second


def test_an_incoming_request_id_is_kept_only_if_it_looks_like_one():
    assert obs.new_request_id("3f9c0a1b-2d4e-5f60") == "3f9c0a1b-2d4e-5f60"
    for bad in (None, "", "short", "has spaces in it", 'quote"injection', "x" * 65):
        made = obs.new_request_id(bad)
        assert made != bad and len(made) == 16


def sample(name, **labels):
    return REGISTRY.get_sample_value(name, labels) or 0


@pytest.fixture
def web(tmp_path, monkeypatch):
    """The app with a fake frontend build and no database. Signed-out API calls are refused
    with a 401 before any query, which is enough to see requests counted and logged."""
    dist = tmp_path / "dist"
    dist.mkdir()
    (dist / "index.html").write_text("<div id=root></div>")
    monkeypatch.setattr(main, "FRONTEND_DIST", dist)
    return TestClient(main.app)  # not entered as a context, so startup (bucket setup) is skipped


def test_every_response_has_a_request_id_and_a_given_one_is_echoed(web):
    assert len(web.get("/api/trips").headers["x-request-id"]) == 16
    res = web.get("/api/trips", headers={"X-Request-ID": "trace-0001-from-proxy"})
    assert res.headers["x-request-id"] == "trace-0001-from-proxy"


def test_requests_are_counted_by_route_template_not_raw_path(web):
    route = "/api/trips/{trip_id}"
    before = sample("http_requests_total", method="GET", route=route, status="401")
    for trip in ("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"):
        assert web.get(f"/api/trips/{trip}").status_code == 401
    assert sample("http_requests_total", method="GET", route=route, status="401") == before + 2
    assert sample("http_request_duration_seconds_count", method="GET", route=route) >= 2
    # Page URLs and unknown API paths share one label each, however many paths there are.
    pages = sample("http_requests_total", method="GET", route="frontend", status="200")
    unknown = sample("http_requests_total", method="GET", route="unmatched", status="404")
    web.get("/trips/anything")
    web.get("/settings")
    web.get("/api/no-such-thing")
    assert sample("http_requests_total", method="GET", route="frontend", status="200") == pages + 2
    assert sample("http_requests_total", method="GET", route="unmatched", status="404") == unknown + 1


def test_requests_are_logged_without_ip_addresses_and_probes_are_not_logged(web):
    lines = captured(("app.requests",))
    web.get("/healthz")
    web.get("/api/trips", headers={"X-Request-ID": "log-check-0001"})
    logged = lines()
    assert [(e["method"], e["route"], e["status"]) for e in logged] == [("GET", "/api/trips", 401)]
    assert logged[0]["request_id"] == "log-check-0001" and logged[0]["duration_ms"] >= 0
    assert "testclient" not in json.dumps(logged)  # the TestClient's client address


# ---- With the database ----------------------------------------------------------------

def test_a_photo_can_be_followed_from_the_request_into_the_worker(client):
    data = photo(10)
    imp = start_import(client, describe(data, name="a.jpg"))
    item = imp["items"][0]
    assert put(item, data).status_code == 200
    res = client.post(
        f"/api/imports/{imp['id']}/items/{item['id']}/complete", headers={"X-Request-ID": "follow-this-photo"}
    )
    assert res.status_code == 200
    with engine.connect() as conn:
        queued = conn.execute(
            text("SELECT payload->>'request_id' FROM jobs WHERE kind = 'process_photo'")
        ).scalar_one()
    assert queued == "follow-this-photo"

    lines = captured()
    ok_before = sample("job_duration_seconds_count", kind="process_photo", outcome="ok")
    done_before = sample("import_items_finished_total", outcome="done")
    worker.drain()
    done = [e for e in lines() if e.get("kind") == "process_photo" and e.get("outcome") == "ok"]
    assert len(done) == 1 and done[0]["request_id"] == "follow-this-photo" and done[0]["job_id"]
    assert sample("job_duration_seconds_count", kind="process_photo", outcome="ok") == ok_before + 1
    assert sample("import_items_finished_total", outcome="done") == done_before + 1


def test_the_queue_is_reported_from_the_jobs_table(client):
    with engine.begin() as conn:
        conn.execute(text("INSERT INTO jobs (kind, run_after) VALUES ('sweep', now() - interval '90 seconds')"))
    metrics = {m.name: m for m in obs.QueueCollector().collect()}
    assert metrics["jobs_query_up"].samples[0].value == 1
    by_status = {(s.labels["kind"], s.labels["status"]): s.value for s in metrics["jobs"].samples}
    assert by_status[("sweep", "queued")] >= 1
    assert 85 <= metrics["jobs_oldest_runnable_seconds"].samples[0].value <= 300


def test_liveness_checks_nothing_but_readiness_checks_database_and_storage(client, monkeypatch):
    assert client.get("/healthz").json() == {"status": "ok"}
    res = client.get("/readyz")
    assert res.status_code == 200
    assert res.json() == {"status": "ok", "checks": {"database": "ok", "storage": "ok"}}

    def unreachable(*_args, **_kwargs):
        raise ConnectionError("storage is down")

    monkeypatch.setattr("app.objects._internal", lambda: type("S3", (), {"head_bucket": unreachable})())
    res = client.get("/readyz")
    assert res.status_code == 503
    assert res.json()["checks"] == {"database": "ok", "storage": "ConnectionError"}
    assert client.get("/healthz").status_code == 200  # Docker mustn't restart the API for this
