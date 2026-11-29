# Failure drills and postmortems

M13 is done when three real failures have been caused on purpose, watched, and written up,
and one load test has a before/after number. Each drill below says how to break the site,
what to watch, and what to write down. Each write-up goes in its own file in this folder.

Run the drills only after [monitoring](../monitoring.md) is set up, with the dashboard open.
Detection is half of what's being tested. Run them on the server at a quiet time, or on a
local `docker compose up` stack if you'd rather not touch production (the local stack has no
Grafana agent, so "detection" means `docker compose logs` and `/readyz`). Note the time at each
step: the write-up is a timeline.

## Drill 1: the database dies mid-request

```bash
# On the server, in /opt/trip-mapper. Start an import of ~50 photos in the browser first.
date -u; docker compose kill db        # SIGKILL, not a clean stop: a crash
# Watch for 3 minutes: the site in the browser, /readyz, the dashboard.
date -u; docker compose start db
```

Record:
- What the browser showed during the outage: error pages, spinners, failed uploads.
- How long until ApiNotReady fired, and whether it reached your phone.
- Whether `/healthz` stayed up. It should, so Docker didn't restart the API.
- After the restart: did the import finish on its own? Any photos stuck as `processing`? Any
  errors in the worker logs about jobs (`| json | level="warning"`)?
- Recovery time: from `start db` to the first successful page load.

## Drill 2: the worker dies mid-import

```bash
# Start an import of ~100 photos, wait until about half are processed.
date -u; docker compose kill worker
# Wait 10 minutes. The leases of the jobs it held run out after 5 minutes (app/jobs.py).
date -u; docker compose start worker
```

Record:
- What the import page showed while the worker was down.
- When WorkerBacklog fired (expected: about 10 minutes after the kill), and the oldest-job
  panel's shape.
- After the restart: did every photo finish? Were any processed twice? Check the job attempts:
  `docker compose exec db psql -U trips -c "select kind, status, attempts from jobs where attempts > 1"`.
  Jobs the dead worker held should show attempt 2, and no duplicate photos.
- Did `restart: unless-stopped` matter? `kill` stops a container without restarting it. A real
  crash (OOM) would restart it: try `docker compose exec worker kill 1` too.

## Drill 3: a broken config is deployed

```bash
# A wrong bucket name: the app starts, but can't store or show photos.
cp .env .env.good
sed -i 's/^S3_BUCKET=.*/S3_BUCKET=does-not-exist-trip-mapper/' .env
date -u; docker compose up -d api worker
# Watch for 5 minutes, then roll back:
date -u; cp .env.good .env && docker compose up -d api worker
```

Record:
- Did the API even start? `setup_bucket` checks the bucket at startup, so it should refuse and
  restart in a loop. Was that visible, and how?
- What users saw: Caddy's 502 page, or an error from the app.
- Which alert fired first (ApiNotReady, NoMetrics, ServerErrors), and how long it took.
- Time to roll back, and what would have caught it before deploying. (A check in `deploy.sh`
  that waits for `/readyz`?)

Optional, on a local stack only: fill the disk (`fallocate -l <size> /bigfile` until near full)
and see whether DiskFilling fires before Postgres stops accepting writes.

## Load test

```bash
brew install k6
k6 run -e BASE_URL=https://tripmapper-jw.duckdns.org scripts/load/browse.js
```

It ramps from 5 to 15 to 30 simultaneous guests browsing the demo trip. Note the p95 of
`http_req_duration{kind:api}` at each step, and the step where it degrades. Then find out why
from the dashboard (CPU? database? one slow route?), fix it, and run it again. Record before
and after in [performance.md](../performance.md).

## Write-up template

Copy into `docs/postmortems/YYYY-MM-DD-<short-name>.md`:

```markdown
# <What broke>

**Date:** · **Duration:** (start to recovered) · **Detected after:** · **Detected by:** (alert / me / a user)

## Summary
Two sentences: what happened, and what users saw.

## Timeline (UTC)
- hh:mm what was done, or what happened

## What users saw

## What monitoring showed
Which alert fired and when, the dashboard panels that showed it, or what didn't show it at all.

## Why
The actual cause, as far down as it goes.

## What changed
Code, config, alerts or runbooks changed because of this, with links. "Nothing" is an answer
if it was handled well, but say why.
```
