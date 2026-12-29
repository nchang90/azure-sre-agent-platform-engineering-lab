#!/usr/bin/env bash
set -euo pipefail

environment="${1:?Usage: bash scripts/check-legacy-data-plane-state.sh ENVIRONMENT}"
[[ "$environment" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "Invalid environment: $environment" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
backend="$root/infra/terraform/backend/${environment}.backend.tfvars"
[[ -f "$backend" ]] || { echo "Missing backend configuration: $backend" >&2; exit 1; }

backend_value() {
  awk -F= -v key="$1" '$1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
    value = $2
    gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", value)
    print value
    exit
  }' "$backend"
}

account="$(backend_value storage_account_name)"
container="$(backend_value container_name)"
[[ -n "$account" && -n "$container" ]] || { echo "Backend storage account or container is missing." >&2; exit 1; }
key="${environment}_sreagent_data.tfstate"
storage_args=(--account-name "$account" --container-name "$container" --name "$key" --auth-mode key)
exists="$(az storage blob exists "${storage_args[@]}" --query exists -o tsv)"
case "$exists" in
  false) exit 0 ;;
  true) ;;
  *) echo "Could not determine whether legacy state exists: $key" >&2; exit 1 ;;
esac

state_file="$(mktemp "${TMPDIR:-/tmp}/sre-legacy-state.XXXXXXXX")"
trap 'rm -f "$state_file"' EXIT
az storage blob download "${storage_args[@]}" --file "$state_file" --no-progress -o none
jq -e '.version == 4 and (.resources | type == "array")' "$state_file" >/dev/null \
  || { echo "Invalid legacy Terraform state: $key" >&2; exit 1; }
if jq -e 'any(.resources[]; .mode == "managed")' "$state_file" >/dev/null; then
  echo "Legacy state $key still owns resources. Stop writers and reconcile ownership before deploying or destroying." >&2
  exit 1
fi
