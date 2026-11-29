#!/bin/sh
# Point a DuckDNS name at an environment's server, after `terraform apply` (DuckDNS has no
# Terraform provider). Run from infra/prod or infra/staging:
#   DUCKDNS_TOKEN=... ../update_dns.sh tripmapper-jw-staging
# The token is on duckdns.org once signed in. It's read from the environment, so it's never
# in a file or in Terraform's state.
set -eu
name="${1:?usage: DUCKDNS_TOKEN=... ../update_dns.sh <duckdns subdomain>}"
ip=$(terraform output -raw ip)
result=$(curl -fsS "https://www.duckdns.org/update?domains=$name&token=${DUCKDNS_TOKEN:?set DUCKDNS_TOKEN}&ip=$ip")
[ "$result" = OK ] || { echo "DuckDNS said: $result" >&2; exit 1; }
echo "$name.duckdns.org -> $ip"
