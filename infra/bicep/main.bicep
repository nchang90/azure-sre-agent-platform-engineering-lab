targetScope = 'subscription'

@minLength(1)
@maxLength(64)
@description('Name of the azd environment. Used to derive resource names and tags.')
param environmentName string

@minLength(2)
@maxLength(63)
@description('SRE Agent name (lowercase alphanumeric with hyphens).')
param agentName string = 'sre-agent'

@description('Azure region. Restricted to regions supported by the SRE Agent resource provider.')

param location string = deployment().location

@description('Object ID of the deploying user/service principal. When set, it is granted SRE Agent Administrator on the agent. azd populates AZURE_PRINCIPAL_ID automatically.')
param principalId string = ''

@description('Object IDs of additional users/groups granted SRE Agent Administrator on the agent.')
param adminPrincipalIds array = []

@description('Agent access level. Low = read-only investigation, High = can take actions.')
@allowed([
  'Low'
  'High'
])
param accessLevel string = 'Low'

@description('Agent action mode. Review = human approval, Automatic = agent acts independently.')
@allowed([
  'Review'
  'Automatic'
])
param actionMode string = 'Review'

@description('Resource groups the agent is granted knowledge-graph access to. Defaults to the S1 resource group.')
param targetResourceGroups array = []

@description('Name of the resource group to create.')
param resourceGroupName string = 'azure-cloud-commanders-${toLower(environmentName)}'

@description('Additional tags applied to every resource.')
param tags object = {}

@description('VNet-integrate the agent and deploy a Key Vault that only the agent subnet can reach. Free (service endpoint, no private endpoint).')
param enableVnetIntegration bool = true

@description('Deploy Azure Front Door in front of the Container Apps environment. Only needed for S6; off by default for S1.')
param deployFrontDoor bool = false

var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

var defaultTags = union(tags, {
  'azd-env-name': environmentName
  workload: 'sre-agent'
  layer: 's1-base-infra'
})

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: defaultTags
}

// ── Foundation modules (resource-group scope) ─────────────────────────────────
module identity 'modules/identity.bicep' = {
  name: 'identity'
  scope: rg
  params: {
    location: location
    resourceToken: resourceToken
    tags: defaultTags
  }
}

module monitoring 'modules/loganalytics.bicep' = {
  name: 'loganalytics'
  scope: rg
  params: {
    location: location
    resourceToken: resourceToken
    tags: defaultTags
  }
}

module containerApps 'modules/containerapps.bicep' = {
  name: 'containerapps'
  scope: rg
  params: {
    location: location
    resourceToken: resourceToken
    tags: defaultTags
    logAnalyticsWorkspaceName: monitoring.outputs.workspaceName
  }
}

module frontDoor 'modules/frontdoor.bicep' = if (deployFrontDoor) {
  name: 'frontdoor'
  scope: rg
  params: {
    location: 'global'
    resourceToken: resourceToken
    containerAppsEnvironmentName: containerApps.outputs.name
    logAnalyticsWorkspaceId: monitoring.outputs.workspaceId
    tags: defaultTags
    skuName: 'Standard_AzureFrontDoor'
    healthProbePath: '/health'
    healthProbeProtocol: 'Https'
    sessionAffinityEnabled: false
  }
}

module network 'modules/network.bicep' = if (enableVnetIntegration) {
  name: 'network'
  scope: rg
  params: {
    location: location
    resourceToken: resourceToken
    tags: defaultTags
  }
}

module keyVault 'modules/keyvault.bicep' = if (enableVnetIntegration) {
  name: 'keyvault'
  scope: rg
  params: {
    location: location
    resourceToken: resourceToken
    tags: defaultTags
    agentSubnetId: network!.outputs.agentSubnetId
    agentPrincipalId: identity.outputs.principalId
  }
}

module sreAgent 'modules/sre-agent.bicep' = {
  name: 'sre-agent'
  scope: rg
  params: {
    location: location
    agentName: agentName
    identityId: identity.outputs.id
    identityPrincipalId: identity.outputs.principalId
    principalId: principalId
    adminPrincipalIds: adminPrincipalIds
    accessLevel: accessLevel
    actionMode: actionMode
    targetResourceGroups: targetResourceGroups
    appInsightsAppId: monitoring.outputs.appInsightsAppId
    appInsightsConnectionString: monitoring.outputs.appInsightsConnectionString
    subnetId: enableVnetIntegration ? network!.outputs.agentSubnetId : ''
    tags: defaultTags
  }
}

// Registers the shared safety-rules prompt and an S1 subagent that carries it,
// so the agent is told never to push to main/master or merge PRs.
module safetyGuardrails 'modules/safety-guardrails.bicep' = {
  name: 'safety-guardrails'
  scope: rg
  params: {
    location: location
    agentId: sreAgent.outputs.id
    identityId: identity.outputs.id
    tags: defaultTags
  }
}

// ── Outputs for Terraform / scripts ───────────────────────────────────────────
// azd writes these to .azure/<env>/.env (UPPER_SNAKE_CASE). The Terraform layer
// reads them to wire the application/logic resources onto this foundation.
output AZURE_LOCATION string = location
output AZURE_RESOURCE_GROUP string = rg.name
output AZURE_SUBSCRIPTION_ID string = subscription().subscriptionId
output AZURE_TENANT_ID string = subscription().tenantId

output SRE_MANAGED_IDENTITY_ID string = identity.outputs.id
output SRE_MANAGED_IDENTITY_PRINCIPAL_ID string = identity.outputs.principalId
output SRE_MANAGED_IDENTITY_CLIENT_ID string = identity.outputs.clientId

output SRE_LOG_ANALYTICS_WORKSPACE_ID string = monitoring.outputs.workspaceId
output SRE_LOG_ANALYTICS_CUSTOMER_ID string = monitoring.outputs.customerId
output SRE_APP_INSIGHTS_CONNECTION_STRING string = monitoring.outputs.appInsightsConnectionString
output SRE_APP_INSIGHTS_APP_ID string = monitoring.outputs.appInsightsAppId

output SRE_CONTAINER_APPS_ENVIRONMENT_ID string = containerApps.outputs.id
output SRE_CONTAINER_APPS_ENVIRONMENT_NAME string = containerApps.outputs.name

output FRONT_DOOR_ID string = deployFrontDoor ? frontDoor!.outputs.id : ''
output FRONT_DOOR_NAME string = deployFrontDoor ? frontDoor!.outputs.name : ''
output FRONT_DOOR_HOSTNAME string = deployFrontDoor ? frontDoor!.outputs.hostName : ''

output SRE_AGENT_ID string = sreAgent.outputs.id
output SRE_AGENT_NAME string = sreAgent.outputs.name

output SRE_AGENT_SUBNET_ID string = enableVnetIntegration ? network!.outputs.agentSubnetId : ''
output SRE_KEY_VAULT_NAME string = enableVnetIntegration ? keyVault!.outputs.name : ''
output SRE_KEY_VAULT_URI string = enableVnetIntegration ? keyVault!.outputs.uri : ''
