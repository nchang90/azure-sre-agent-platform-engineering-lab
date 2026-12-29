#!/usr/bin/env bash
set -euo pipefail

log() { echo "[INFO]  $*"; }
ok()  { echo "[OK]    $*"; }
die() { echo "[ERROR] $*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

MODE=full
case "${1:-}" in
  --data-plane-plan) MODE=catalog-plan; shift ;;
  --infrastructure-only) MODE=infrastructure; shift ;;
  --finish) MODE=finish; shift ;;
esac
ENVIRONMENT="${1:?Usage: bash scripts/deploy.sh [--data-plane-plan|--infrastructure-only|--finish] ENVIRONMENT [PLAN_FILE]}"
PLAN_FILE="${2:-tfplan}"
TF_OUT=""

read_tf() { jq -r ".${1}.value // empty" <<<"$TF_OUT"; }

data_plane_catalog() {
  local mode="$1" state address result
  local data_plane="infra/terraform/components/data-plane"
  [[ "$ENVIRONMENT" =~ ^[a-zA-Z0-9_-]+$ ]] || die "Invalid data-plane environment: $ENVIRONMENT"
  bash "$SCRIPT_DIR/check-legacy-data-plane-state.sh" "$ENVIRONMENT"

  CATALOG_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sre-catalog.XXXXXXXX")"
  CATALOG_INPUTS="$CATALOG_TMP_DIR/inputs.tfvars.json"
  trap 'rm -rf "$CATALOG_TMP_DIR"' EXIT
  # Resolve the current deployed runtime, not an inherited override.
  env -u RUNTIME_STACK_OVERRIDE bash "$SCRIPT_DIR/apply-extras.sh" \
    --data-plane-inputs "$ENVIRONMENT" >"$CATALOG_INPUTS"
  terraform -chdir="$data_plane" init -reconfigure -input=false -lockfile=readonly \
    -backend-config="../../backend/${ENVIRONMENT}.backend.tfvars" \
    -backend-config="key=${ENVIRONMENT}_sreagent_catalog.tfstate"

  state="$(terraform -chdir="$data_plane" state list)"
  while IFS= read -r address; do
    case "$address" in
      ""|sreagent_common_prompt.lab\[*|sreagent_skill.lab\[*|sreagent_knowledge_file.lab\[*|sreagent_repository.lab\[*|sreagent_subagent.checkout_investigator\[*|sreagent_a2a_incoming_connection.checkout_platform\[*|sreagent_a2a_outgoing_connection.platform_checkout\[*) ;;
      *) die "Unexpected resource in catalog state: $address" ;;
    esac
  done <<<"$state"

  if [[ "$mode" == "plan" ]]; then
    terraform -chdir="$data_plane" plan -input=false -var-file="$CATALOG_INPUTS" -out=catalog.tfplan
    bash "$SCRIPT_DIR/check-catalog-creates.sh" "$data_plane" catalog.tfplan "$CATALOG_INPUTS"
  else
    set +e
    terraform -chdir="$data_plane" plan -input=false -detailed-exitcode -var-file="$CATALOG_INPUTS"
    result=$?
    set -e
    [[ "$result" -ne 2 ]] || die "Catalog state is not current. Review and apply a separate data-plane plan before deploying."
    [[ "$result" -eq 0 ]] || return "$result"
  fi
}

terraform_apply() {
  local output exit_code

  set +e
  output="$(terraform -chdir=infra/terraform/components apply -auto-approve "$PLAN_FILE" 2>&1)"
  exit_code=$?
  set -e
  echo "$output"

  [[ $exit_code -eq 0 ]] && return 0

  if grep -qi "workspace could not be found" <<<"$output"; then
    log "Terraform apply hit a transient workspace lookup issue; retrying once..."
    sleep 10
    terraform -chdir=infra/terraform/components apply -auto-approve "$PLAN_FILE"
  else
    return "$exit_code"
  fi
}

dump_aks_diagnostics() {
  kubectl get pods --namespace default -l app=checkout-api -o wide
  kubectl describe deployment/checkout-api --namespace default
  kubectl describe pods --namespace default -l app=checkout-api
}

deploy_aks_workload() {
  local aks_name agent_id resource_group
  aks_name="$(read_tf aks_name)"

  if [[ -z "$aks_name" ]]; then
    log "AKS stack is disabled; skipping AKS workload deployment."
    return 0
  fi

  agent_id="$(read_tf agent_id)"
  resource_group="$(cut -d/ -f5 <<<"$agent_id")"

  az aks get-credentials \
    --resource-group "$resource_group" \
    --name "$aks_name" \
    --admin \
    --overwrite-existing

  kubectl apply -f infra/k8s/checkout-api.yaml
  if ! kubectl rollout status deployment/checkout-api --namespace default --timeout=180s; then
    dump_aks_diagnostics
    die "The deployment failed; investigate the AKS alert through Azure SRE Agent."
  fi
  ok "checkout-api rolled out to $aks_name."
}

build_and_update_images() {
  local acr_name login_server orders_api conference_web change_lookup runtime_stack agent_id resource_group
  acr_name="$(read_tf acr_name)"

  if [[ -z "$acr_name" ]]; then
    log "Container Apps stack is disabled; skipping image build and app updates."
    return 0
  fi

  login_server="$(read_tf acr_login_server)"
  orders_api="$(read_tf orders_api_name)"
  conference_web="$(read_tf conference_web_name)"
  change_lookup="$(read_tf change_lookup_name)"
  runtime_stack="$(read_tf runtime_stack)"
  agent_id="$(read_tf agent_id)"
  resource_group="$(cut -d/ -f5 <<<"$agent_id")"

  log "Building images in ACR: $acr_name"

  case "$runtime_stack" in
    containerapps)
      az acr build --registry "$acr_name" --image orders-api:latest src/orders-api/
      az acr build --registry "$acr_name" --image change-lookup:latest src/change-lookup/
      az containerapp update --name "$orders_api" --resource-group "$resource_group" \
        --image "$login_server/orders-api:latest" --output none
      az containerapp update --name "$change_lookup" --resource-group "$resource_group" \
        --image "$login_server/change-lookup:latest" --output none
      ok "Container Apps updated."
      ;;
    webapp)
      az acr build --registry "$acr_name" --image conference-web:latest src/orders-api/
      az webapp restart --resource-group "$resource_group" --name "$conference_web"
      ok "App Service app restarted."
      ;;
    *)
      log "No image-based runtime update is required for $runtime_stack."
      ;;
  esac
}

if [[ "$MODE" == "catalog-plan" ]]; then
  data_plane_catalog plan
  exit
fi

if [[ "$MODE" != "finish" ]]; then
  bash "$SCRIPT_DIR/check-legacy-data-plane-state.sh" "$ENVIRONMENT"
  log "Applying Terraform plan for $ENVIRONMENT..."
  terraform_apply
fi
if [[ "$MODE" == "infrastructure" ]]; then
  exit
fi

data_plane_catalog check
TF_OUT="$(terraform -chdir=infra/terraform/components output -json)"
RUNTIME_STACK_OVERRIDE="$(read_tf runtime_stack)" bash "$SCRIPT_DIR/apply-extras.sh" "$ENVIRONMENT"
deploy_aks_workload
build_and_update_images
ok "Deployment completed for $ENVIRONMENT."
