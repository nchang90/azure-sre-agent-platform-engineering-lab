# shellcheck shell=bash
# shellcheck disable=SC2034  # every array here is consumed by the sourcing script
ALL_SUBAGENT_NAMES=(
  aks-remediator
  aks-triage-agent
  alert-investigator
  incident-comms-agent
  incident-orchestrator
  incident-summary-agent
  issue-triager
  pim-elevation
  triage-agent
)

# The single source of truth for which scenarios exist and their default runtime.
# apply-extras.sh falls back to this mapping, so adding a scenario
# is one line rather than edits across three files. Deliberately a case rather
# than an associative array: those need bash 4, and this has to run on macOS too.
ALL_SCENARIOS="s1 s2 s3 s4 s5 s6"

scenario_runtime() {
  case "$1" in
    s1)    echo containerapps ;;
    s2)    echo containerapps ;;
    s3)    echo containerapps ;;
    s4)    echo containerapps ;;
    s5)    echo none ;;
    s6)    echo containerapps ;;
    *)     return 1 ;;
  esac
}

ALL_TOOL_NAMES=(
  LookupServiceNowIncident
  UpdateServiceNowIncident
  UploadServiceNowAttachment
)

ALL_HOOK_NAMES=(
  deny-prod-deletes
  require-approval-for-restarts
  s2-allow-only-baseline-restore
  s2-require-approval-for-deployment-changes
)

# Applied in every scenario. Scenario branches add to these rather than restating them.
DEFAULT_HOOK_NAMES=(
  deny-prod-deletes
  require-approval-for-restarts
)
DEFAULT_COMMON_PROMPT_NAMES=(
  investigation-guidelines
  safety-rules
)
catalog_path() {
  local label="$1" f="$2"
  [[ -f "$f" ]] || die "Missing $label catalog entry: $f"
  echo "$f"
}

hook_path()           { catalog_path hook "recipes/azmon-lawappinsights/config/hooks/$1.yaml"; }
tool_path()           { catalog_path tool "recipes/alert-response-incident-operations/config/tools/$1/$1.yaml"; }

subagent_path() {
  case "$1" in
    alert-investigator) echo "recipes/azmon-lawappinsights/agents/alert-investigator.yaml" ;;
    aks-remediator) echo "recipes/azmon-lawappinsights/agents/aks-remediator.yaml" ;;
    aks-triage-agent) echo "recipes/alert-response-incident-operations/config/subagents/aks-triage-agent.yaml" ;;
    incident-comms-agent) echo "recipes/alert-response-incident-operations/config/subagents/incident-comms-agent.yaml" ;;
    incident-orchestrator) echo "recipes/azmon-lawappinsights/agents/orchestrator-agent.yaml" ;;
    incident-summary-agent) echo "recipes/alert-response-incident-operations/config/subagents/incident-summary-agent.yaml" ;;
    issue-triager) echo "recipes/azmon-lawappinsights/agents/issue-triager.yaml" ;;
    pim-elevation) echo "recipes/azmon-lawappinsights/agents/pim-elevation-agent.yaml" ;;
    triage-agent) echo "recipes/azmon-lawappinsights/agents/triage-agent.yaml" ;;
    *) die "Unknown subagent catalog entry: $1" ;;
  esac
}

configure_catalog_scope() {
  case "$RUNTIME_STACK" in
    containerapps|aks|webapp|none) ;;
    *) die "Unsupported runtime_stack value '$RUNTIME_STACK' in $TFVARS_FILE. Expected containerapps, aks, webapp, or none." ;;
  esac

  case "$ENABLE_SERVICE_NOW_CONNECTOR" in
    true|false) ;;
    *) die "Unsupported enable_service_now_connector value '$ENABLE_SERVICE_NOW_CONNECTOR' in $TFVARS_FILE. Expected true or false." ;;
  esac

  if [[ -n "$SCENARIO" ]] && ! scenario_runtime "$SCENARIO" >/dev/null; then
    die "Unsupported scenario scope '$SCENARIO' in $TFVARS_FILE. Supported values: $ALL_SCENARIOS"
  fi

  SUBAGENT_NAMES=(
    incident-orchestrator
    alert-investigator
  )
  RESPONSE_PLAN_NAMES=(
    all-incidents
  )
  # Custom PythonTools are opt-in per scenario; only S3 writes back to ServiceNow.
  TOOL_NAMES=()
  HOOK_NAMES=("${DEFAULT_HOOK_NAMES[@]}")
  COMMON_PROMPT_NAMES=("${DEFAULT_COMMON_PROMPT_NAMES[@]}")

  case "$RUNTIME_STACK" in
    none)
      log "Skipping runtime subagents for runtime_stack=none."
      ;;
    webapp)
      if [[ "$SCENARIO" == "s2" || "$SCENARIO" == "s3" ]]; then
        log "Including App Service incident catalog for $SCENARIO."
        SUBAGENT_NAMES+=(
          triage-agent
        )
      else
        log "Skipping runtime subagents for runtime_stack=webapp."
      fi
      ;;
    containerapps)
      log "Including Container Apps incident catalog from runtime_stack=containerapps."
      SUBAGENT_NAMES+=(
        triage-agent
      )
      ;;
    aks)
      log "Including AKS incident catalog from runtime_stack=aks."
      SUBAGENT_NAMES+=(
        aks-remediator
      )
      ;;
  esac

  case "$SCENARIO:$RUNTIME_STACK" in
    *:aks)
      log "Including S3 AKS incident catalog from runtime_stack=aks."
      SUBAGENT_NAMES=(
        aks-triage-agent
        incident-summary-agent
        incident-comms-agent
      )
      if [[ "$ENABLE_SERVICE_NOW_CONNECTOR" == "true" ]]; then
        RESPONSE_PLAN_NAMES=(
          aks-incidents
        )
      else
        RESPONSE_PLAN_NAMES=(
          aks-critical-errors
        )
      fi
      # S3 is the only scenario that reads from and writes back to an incident record.
      TOOL_NAMES=(
        LookupServiceNowIncident
        UpdateServiceNowIncident
        UploadServiceNowAttachment
      )
      COMMON_PROMPT_NAMES+=(
        s3-aks-incident
      )
      ;;
    s2:containerapps|s2:webapp|s3:containerapps|s3:webapp)
      log "Including application remediation response plan for $SCENARIO."
      RESPONSE_PLAN_NAMES=(
        s2-orders-api-runtime
      )
      COMMON_PROMPT_NAMES+=(
        s2-orders-api-runtime
      )
      if [[ "$SCENARIO:$RUNTIME_STACK" == "s2:webapp" ]]; then
        # Replaces the default prompt hooks: they match the same write tool, so
        # an LLM verdict could still stop the one write this guard permits.
        HOOK_NAMES=(
          s2-allow-only-baseline-restore
        )
        if [[ "$ENABLE_SERVICE_NOW_CONNECTOR" == "false" ]]; then
          # Known failure runs autonomously; anything else needs approval.
          RESPONSE_PLAN_NAMES=(
            s2-orders-api-webapp-5xx
            s2-orders-api-webapp-down
          )
        fi
      else
        HOOK_NAMES+=(
          s2-require-approval-for-deployment-changes
        )
      fi
      ;;
    s4:*)
      log "Including S4 alert response incident-operations catalog from scenario=s4."
      if [[ "$ENABLE_SERVICE_NOW_CONNECTOR" == "false" ]]; then
        RESPONSE_PLAN_NAMES=(
          s4-orders-api-errors
        )
      fi
      # S4 reuses the alert-response-incident-operations handoff chain, swapping
      # the AKS triage head for alert-investigator (already in the base set).
      SUBAGENT_NAMES+=(
        incident-summary-agent
        incident-comms-agent
        issue-triager
      )
      COMMON_PROMPT_NAMES+=(
        s4-alert-response
      )
      ;;
    s5:*)
      log "Including S5 PIM elevation audit catalog from scenario=s5."
      SUBAGENT_NAMES+=(
        pim-elevation
      )
      ;;
  esac

  log "Common prompts: ${COMMON_PROMPT_NAMES[*]}"
  log "Hooks: ${HOOK_NAMES[*]}"

  local expected_plans=1
  [[ "$SCENARIO:$RUNTIME_STACK:$ENABLE_SERVICE_NOW_CONNECTOR" == "s2:webapp:false" ]] && expected_plans=2
  [[ ${#RESPONSE_PLAN_NAMES[@]} -eq $expected_plans ]] \
    || die "Unexpected response plans for runtime '$RUNTIME_STACK': ${RESPONSE_PLAN_NAMES[*]:-none}"
}