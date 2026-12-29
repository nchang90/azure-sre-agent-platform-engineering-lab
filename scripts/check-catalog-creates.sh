#!/usr/bin/env bash
set -euo pipefail

data_plane="${1:?Usage: bash scripts/check-catalog-creates.sh DATA_PLANE PLAN INPUTS}"
plan="${2:?Missing plan file}"
inputs="${3:?Missing inputs file}"
agent_id="$(jq -er '.sreagent_data_agent_resource_id | select(type == "string" and length > 0)' "$inputs")"
checkout_id="$(jq -r '.sreagent_data_s3_checkout_a2a.checkout_agent_id // ""' "$inputs")"
endpoint="$(az resource show --ids "$agent_id" --query properties.agentEndpoint -o tsv)"
[[ "$endpoint" =~ ^https://[a-zA-Z0-9.-]+\.azuresre\.ai/?$ ]] \
  || { echo "Invalid SRE Agent endpoint." >&2; exit 1; }
token="$(az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv)"
[[ -n "$token" ]] || { echo "Could not obtain an SRE Agent access token." >&2; exit 1; }
response="$(mktemp "${TMPDIR:-/tmp}/sre-catalog-response.XXXXXXXX")"
trap 'rm -f "$response"' EXIT

items="$(terraform -chdir="$data_plane" show -json "$plan" | jq -r --arg agent_id "$agent_id" --arg checkout_id "$checkout_id" '
  if (.variables.sreagent_data_agent_resource_id.value | ascii_downcase) != ($agent_id | ascii_downcase) then
    error("The saved catalog plan targets a different agent")
  elif ((.variables.sreagent_data_s3_checkout_a2a.value.checkout_agent_id // "") | ascii_downcase) != ($checkout_id | ascii_downcase) then
    error("The saved catalog plan targets a different checkout agent")
  else [.resource_changes[]? | select(.change.actions == ["create"]) |
    . as $resource |
    (if .type == "sreagent_a2a_incoming_connection" and .address == "sreagent_a2a_incoming_connection.checkout_platform[0]" then
      if (.change.after.tenant_id | type) == "string" and (.change.after.object_id | type) == "string" then
        [.change.after.tenant_id, .change.after.object_id] | map(ascii_downcase) | join("_")
      else error("A planned incoming A2A connection has no known caller identity") end
    else .change.after.name end) as $name |
    if ($name | type) != "string" or ($name | length) == 0 then
      error("A planned catalog creation has no known name")
    else [$resource.type, $name, $resource.address] | @tsv end] | .[] end')"
conflicts=0
checkout_endpoint=""
while IFS=$'\t' read -r type name address; do
  [[ -n "$type" ]] || continue
  target_endpoint="$endpoint"
  case "$type" in
    sreagent_common_prompt) path="/api/v2/extendedAgent/commonprompts" ;;
    sreagent_skill) path="/api/v2/extendedAgent/skills" ;;
    sreagent_knowledge_file) path="/api/v2/extendedAgent/connectors" ;;
    sreagent_repository) path="/api/v2/repos" ;;
    sreagent_subagent)
      [[ "$address" == 'sreagent_subagent.checkout_investigator[0]' ]] \
        || { echo "Unexpected catalog resource planned for creation: $address" >&2; exit 1; }
      path="/api/v2/extendedAgent/agents"
      target_endpoint="checkout"
      ;;
    sreagent_a2a_incoming_connection)
      [[ "$address" == 'sreagent_a2a_incoming_connection.checkout_platform[0]' ]] \
        || { echo "Unexpected catalog resource planned for creation: $address" >&2; exit 1; }
      path="/api/v2/extendedAgent/a2aIncomingConnections"
      target_endpoint="checkout"
      ;;
    sreagent_a2a_outgoing_connection)
      [[ "$address" == 'sreagent_a2a_outgoing_connection.platform_checkout[0]' ]] \
        || { echo "Unexpected catalog resource planned for creation: $address" >&2; exit 1; }
      path="/api/v2/extendedAgent/a2aOutgoingConnections"
      ;;
    *) echo "Unexpected catalog resource planned for creation: $address" >&2; exit 1 ;;
  esac
  if [[ "$target_endpoint" == "checkout" ]]; then
    [[ -n "$checkout_id" ]] || { echo "Missing checkout agent ID for $address." >&2; exit 1; }
    if [[ -z "$checkout_endpoint" ]]; then
      checkout_endpoint="$(az resource show --ids "$checkout_id" --query properties.agentEndpoint -o tsv)"
      [[ "$checkout_endpoint" =~ ^https://[a-zA-Z0-9.-]+\.azuresre\.ai/?$ ]] \
        || { echo "Invalid checkout SRE Agent endpoint." >&2; exit 1; }
    fi
    target_endpoint="$checkout_endpoint"
  fi
  encoded="$(printf '%s' "$name" | jq -sRr @uri)"
  result="$(curl -sS -o "$response" -w '%{http_code} %{content_type}' --connect-timeout 15 --max-time 60 \
    -H "Authorization: Bearer $token" "${target_endpoint%/}${path}/${encoded}")"
  status="${result%% *}"
  content_type="${result#* }"
  case "$status" in
    404)
      if [[ "$content_type" != *json* ]] || ! jq -e 'type == "object"' "$response" >/dev/null; then
        echo "Could not confirm $address is absent: invalid 404 response." >&2
        exit 1
      fi
      ;;
    200) echo "Existing resource $address must be imported before applying the catalog plan." >&2; conflicts=1 ;;
    *) echo "Could not check $address for existing ownership (HTTP $status)." >&2; exit 1 ;;
  esac
done <<<"$items"
[[ "$conflicts" -eq 0 ]]
