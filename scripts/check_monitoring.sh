#!/bin/sh
# CI: the production compose file and the monitoring agent's config are valid. Alloy exits
# at startup on any config error (a typo'd attribute, a wrong component), so it's started
# for real with dummy endpoints and must still be running after a few seconds.
set -eu
cd "$(dirname "$0")/.."

docker compose --env-file deploy/.env.example -f deploy/compose.yaml --profile monitoring config -q
echo "deploy/compose.yaml: ok"

image=$(sed -n 's/^ *image: \(grafana\/alloy:.*\)$/\1/p' deploy/compose.yaml)
docker rm -f alloy-check > /dev/null 2>&1 || true
docker run -d --name alloy-check \
  -e MONITORING_INSTANCE=ci \
  -e GRAFANA_CLOUD_PROMETHEUS_URL=http://127.0.0.1:9/api/prom/push \
  -e GRAFANA_CLOUD_PROMETHEUS_USER=1 \
  -e GRAFANA_CLOUD_LOKI_URL=http://127.0.0.1:9/loki/api/v1/push \
  -e GRAFANA_CLOUD_LOKI_USER=1 \
  -e GRAFANA_CLOUD_TOKEN=ci \
  -v "$PWD/deploy/monitoring/config.alloy:/etc/alloy/config.alloy:ro" \
  -v /proc:/host/proc:ro -v /sys:/host/sys:ro -v /:/host/root:ro \
  -v /var/lib/docker/containers:/var/lib/docker/containers:ro \
  "$image" run --storage.path=/tmp/alloy /etc/alloy/config.alloy > /dev/null
sleep 8
if [ "$(docker inspect -f '{{.State.Running}}' alloy-check)" != true ]; then
  docker logs alloy-check
  echo "deploy/monitoring/config.alloy: Alloy didn't start" >&2
  exit 1
fi
docker rm -f alloy-check > /dev/null
echo "deploy/monitoring/config.alloy: ok"
