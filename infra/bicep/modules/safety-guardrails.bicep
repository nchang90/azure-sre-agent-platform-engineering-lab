// Registers the shared `safety-rules` common prompt and a minimal S1 subagent
// that carries it, through the agent data plane (not exposed in ARM). Mirrors
// scripts/apply-extras.sh: same prompt source file, same envelope shapes.
// Runs as the agent's user-assigned identity, which already holds SRE Agent
// Administrator on the agent.

@description('Azure region for the deployment script resources.')
param location string

@description('Resource ID of the SRE Agent.')
param agentId string

@description('Resource ID of the user-assigned identity with SRE Agent Administrator on the agent.')
param identityId string

param tags object = {}

var promptName = 'safety-rules'
var subagentName = 's1-investigator'

var promptBody = {
  name: promptName
  type: 'CommonPrompt'
  tags: []
  properties: loadYamlContent('../../../recipes/azmon-lawappinsights/config/common-prompts/safety-rules.yaml').spec
}

var subagentBody = {
  name: subagentName
  type: 'ExtendedAgent'
  tags: []
  properties: {
    instructions: 'You are the S1 Investigator. Investigate the lab resources read-only, distinguish evidence from hypotheses, and recommend next steps. You make no code changes; propose them as a GitHub issue for a human to implement.'
    handoffDescription: 'Read-only S1 investigation with repository safety rules'
    agentMode: 'Autonomous'
    handoffs: []
    commonPrompts: [ promptName ]
  }
}

#disable-next-line BCP081
resource registerSafety 'Microsoft.Resources/deploymentScripts@2023-08-01' = {
  name: 'register-safety-guardrails'
  location: location
  tags: tags
  kind: 'AzureCLI'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identityId}': {} }
  }
  properties: {
    azCliVersion: '2.63.0'
    retentionInterval: 'PT1H'
    timeout: 'PT15M'
    cleanupPreference: 'OnSuccess'
    environmentVariables: [
      { name: 'AGENT_ID', value: agentId }
      { name: 'PROMPT_NAME', value: promptName }
      { name: 'SUBAGENT_NAME', value: subagentName }
      { name: 'PROMPT_BODY', value: string(promptBody) }
      { name: 'SUBAGENT_BODY', value: string(subagentBody) }
    ]
    scriptContent: '''
      set -eu
      endpoint="$(az resource show --ids "$AGENT_ID" --query properties.agentEndpoint -o tsv | tr -d '\r')"
      endpoint="${endpoint%/}"
      [ -n "$endpoint" ] || { echo "Could not resolve agent endpoint"; exit 1; }

      put() {
        # Role assignments and the data plane can lag a fresh deployment; retry.
        path="$1"; body="$2"; attempt=1
        while [ "$attempt" -le 12 ]; do
          token="$(az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv)"
          code="$(curl -s -o /tmp/resp -w '%{http_code}' -X PUT "$endpoint$path" \
            -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data-binary "$body" || echo 000)"
          case "$code" in 200|201|202|204|409) echo "PUT $path -> $code"; return 0 ;; esac
          echo "PUT $path -> $code (attempt $attempt): $(head -c 300 /tmp/resp)"
          attempt=$((attempt + 1)); sleep 30
        done
        return 1
      }

      put "/api/v2/extendedAgent/commonprompts/$PROMPT_NAME" "$PROMPT_BODY"
      put "/api/v2/extendedAgent/agents/$SUBAGENT_NAME" "$SUBAGENT_BODY"
    '''
  }
}
