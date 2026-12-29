# S1 — Intelligent triage and scheduled automation

Zavatech's platform team is onboarding Azure SRE Agent. Deploy a lab
foundation, connect telemetry, and schedule a read-only health review.

**Time:** 45–60 minutes, plus deployment and the first task run.

## Before you begin

- Use an isolated Azure subscription. You need permissions to deploy
  resources, create role assignments, and administer the agent.
- Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli),
  [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd),
  Python 3.9+ and PyYAML (`python3 -m pip install pyyaml`).
- Review `adminPrincipalIds` in
  [main.parameters.json](../../infra/bicep/main.parameters.json).
- Resources and scheduled agent runs incur charges.

This lab deploys an agent in **Low** access and **Review** mode, monitoring
resources, a Container Apps environment, and by default a subnet and Key Vault.
It does not deploy an application, inject failures or create incidents.

## 1. Deploy and explore

From the repository root, sign in and provision the foundation:

```bash
az login
azd auth login
azd env new s1-demo
azd env set AZURE_LOCATION uksouth
azd env set AZD_LOCATION uksouth
azd env set AGENT_ACCESS_LEVEL Low
azd env set AGENT_ACTION_MODE Review
azd provision
```

Select the intended subscription and confirm the preview agent is available in
`uksouth`. Find your resource group and agent:

```bash
azd env get-value AZURE_RESOURCE_GROUP
azd env get-value SRE_AGENT_NAME
```

Open [Azure SRE Agent](https://sre.azure.com), select the agent and confirm
**Review** mode. Ask it:

```text
Describe the resources in this lab's resource group, your scope and available
telemetry. State what is missing. Do not make changes.
```

**Check:** Compare its answer with the Azure portal. Application Insights
captures agent logs; it does not mean an application is deployed.

## Scenario

Zavatech's platform team wants a daily, read-only view of resource health.
You'll connect Log Analytics and configure an SRE Agent investigator with a
scheduled review, while treating missing telemetry as unknown—not healthy.

## 2. Connect telemetry and investigate

In the agent portal, open **Build + setup > Extensions > Connectors**. Add a
**Log Analytics Workspace** connector for the S1 workspace and user-assigned
managed identity; enable read/query operations only. The identity has
Monitoring Reader and Log Analytics Reader on the lab resource group. The
connector wizard may require role-assignment permissions.

```bash
azd env get-value SRE_LOG_ANALYTICS_WORKSPACE_ID
azd env get-value SRE_MANAGED_IDENTITY_ID
```

Confirm the connector is connected and query the workspace. In agent chat, ask:

```text
Review the available health and monitoring information for this resource
group. Cite evidence and timestamps, identify unknowns, and suggest next
checks. Do not change resources or invent incidents.
```

**Check:** Compare the evidence with Azure Monitor. Empty or unavailable
telemetry does not prove that resources are healthy.

## 3. Configure the daily review

Use a dedicated S1 agent: the write guard applies agent-wide. Stop other
data-plane writers. The `azd provision` post-provision hook configures the
guard, skill, investigator and a **paused** task. To retry after resolving an
error, run:

```bash
python3 scripts/s1-postprovision.py
```

The hook checks the selected subscription and requires Low access and Review
mode. It refuses to overwrite different existing objects. If an earlier
Terraform state owns them, stop that writer and reconcile its ownership
before using this hook.

In **Build + setup > Hooks**, confirm `s1-deny-azure-cli-writes` uses
`PreToolUse`, matcher `^RunAzCliWriteCommands$` and fallback **Block**. Confirm
`s1-health-investigator` and its `investigate-azure-alerts` skill use only
approved read tools and have no unexpected handoffs. This hook blocks that
Azure CLI write tool only; it is not a guard for other tools or direct Azure
access. Inspecting its configuration does not prove it runs.

In **Automation > Scheduled tasks**, open `s1-daily-health-check`. Confirm the
investigator, resource-group scope, Review mode and **08:00 UTC** schedule. Run
it now if available, or enable it after verification and wait for the next run.
Inspect the result for evidence,
timestamps and missing data.

**Check:** The review distinguishes observations from unknowns. This is a
scheduled health review, not an alert-triggered incident investigation.
Pause the task in the portal if a guard or verification fails.

## 4. Review the network boundary

Find the Key Vault with `azd env get-value SRE_KEY_VAULT_NAME`. Ask the agent
to explain its network access and identity, then compare its answer with the
portal. Do not disclose secret values; record unverifiable details as unknown.

## Clean up

Pause the scheduled task. Confirm the selected azd environment and subscription contain only lab
resources. With approval, run `azd down --purge`; purge permanently removes
eligible soft-deleted resources. Check for remaining billable resources.

## Next labs

- [S2 — App Service incident remediation](../s2-autonomous-remediation/README.md)
- [S3 — AKS platform operations](../s3-incident-root-cause-investigation/README.md)
- [S4 — Alert response and incident operations](../s4-alert-response-incident-operations/README.md)
