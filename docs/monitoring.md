# Monitoring

The goal: find out it's broken before users do, and be able to say why afterwards.

## What's collected

| What | Where it comes from | Used for |
| --- | --- | --- |
| Requests, latency, status codes | API `/metrics` (port 9100, inside the compose network only), labelled by route template (`/api/trips/{trip_id}`) | Error rate, slow routes |
| Job queue: depth by kind and status, age of the oldest runnable job | Read from the `jobs` table at each scrape (`app/obs.py`, `QueueCollector`) | Is the worker keeping up? |
| Job time by kind and outcome (`ok`, `retry`, `gave_up`); imported files by outcome | Worker `/metrics` | Slow or failing processing |
| Readiness | `/readyz`, probed every 30s by the agent | API up but database or bucket unreachable |
| Disk, memory, CPU | The agent's built-in node exporter | The droplet itself |
| Logs | Every container's stdout, from Docker's log files | Errors, and following one request |

The app's logs are JSON, one object per line. Each request gets an id, returned as the
`X-Request-ID` header. It's on every line logged for that request, and every job the request
queues carries it too, so one upload can be followed from the API's `complete` call through the
worker. Logs never contain email addresses, IP addresses or file names. Uvicorn's access log,
which records client IPs, is turned off, and the app writes its own request log instead.

`/healthz` is liveness: Docker restarts the container if it fails, so it checks nothing but the
process. `/readyz` is readiness: it checks Postgres and the bucket, and a failure means "alert",
not "restart". Restarting the API wouldn't bring a database back.

## Setup (Grafana Cloud, free tier)

The agent, [Grafana Alloy](https://grafana.com/docs/alloy/), runs on the droplet as the `alloy`
service in `deploy/compose.yaml`. It's limited to 200 MB of memory and sends everything to
Grafana Cloud, where the dashboard and alerts live. The free tier covers this site
(10k metric series, 50 GB of logs, 14 days' retention).

1. Create a free account at grafana.com and a stack (choose a US East region, near the droplet).
2. On the stack's page, open **Prometheus → Details**. Note the remote write URL (ending in
   `/api/prom/push`) and the username, a number. Do the same for **Loki → Details** (URL ending
   in `/loki/api/v1/push`).
3. Under **Access Policies**, create a policy with `metrics:write`, `logs:write` and
   `rules:write`, then create a token for it.
4. On the server, add these to `/opt/trip-mapper/.env` (the template is in
   `deploy/.env.example`):
   ```
   COMPOSE_PROFILES=monitoring
   GRAFANA_CLOUD_PROMETHEUS_URL=...
   GRAFANA_CLOUD_PROMETHEUS_USER=...
   GRAFANA_CLOUD_LOKI_URL=...
   GRAFANA_CLOUD_LOKI_USER=...
   GRAFANA_CLOUD_TOKEN=glc_...
   ```
   Copy `deploy/monitoring/` to `/opt/trip-mapper/monitoring/`, then `docker compose up -d`.
   `docker compose logs alloy` should show no errors, and in Grafana, **Explore** should show
   `up{job="trip-mapper"}` within a minute.
5. **Dashboard:** in Grafana, go to **Dashboards → New → Import** and upload
   `deploy/monitoring/dashboard.json`. Pick the stack's Prometheus and Loki data sources.
6. **Alerts:** load `deploy/monitoring/alerts.yaml`, using the Prometheus URL without
   `/api/prom/push`:
   ```bash
   mimirtool rules load deploy/monitoring/alerts.yaml --address=https://prometheus-prod-XX.grafana.net/api/prom --id=<Prometheus user> --key=<token>
   ```
7. **To your phone:** install the Grafana IRM app (iOS and Android), sign in, and make it the
   contact point for alerts labelled `severity=page`. Labelled `email` goes to email. Then test
   it: `docker compose stop worker` on the server and upload a photo. WorkerBacklog should page
   about 10 minutes later (5 minutes of waiting, then 5 more for `for:`). Start the worker
   again afterwards.

## Following one request

Every API response has an `X-Request-ID` header (in the browser's network tab). In the
dashboard, paste it into the `request_id` box. The last panel then shows every line from the
API and the worker for that request, including the processing of the photo it queued. On the
server, without Grafana:

```bash
docker compose logs api worker | grep '"request_id": "<id>"'
```

## Alerts

| Alert | Fires when | Goes to |
| --- | --- | --- |
| WorkerBacklog | A job that could run has waited over 5 minutes, for 5 minutes | Phone |
| ApiNotReady | `/readyz` failing for 2 minutes | Phone |
| NoMetrics | Nothing from the API for 10 minutes (server or agent down) | Phone |
| ServerErrors | Over 5% of requests are 5xx for 10 minutes, with real traffic | Email |
| DiskFilling | Disk over 85% for 15 minutes | Email |

WorkerBacklog watches the age of the oldest job, not the queue's length. An import of 300 photos
queues 300 jobs, which is normal and clears in a few minutes. A job waiting five minutes means
users are waiting too.

Failure drills, the load test and postmortems: [postmortems/](postmortems/README.md).

### Tuning log

Record each time an alert fires: was it real, and what changed? An alert that fires when nothing
is wrong gets ignored, and then the real one is ignored too.

| Date | Alert | Real? | Change |
| --- | --- | --- | --- |
| | | | |
