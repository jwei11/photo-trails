#!/bin/sh
# The only thing CI's deploy key can run on this server. Its line in
# /root/.ssh/authorized_keys forces this script whatever command is sent:
#   command="/opt/trip-mapper/deploy-from-ci.sh",no-port-forwarding,no-agent-forwarding,no-X11-forwarding,no-pty ssh-ed25519 AAAA... ci-deploy
# The "command" CI sends is just a commit SHA, checked here before it's used.
set -eu
sha="${SSH_ORIGINAL_COMMAND:-}"
case "$sha" in
  *[!0-9a-f]*|"") echo "expected a full commit sha" >&2; exit 2 ;;
esac
[ "${#sha}" -eq 40 ] || { echo "expected a full commit sha" >&2; exit 2; }
# One deploy at a time, even if a manual one is running.
exec flock /opt/trip-mapper/.deploy.lock /opt/trip-mapper/deploy.sh "$sha"
