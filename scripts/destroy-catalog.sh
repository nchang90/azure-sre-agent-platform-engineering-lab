#!/usr/bin/env bash
set -euo pipefail

mode="${1:?Usage: bash scripts/destroy-catalog.sh plan|apply|check ENVIRONMENT}"
environment="${2:?Missing environment}"
[[ "$environment" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "Invalid environment: $environment" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
data_plane="infra/terraform/components/data-plane"

bash scripts/check-legacy-data-plane-state.sh "$environment"
terraform -chdir="$data_plane" init -reconfigure -input=false -lockfile=readonly \
  -backend-config="../../backend/${environment}.backend.tfvars" \
  -backend-config="key=${environment}_sreagent_catalog.tfstate"

catalog_resources() {
  local state address
  state="$(terraform -chdir="$data_plane" state list)" || return $?
  while IFS= read -r address; do
    case "$address" in
      ""|sreagent_common_prompt.lab\[*|sreagent_skill.lab\[*|sreagent_knowledge_file.lab\[*|sreagent_repository.lab\[*|sreagent_repository.lab) ;;
      *) echo "Unexpected resource in catalog state: $address" >&2; return 1 ;;
    esac
  done <<<"$state"
  printf '%s' "$state"
}

case "$mode" in
  plan)
    state="$(catalog_resources)"
    if [[ -z "$state" ]]; then
      echo "has_catalog=false" >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
      exit 0
    fi
    inputs_dir="$(mktemp -d "${TMPDIR:-/tmp}/sre-catalog-inputs.XXXXXXXX")"
    inputs="$inputs_dir/inputs.tfvars.json"
    trap 'rm -rf "$inputs_dir"' EXIT
    env -u RUNTIME_STACK_OVERRIDE bash scripts/apply-extras.sh --data-plane-inputs "$environment" >"$inputs"
    terraform -chdir="$data_plane" plan -destroy -input=false -var-file="$inputs" -out=catalog-destroy.tfplan
    echo "has_catalog=true" >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
    ;;
  apply)
    catalog_resources >/dev/null
    terraform -chdir="$data_plane" apply -input=false catalog-destroy.tfplan
    ;;
  check)
    state="$(catalog_resources)"
    [[ -z "$state" ]] || { echo "Catalog state is not empty; refusing to destroy the agent." >&2; exit 1; }
    ;;
  *) echo "Invalid catalog destroy mode: $mode" >&2; exit 1 ;;
esac
