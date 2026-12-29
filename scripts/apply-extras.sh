#!/usr/bin/env bash
set -euo pipefail

log()  { echo "[INFO]  $*"; }
ok()   { echo "[OK]    $*"; }
warn() { echo "[WARN]  $*"; }
die()  { echo "[ERROR] $*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sre-extras.XXXXXXXX")"
RESP="$TMP_DIR/resp.json"
trap 'rm -rf "$TMP_DIR"' EXIT

PYTHON="${PYTHON:-python3}"

# Step numbers are derived so inserting a step does not mean renumbering the rest.
STEP=0
STEP_TOTAL=4
step() { STEP=$((STEP + 1)); log "Step $STEP/$STEP_TOTAL: $*"; }

ENVIRONMENT=""
SCENARIO=""
TFVARS_FILE=""
AGENT_ID=""
AGENT_ENDPOINT=""
SCOPED_PROMPTS_JSON="[]"
SCOPED_SUBAGENTS_JSON="[]"
TOKEN=""
ENABLE_SERVICE_NOW_CONNECTOR="false"
AZD_S1=false
DATA_PLANE_INPUTS=false
S1_RESOURCE_GROUP=""
SERVICE_NOW_INSTANCE=""
SERVICE_NOW_USERNAME=""
SERVICE_NOW_PASSWORD=""

# shellcheck source=scripts/catalog.sh
source "$SCRIPT_DIR/catalog.sh"

usage() {
  cat <<'EOF'
Usage: bash scripts/apply-extras.sh ENVIRONMENT
       bash scripts/apply-extras.sh --azd
       bash scripts/apply-extras.sh --data-plane-inputs ENVIRONMENT

--azd checks the currently selected S1 azd environment without writing.
The azd post-provision hook manages the S1 guard, skill, investigator and task.

ENVIRONMENT selects matching Terraform files:
  infra/terraform/backend/ENVIRONMENT.backend.tfvars
  infra/terraform/environments/ENVIRONMENT.tfvars

Terraform manages prompts, skills, knowledge files and the repository.
Apply the data-plane catalog before registering the remaining script-managed
hooks, tools, subagents and response plans.

Examples:
  bash scripts/apply-extras.sh sbox
  bash scripts/apply-extras.sh demo
EOF
}

parse_args() {
  if [[ "${1:-}" == "--data-plane-inputs" ]]; then
    [[ $# -eq 2 && -n "$2" ]] || die "Usage: bash scripts/apply-extras.sh --data-plane-inputs ENVIRONMENT"
    DATA_PLANE_INPUTS=true
    ENVIRONMENT="$2"
    return
  fi
  [[ $# -eq 1 ]] || die "Specify an environment, --azd, or --help."
  case "${1:-}" in
    "") die "Specify an environment, --azd, or --help." ;;
    -h|--help) usage; exit 0 ;;
    --azd) AZD_S1=true ;;
    -*) die "Unknown option: $1" ;;
    *) ENVIRONMENT="$1" ;;
  esac
}

load_context_from_azd() {
  local agent subscription current_subscription agent_json
  command -v azd >/dev/null || die "azd not found"
  AGENT_ID="$(azd env get-value SRE_AGENT_ID)" || die "SRE_AGENT_ID missing from the selected azd environment"
  S1_RESOURCE_GROUP="$(azd env get-value AZURE_RESOURCE_GROUP)" || die "AZURE_RESOURCE_GROUP missing from the selected azd environment"
  subscription="$(azd env get-value AZURE_SUBSCRIPTION_ID)" || die "AZURE_SUBSCRIPTION_ID missing from the selected azd environment"
  [[ -n "$AGENT_ID" && -n "$S1_RESOURCE_GROUP" && -n "$subscription" ]] || die "The azd environment is missing S1 outputs; run azd provision first."
  current_subscription="$(az account show --query id -o tsv)" || die "Could not read the selected Azure CLI subscription"
  [[ "$(printf '%s' "$subscription" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$current_subscription" | tr '[:upper:]' '[:lower:]')" ]] || die "Azure CLI and azd subscriptions differ; select the azd subscription first."
  agent_json="$(az resource show --ids "$AGENT_ID" -o json)" || die "Could not read the azd SRE Agent"
  agent="$(jq -r '.id // empty' <<<"$agent_json")"
  [[ "$(printf '%s' "$agent" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$AGENT_ID" | tr '[:upper:]' '[:lower:]')" ]] || die "Resolved agent ID does not match the azd output."
  jq -e --arg rg "$S1_RESOURCE_GROUP" --arg sub "$subscription" '
    (.resourceGroup | ascii_downcase) == ($rg | ascii_downcase) and
    (.id | ascii_downcase | startswith(("/subscriptions/" + $sub + "/resourcegroups/" + $rg + "/providers/microsoft.app/agents/") | ascii_downcase)) and
    (.properties.actionConfiguration.accessLevel | ascii_downcase) == "low" and
    (.properties.actionConfiguration.mode | ascii_downcase) == "review"
  ' <<<"$agent_json" >/dev/null || die "S1 requires the azd resource group and an agent with Low access and Review mode."
  AGENT_ENDPOINT="$(jq -r '.properties.agentEndpoint // empty' <<<"$agent_json")"
  AGENT_ENDPOINT="${AGENT_ENDPOINT%/}"
  [[ "$AGENT_ENDPOINT" == https://*.azuresre.ai ]] || die "Invalid or missing SRE Agent endpoint."
}

require_tools() {
  command -v jq >/dev/null || die "jq not found"
  command -v "$PYTHON" >/dev/null || die "Python not found: $PYTHON"
}

tfvar() {
  local key="$1"
  awk -F= -v key="$key" '
    $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
      value = $2
      sub(/[[:space:]]*#.*/, "", value)
      gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", value)
      print value
      exit
    }
  ' "$TFVARS_FILE"
}

tfvar_bool() {
  local key="$1" default_value="$2" value
  value="$(tfvar "$key")"
  value="${value:-$default_value}"
  printf '%s\n' "$value" | tr '[:upper:]' '[:lower:]'
}

resolve_runtime_stack() {
  local scenario="$1" runtime

  if [[ -n "${RUNTIME_STACK_OVERRIDE:-}" ]]; then
    printf '%s\n' "$RUNTIME_STACK_OVERRIDE"
    return
  fi

  runtime="$(terraform -chdir=infra/terraform/components output -raw runtime_stack 2>/dev/null | tr -d '\r' || true)"
  if [[ "$runtime" == "webapp" || "$runtime" == "containerapps" || "$runtime" == "aks" || "$runtime" == "none" ]]; then
    printf '%s\n' "$runtime"
    return
  fi
  scenario_runtime "$scenario" \
    || die "Unsupported scenario '$scenario' in $TFVARS_FILE. Expected one of: $ALL_SCENARIOS"
}

configure_environment() {
  local backend_file="backend/${ENVIRONMENT}.backend.tfvars"
  TFVARS_FILE="infra/terraform/environments/${ENVIRONMENT}.tfvars"

  [[ -f "infra/terraform/${backend_file}" ]] || die "Missing Terraform backend config: infra/terraform/${backend_file}"
  [[ -f "$TFVARS_FILE" ]] || die "Missing Terraform environment tfvars: $TFVARS_FILE"

  log "Selecting Terraform environment: $ENVIRONMENT"
  SCENARIO="$(tfvar scenario | tr '[:upper:]' '[:lower:]')"
  [[ -n "$SCENARIO" ]] || die "scenario is required in $TFVARS_FILE (expected $ALL_SCENARIOS)."
  terraform -chdir=infra/terraform/components init -reconfigure -backend-config="../$backend_file" >/dev/null
  RUNTIME_STACK="$(resolve_runtime_stack "$SCENARIO")"
  case "$RUNTIME_STACK" in
    containerapps|aks|webapp|none) ;;
    *) die "Unsupported runtime stack override: $RUNTIME_STACK" ;;
  esac
  ENABLE_SERVICE_NOW_CONNECTOR="$(tfvar_bool enable_service_now_connector false)"
  SERVICE_NOW_INSTANCE="$(tfvar service_now_instance)"
  SERVICE_NOW_USERNAME="$(tfvar service_now_username)"
  # .servicenow.env ships SERVICENOW_PASS; accept it alongside the older names.
  SERVICE_NOW_PASSWORD="${TF_VAR_service_now_password:-${SERVICENOW_PASSWORD:-${SERVICENOW_PASS:-}}}"

  # PythonTool placeholders use the unseparated names. Prefer values from a
  # locally sourced .servicenow.env, otherwise reuse the non-secret tfvars.
  SERVICENOW_URL="${SERVICENOW_URL:-$SERVICE_NOW_INSTANCE}"
  SERVICENOW_USER="${SERVICENOW_USER:-$SERVICE_NOW_USERNAME}"
  SERVICENOW_PASS="${SERVICENOW_PASS:-$SERVICE_NOW_PASSWORD}"
  export SERVICENOW_URL SERVICENOW_USER SERVICENOW_PASS

  log "Detected scenario scope: $SCENARIO"
  case "$RUNTIME_STACK" in
    none) log "Detected runtime scope: none (monitoring-only mode)" ;;
    containerapps) log "Detected runtime scope: Container Apps" ;;
    aks) log "Detected runtime scope: AKS" ;;
    webapp) log "Detected runtime scope: App Service" ;;
  esac
}

load_context_from_terraform() {
  log "Loading Terraform outputs..."
  local tf_out tf_err endpoint
  tf_err="$TMP_DIR/terraform-output.err"
  tf_out="$(terraform -chdir=infra/terraform/components output -json 2>"$tf_err" || true)"
  [[ -n "$tf_out" ]] || die "Terraform outputs missing. Run terraform apply for this environment first. Details: $(tr '\n' ' ' <"$tf_err")"

  AGENT_ID="$(jq -r '.agent_id.value // empty' <<<"$tf_out")"
  [[ -n "$AGENT_ID" ]] || die "agent_id missing from Terraform outputs"

  endpoint="$(az resource show --ids "$AGENT_ID" --query properties.agentEndpoint -o tsv 2>/dev/null | tr -d '\r')"
  AGENT_ENDPOINT="${endpoint%/}"
  [[ -n "$AGENT_ENDPOINT" ]] || die "Could not resolve agent endpoint"
}

api() {
  local method="$1" path="$2"; shift 2
  curl -s -o "$RESP" -w "%{http_code}" --connect-timeout 15 --max-time 60 \
    -X "$method" "${AGENT_ENDPOINT}${path}" \
    -H "Authorization: Bearer $TOKEN" \
    "$@" || echo "000"
}

response_summary() {
  if [[ -s "$RESP" ]]; then
    tr '\n' ' ' <"$RESP" | cut -c1-500
  else
    echo "empty response body"
  fi
}

is_success_http() {
  case "$1" in
    200|201|202|204|409) return 0 ;;
    *) return 1 ;;
  esac
}

report_result() {
  local code="$1" success="$2" failure="$3"
  if is_success_http "$code"; then
    ok "  $success"
  else
    warn "  $failure returned HTTP $code: $(response_summary)"
  fi
}

auth() {
  TOKEN="$(az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv 2>/dev/null)" \
    || die "Failed to get access token — run 'az login' first"
  [[ -n "$TOKEN" ]] || die "Received empty Azure access token for https://azuresre.dev"
}

current_incident_platform_type() {
  { az rest --method GET \
      --url "https://management.azure.com${AGENT_ID}?api-version=2026-01-01" \
      --query "properties.incidentManagementConfiguration.type" \
      -o tsv 2>/dev/null || true; } | tr -d '\r'
}

wait_for_incident_platform() {
  local expected_type="$1" attempts="${2:-8}" delay_seconds="${3:-15}" attempt actual_type

  for attempt in $(seq 1 "$attempts"); do
    actual_type="$(current_incident_platform_type)"
    if [[ "$actual_type" == "$expected_type" ]]; then
      ok "  Incident platform ready: $expected_type"
      return 0
    fi

    if [[ "$attempt" -lt "$attempts" ]]; then
      log "Waiting for incident platform '$expected_type' (current: ${actual_type:-None})..."
      sleep "$delay_seconds"
    fi
  done

  return 1
}

put_json_file() {
  local path="$1" file="$2"
  api PUT "$path" -H "Content-Type: application/json" --data-binary @"$file"
}

delete_resource() {
  local path="$1" name="$2"
  local code
  code="$(api DELETE "$path")"
  case "$code" in
    200|202|204|404) ok "  Out-of-scope removed or absent: $name" ;;
    *) warn "  Could not remove out-of-scope $name; HTTP $code: $(response_summary)" ;;
  esac
}

cleanup_out_of_scope() {
  local label="$1" path_prefix="$2" all_var="$3" selected_var="$4" name
  local -n all_items="$all_var"
  local -n selected_items="$selected_var"

  log "Cleaning up out-of-scope ${label}s..."
  for name in "${all_items[@]}"; do
    contains "$name" "${selected_items[@]}" && continue
    delete_resource "${path_prefix}/${name}" "${label}: $name"
  done
  echo
}

cleanup_unselected_response_plans() {
  local code plan_name encoded_name plans="$TMP_DIR/response-plan-names.txt"

  log "Cleaning up unselected response plans..."
  code="$(api GET "/api/v2/extendedAgent/incidentFilters")"
  if ! is_success_http "$code"; then
    warn "  Could not list response plans; HTTP $code: $(response_summary)"
    echo
    return
  fi

  jq -r '
    (if type == "array" then . else .value // .items // .incidentFilters // [] end)[]
    | .name // .id // empty
  ' "$RESP" >"$plans"

  while IFS= read -r plan_name; do
    contains "$plan_name" "${RESPONSE_PLAN_NAMES[@]}" && continue
    encoded_name="$("$PYTHON" -c 'import sys; from urllib.parse import quote; print(quote(sys.argv[1], safe=""))' "$plan_name")"
    delete_resource "/api/v2/extendedAgent/incidentFilters/${encoded_name}" "Response plan: $plan_name"
  done <"$plans"
  echo
}

contains() {
  local needle="$1"; shift
  local item
  for item in "$@"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

workspace_mode_handoffs_unsupported() {
  [[ -s "$RESP" ]] && grep -q "New agent-to-agent handoffs are not supported in workspace mode" "$RESP"
}

remove_agent_handoffs_for_workspace_mode() {
  local body="$1"
  jq '
    .properties.handoffs = [] |
    .properties.instructions = ((.properties.instructions // "") + "\n\nWorkspace mode fallback: agent-to-agent handoffs are unavailable in this environment. Complete any downstream handoff responsibilities yourself and return the final output expected from this workflow.")
  ' "$body" >"$TMP_DIR/agent-workspace-fallback.json"
  mv "$TMP_DIR/agent-workspace-fallback.json" "$body"
}

register_subagent() {
  local yaml_path="$1" name="$2"
  local body="$TMP_DIR/agent.json" code

  "$PYTHON" "$SCRIPT_DIR/build-api.py" agent "$yaml_path" >"$body" 2>"$TMP_DIR/err" \
    || { warn "  $name: YAML conversion failed — $(cat "$TMP_DIR/err")"; return; }

  # Scenario guidance is attached by reference as common prompts, not pasted into
  # each agent's instructions. Handoffs are filtered to subagents this scenario
  # actually registers, so an agent YAML can declare its full chain honestly
  # without pointing at an agent cleanup_out_of_scope is about to delete.
  jq --argjson prompts "$SCOPED_PROMPTS_JSON" --argjson registered "$SCOPED_SUBAGENTS_JSON" \
    '.properties.commonPrompts = ((.properties.commonPrompts // []) + $prompts | unique)
     | .properties.handoffs = [(.properties.handoffs // [])[] | select(IN($registered[]))]' \
    "$body" >"$TMP_DIR/agent-scoped.json"
  mv "$TMP_DIR/agent-scoped.json" "$body"

  code="$(put_json_file "/api/v2/extendedAgent/agents/$name" "$body")"
  if [[ "$code" == "400" ]] && workspace_mode_handoffs_unsupported; then
    warn "  $name does not support handoffs in workspace mode; retrying without handoffs."
    remove_agent_handoffs_for_workspace_mode "$body"
    code="$(put_json_file "/api/v2/extendedAgent/agents/$name" "$body")"
  fi
  report_result "$code" "Registered: $name" "$name"
}

register_response_plan_file() {
  local yaml_path="$1"
  local code plan_body plan_id handling_agent expected_platform props body="$TMP_DIR/incident-filter.json" attempt summary
  local optional_stripped=0

  [[ -f "$yaml_path" ]] || die "Missing response plan YAML: $yaml_path"

  plan_body="$("$PYTHON" "$SCRIPT_DIR/build-api.py" incident-filter "$yaml_path" 2>"$TMP_DIR/err")" \
    || die "Could not parse response plan YAML ($yaml_path): $(cat "$TMP_DIR/err")"

  plan_id="$(jq -r '.id // empty' <<<"$plan_body")"
  handling_agent="$(jq -r '.handlingAgent // "default"' <<<"$plan_body")"
  expected_platform="$(jq -r '.incidentPlatform // empty' <<<"$plan_body")"
  [[ -n "$plan_id" ]] || die "Response plan YAML missing id: $yaml_path"
  props="$(jq -c 'del(.id, .name)' <<<"$plan_body")"
  jq -nc --arg name "$plan_id" --argjson props "$props" \
    '{name:$name, type:"IncidentFilter", tags:[], properties:$props}' >"$body"

  for attempt in 1 2 3 4; do
    code="$(put_json_file "/api/v2/extendedAgent/incidentFilters/${plan_id}" "$body")"
    if is_success_http "$code"; then
      ok "  Response plan -> ${handling_agent} (${plan_id})"
      return 0
    fi

    summary="$(response_summary)"
    if [[ "$attempt" -lt 4 && "$code" == "400" && -n "$expected_platform" && "$summary" == *"Incident platform '${expected_platform}' does not match configured incident management type"* ]]; then
      local actual_type
      actual_type="$(current_incident_platform_type)"
      if [[ -n "$actual_type" && "$actual_type" != "None" && "$actual_type" != "$expected_platform" ]]; then
        die "Response plan '${plan_id}' expects incident platform '${expected_platform}', but the agent is configured for '${actual_type}'."
      fi
      warn "  Response plan '${plan_id}' is waiting for incident platform '${expected_platform}' to finish initializing."
      wait_for_incident_platform "$expected_platform" 4 15 || true
      sleep 15
      continue
    fi


    if [[ "$attempt" -lt 4 && "$code" == "400" && "$optional_stripped" == "0" ]] \
      && jq -e 'has("deepInvestigationEnabled") or has("mergeEnabled") or has("mergeWindowHours")' <<<"$props" >/dev/null; then
      optional_stripped=1
      props="$(jq -c 'del(.deepInvestigationEnabled, .mergeEnabled, .mergeWindowHours)' <<<"$props")"
      jq -nc --arg name "$plan_id" --argjson props "$props" \
        '{name:$name, type:"IncidentFilter", tags:[], properties:$props}' >"$body"
      warn "  Response plan '${plan_id}': agent rejected the optional plan fields; retrying without them."
      continue
    fi

    die "Response plan '${plan_id}' registration failed with HTTP $code: $summary"
  done
}

verify_incident_platform() {
  local platform_type="AzMonitor"

  if [[ "$ENABLE_SERVICE_NOW_CONNECTOR" == "true" ]]; then
    platform_type="ServiceNow"
  fi

  log "Verifying Terraform-configured incident platform: $platform_type"
  wait_for_incident_platform "$platform_type" 8 15 \
    || die "Terraform-created agent did not expose expected incident platform '$platform_type'."
}

# Every envelope-shaped collection uploads the same way: resolve the catalog path,
# convert to an API envelope, PUT it, report. Kinds differ only in the five values
# passed in. Uses the same nameref style as cleanup_out_of_scope.
upload_collection() {
  local label="$1" mode="$2" path_fn="$3" api_prefix="$4"
  local -n _names="$5"
  local entry f name code

  for entry in "${_names[@]}"; do
    f="$("$path_fn" "$entry")"
    if ! name="$("$PYTHON" "$SCRIPT_DIR/build-api.py" "$mode" "$f" "$TMP_DIR/envelope.json" 2>"$TMP_DIR/err")"; then
      warn "  $entry: conversion failed — $(tr '\n' ' ' <"$TMP_DIR/err")"
      continue
    fi
    code="$(put_json_file "${api_prefix}/${name}" "$TMP_DIR/envelope.json")"
    report_result "$code" "$label: $name" "$label $name"
  done
  # Tool envelopes carry live credentials; never leave one on disk.
  rm -f "$TMP_DIR/envelope.json"
  echo
}

# Global instructions reach every agent, including built-in ones that never see
# the common prompts attached to custom agents.
apply_global_instructions() {
  local path="/api/v2/agent/customInstructions" body="$TMP_DIR/global-instructions.json" code result
  step "Applying global instructions..."
  code="$(api GET "$path")"
  [[ "$code" == "200" ]] || die "Could not read global instructions; HTTP $code: $(response_summary)"
  result="$("$PYTHON" "$SCRIPT_DIR/global_instructions.py" "$RESP" "$body")" \
    || die "Could not prepare global instructions."
  if [[ "$result" == "changed" ]]; then
    code="$(put_json_file "$path" "$body")"
    is_success_http "$code" || die "Could not save global instructions; HTTP $code: $(response_summary)"
    local attempt
    for attempt in 1 2 3 4 5; do
      code="$(api GET "$path")"
      result="$("$PYTHON" "$SCRIPT_DIR/global_instructions.py" "$RESP" "$body" 2>/dev/null || true)"
      [[ "$code" == "200" && "$result" == "unchanged" ]] && break
      [[ "$attempt" -lt 5 ]] || die "Global instructions were not saved correctly (HTTP $code)."
      sleep 2
    done
  fi
  ok "  Global instructions verified"
  echo
}

upload_hooks() {
  step "Uploading hooks..."
  upload_collection "Hook" hook hook_path /api/v2/extendedAgent/hooks HOOK_NAMES
  if contains s2-allow-only-baseline-restore "${HOOK_NAMES[@]}"; then
    verify_hook s2-allow-only-baseline-restore
  fi
}

# Uploads only warn on failure. An autonomous agent must not be configured
# without its guard, so read it back and stop if it is missing or different.
verify_hook() {
  local name="$1" desired="$TMP_DIR/hook-desired.json" attempt code
  "$PYTHON" "$SCRIPT_DIR/build-api.py" hook "$(hook_path "$name")" "$desired" >/dev/null \
    || die "Could not build hook '$name'."

  for attempt in 1 2 3 4 5; do
    code="$(api GET "/api/v2/extendedAgent/hooks/${name}")"
    if [[ "$code" == "200" ]] && jq -e --slurpfile want "$desired" '
      def guard: .properties | [
        .eventType, .activationMode, .hook.type, .hook.matcher,
        (.hook.failMode | ascii_downcase), (.hook.script | rtrimstr("\n"))
      ];
      .properties.enabled != false and guard == ($want[0] | guard)
    ' "$RESP" >/dev/null 2>&1; then
      ok "  Hook verified: $name"
      return 0
    fi
    [[ "$attempt" -eq 5 ]] || sleep 2
  done
  die "Hook '$name' is missing or differs from the repository (HTTP $code). Stopping before the autonomous response plan is registered."
}

# Resolve the repository URL passed to Terraform.
resolve_github_repository() {
  if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    echo "$GITHUB_REPOSITORY"
    return 0
  fi
  local origin
  origin="$(git config --get remote.origin.url 2>/dev/null || true)"
  [[ -n "$origin" ]] || return 1
  origin="${origin%.git}"
  origin="${origin#git@github.com:}"
  origin="${origin#https://github.com/}"
  echo "$origin"
}

# The ServiceNow write-back tools carry literal credentials (the PythonTool
# sandbox cannot read env vars). Terraform includes their skill only when these
# credentials are available while generating its catalog inputs.
servicenow_configured() {
  [[ -n "${SERVICENOW_URL:-}" && -n "${SERVICENOW_USER:-}" && -n "${SERVICENOW_PASS:-}" ]]
}

upload_tools() {
  step "Uploading custom tools..."

  if [[ ${#TOOL_NAMES[@]} -eq 0 ]]; then
    log "  No custom tools in scope."
    echo
    return
  fi

  if ! servicenow_configured; then
    warn "  SERVICENOW_URL/USER/PASS not set — skipping ServiceNow tools."
    warn "  See .servicenow.env.sample."
    TOOL_NAMES=()
    echo
    return
  fi

  upload_collection "Tool" tool tool_path /api/v2/extendedAgent/tools TOOL_NAMES
}

register_subagents() {
  step "Registering subagents..."
  local name

  # Invariant for the whole run; building them per agent spawned four jq processes each.
  SCOPED_PROMPTS_JSON="$(jq -nc '$ARGS.positional' --args "${COMMON_PROMPT_NAMES[@]}")"
  SCOPED_SUBAGENTS_JSON="$(jq -nc '$ARGS.positional' --args "${SUBAGENT_NAMES[@]}")"

  for name in "${SUBAGENT_NAMES[@]}"; do
    register_subagent "$(subagent_path "$name")" "$name"
  done
  echo
}

create_response_plans() {
  step "Creating response plans..."
  local plan incident_platform_dir="azure-monitor"

  if [[ "$ENABLE_SERVICE_NOW_CONNECTOR" == "true" ]]; then
    incident_platform_dir="servicenow"
  fi

  for plan in "${RESPONSE_PLAN_NAMES[@]}"; do
    register_response_plan_file "recipes/azmon-lawappinsights/incident-platforms/${incident_platform_dir}/incident-filters/${plan}.yaml"
  done
  echo
}

data_plane_inputs() {
  local agent_id repo include_servicenow=false
  agent_id="$(terraform -chdir=infra/terraform/components output -raw agent_id)" \
    || die "Could not read the agent ID from Terraform."
  [[ -n "$agent_id" ]] || die "The agent ID is empty."
  repo="$(resolve_github_repository)" || die "Could not resolve the GitHub repository."
  [[ "$repo" == https://github.com/* ]] || repo="https://github.com/$repo"

  scenario_runtime "$SCENARIO" >/dev/null || die "Unsupported scenario: $SCENARIO"
  if [[ "$RUNTIME_STACK" == "aks" ]] && servicenow_configured; then
    include_servicenow=true
  fi
  jq -n --arg agent_id "$agent_id" --arg repo "$repo" \
    --arg scenario "$SCENARIO" --arg runtime "$RUNTIME_STACK" --argjson servicenow "$include_servicenow" '
      {
        sreagent_data_agent_resource_id: $agent_id,
        sreagent_data_catalog: {
          scenario: $scenario,
          runtime_stack: $runtime,
          include_servicenow_skill: $servicenow
        },
        sreagent_data_common_prompts: [],
        sreagent_data_skills: [],
        sreagent_data_knowledge_files: [],
        sreagent_data_repository_url: $repo,
        sreagent_data_subagents: []
      }'
}

main() {
  parse_args "$@"
  require_tools
  if [[ "$AZD_S1" == "true" ]]; then
    load_context_from_azd
    ok "S1 preflight passed for $AGENT_ENDPOINT. Use the azd post-provision hook for S1."
    return
  fi
  if [[ "$DATA_PLANE_INPUTS" == "true" ]]; then
    configure_environment >&2
    data_plane_inputs
    return
  fi
  [[ "${SREAGENT_TERRAFORM_SUBAGENTS:-false}" == "false" ]] \
    || die "Terraform-managed subagents are no longer supported by this script. Reconcile their ownership before removing SREAGENT_TERRAFORM_SUBAGENTS."
  configure_environment
  configure_catalog_scope
  load_context_from_terraform

  ok "Agent: $AGENT_ENDPOINT"
  log "Prompts, skills, knowledge files and repository are managed by Terraform."
  auth
  apply_global_instructions
  upload_hooks
  cleanup_out_of_scope "Hook" "/api/v2/extendedAgent/hooks" ALL_HOOK_NAMES HOOK_NAMES
  upload_tools
  cleanup_out_of_scope "Tool" "/api/v2/extendedAgent/tools" ALL_TOOL_NAMES TOOL_NAMES
  register_subagents
  cleanup_out_of_scope "Subagent" "/api/v2/extendedAgent/agents" ALL_SUBAGENT_NAMES SUBAGENT_NAMES
  verify_incident_platform
  create_response_plans
  cleanup_unselected_response_plans
  ok "Recipe extras applied"
}

main "$@"
