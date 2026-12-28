# S1 — Base Azure Infrastructure (Bicep + azd)

S1 is the **foundation layer**: pure Azure infrastructure, deployed with Bicep via
`azd`. Zero application logic, zero AKS, zero Terraform. It stands up the resources
everything else builds on and emits outputs the Terraform layer
([`../terraform/`](../terraform/)) consumes.

## What S1 deploys

| Resource | Bicep type | Module | Notes |
|---|---|---|---|
| Resource group | `Microsoft.Resources/resourceGroups` | `main.bicep` | `azure-cloud-commanders-<env>`, created at subscription scope |
| Managed identity | `Microsoft.ManagedIdentity/userAssignedIdentities` | `identity.bicep` | The agent's user-assigned identity |
| Log Analytics workspace | `Microsoft.OperationalInsights/workspaces` | `loganalytics.bicep` | PerGB2018, 30-day retention |
| Application Insights | `Microsoft.Insights/components` | `loganalytics.bicep` | Workspace-based; the agent's log config points here |
| Container Apps environment | `Microsoft.App/managedEnvironments` | `containerapps.bicep` | Wired to the Log Analytics workspace |
| Base SRE Agent | `Microsoft.App/agents@2026-01-01` | `sre-agent.bicep` | Mirrors Microsoft's official `agent-core.bicep` |
| RBAC | `Microsoft.Authorization/roleAssignments` | `sre-agent.bicep` | Monitoring Reader + Log Analytics Reader on the RG, SRE Agent Administrator |
| VNet (1 × /27) | `Microsoft.Network/virtualNetworks` | `network.bicep` | Agent subnet delegated to `Microsoft.App/environments`, with a `Microsoft.KeyVault` service endpoint. Skipped when `SRE_ENABLE_VNET=false` |
| Safety guardrails | `Microsoft.Resources/deploymentScripts` | `safety-guardrails.bicep` | Registers the `safety-rules` common prompt and an `s1-investigator` subagent via the agent data plane |
| Key Vault | `Microsoft.KeyVault/vaults` | `keyvault.bicep` | Firewall denies all but the agent subnet; agent identity gets Key Vault Secrets User. Skipped when `SRE_ENABLE_VNET=false` |

## Layout

```
infra/bicep/
├── main.bicep             # subscription scope: RG + module orchestration + outputs
├── main.parameters.json   # azd env-var → param mapping
└── modules/               # one small, single-purpose module per concern (RG scope)
    ├── identity.bicep        # user-assigned managed identity
    ├── loganalytics.bicep    # Log Analytics workspace + Application Insights
    ├── containerapps.bicep   # Container Apps managed environment
    ├── network.bicep         # VNet: delegated agent subnet
    ├── safety-guardrails.bicep # safety-rules prompt + s1-investigator subagent
    ├── keyvault.bicep        # Key Vault locked to the agent subnet
    └── sre-agent.bicep       # base SRE Agent + its RBAC (+ VNet egress config)
```

`main.bicep` creates the resource group and wires the modules together by passing
each module's outputs (identity principal ID, workspace name, App Insights IDs)
into the next. The SRE Agent / identity / LAW / App Insights / RBAC blocks follow
Microsoft's official template ([microsoft/sre-agent → `sreagent-templates/bicep`](https://github.com/microsoft/sre-agent/tree/main/sreagent-templates/bicep)).

## Deploy

```bash
# 1. Create an azd environment
azd env new s1-demo

# 2. Pick a region supported by the SRE Agent RP
azd env set AZURE_LOCATION eastus2          # or swedencentral | uksouth | australiaeast
azd env set AZD_LOCATION eastus2            # required by subscription-scope deployment validation

# 3. (optional) override defaults
azd env set AGENT_NAME sre-demo             # default: sre-agent
azd env set AGENT_ACCESS_LEVEL Low          # Low | High
azd env set AGENT_ACTION_MODE Review        # Review | Automatic
azd env set SRE_ENABLE_VNET true            # VNet-integrate the agent + subnet-locked Key Vault (free)

# 4. Provision (infra only — no services to deploy)
azd provision
```

`azd down --purge` deletes the resource group and purges the soft-deleted Key Vault.

### Direct Bicep (without azd)

```bash
az deployment sub create \
  --location eastus2 \
  --template-file main.bicep \
  --parameters environmentName=s1-demo location=eastus2 agentName=sre-demo
```

If deploying through `azd`, make sure `AZD_LOCATION` is set in the environment:

```bash
azd env set AZD_LOCATION eastus2
```

## Outputs (for the Terraform layer)

After `azd provision`, read them with `azd env get-values` (they are also written to
`.azure/<env>/.env`):

| Output | Description |
|---|---|
| `AZURE_RESOURCE_GROUP` | Foundation resource group name |
| `AZURE_SUBSCRIPTION_ID` / `AZURE_TENANT_ID` | Deployment subscription / tenant |
| `SRE_MANAGED_IDENTITY_ID` / `_PRINCIPAL_ID` / `_CLIENT_ID` | Agent identity |
| `SRE_LOG_ANALYTICS_WORKSPACE_ID` / `_CUSTOMER_ID` | Log Analytics workspace |
| `SRE_APP_INSIGHTS_CONNECTION_STRING` / `_APP_ID` | Application Insights |
| `SRE_CONTAINER_APPS_ENVIRONMENT_ID` / `_NAME` | Container Apps environment |
| `SRE_AGENT_ID` / `SRE_AGENT_NAME` | Base SRE Agent |
| `SRE_AGENT_SUBNET_ID` | Delegated agent subnet (empty when VNet is off) |
| `SRE_KEY_VAULT_NAME` / `_URI` | Key Vault locked to the agent subnet (empty when VNet is off) |

Feed these into Terraform via `TF_VAR_*` environment variables or a generated
`*.auto.tfvars` file so the logic/app layer attaches to the S1 foundation instead
of recreating it.
