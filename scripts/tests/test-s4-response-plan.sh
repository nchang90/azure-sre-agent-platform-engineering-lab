#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
source scripts/catalog.sh

log() { :; }
die() { echo "$*" >&2; exit 1; }

ENVIRONMENT=s4lab
SCENARIO=s4
RUNTIME_STACK=webapp
ENABLE_SERVICE_NOW_CONNECTOR=false
configure_catalog_scope
[[ "${RESPONSE_PLAN_NAMES[*]}" == "s4-orders-api-errors" ]]

python3 scripts/build-api.py incident-filter \
  recipes/azmon-lawappinsights/incident-platforms/azure-monitor/incident-filters/s4-orders-api-errors.yaml |
  jq -e '.id == "s4-orders-api-errors" and .incidentPlatform == "AzMonitor"
    and .handlingAgent == "alert-investigator"
    and .titleContains == "Orders API HTTP 5xx spike"
    and (.priorities | index("Sev1") != null)' >/dev/null

ENABLE_SERVICE_NOW_CONNECTOR=true
configure_catalog_scope
[[ "${RESPONSE_PLAN_NAMES[*]}" == "all-incidents" ]]

SCENARIO=s2
ENABLE_SERVICE_NOW_CONNECTOR=false
configure_catalog_scope
[[ "${RESPONSE_PLAN_NAMES[*]}" == "s2-orders-api-runtime" ]]

echo "S4 response plan checks passed."
