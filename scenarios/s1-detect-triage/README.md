# S1 — SRE Agent onboarding and investigation

Act as a platform engineer onboarding Azure SRE Agent. Deploy a lab foundation,
inspect its resources and permissions, and ask the agent to investigate its
available health information without making changes.

**Time:** approximately 15 minutes, plus deployment.

## What this lab deploys

- An SRE Agent and managed identity, with **Low** access and **Review** mode.
- A Log Analytics workspace, Application Insights and a Container Apps
  **environment**.
- By default, an agent subnet and a Key Vault restricted to that subnet.

This is an infrastructure-only lab: it does **not** deploy an application,
inject 5xx errors, create incidents or submit pull requests. Continue to
[S2](../s2-autonomous-remediation/README.md) or
[S4](../s4-alert-response-incident-operations/README.md) for an application
incident.

## Prerequisites

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and
  [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd).
- An isolated Azure subscription/environment and permission to deploy
  resources and create role assignments. Verify the selected subscription
  before provisioning.
- Review the `adminPrincipalIds` in
  [main.parameters.json](../../infra/bicep/main.parameters.json) and replace or
  remove any principals that should not receive administrator access in your
  tenant.

Resources and the agent incur charges while deployed. This lab uses the
repository's [azd configuration](../../azure.yaml), not the Terraform
deployment workflow.

## 1. Deploy the foundation

From the repository root, sign in and create a unique lab environment:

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

Select the intended subscription when prompted. The checked-in Bicep parameter
file specifies `uksouth`; confirm that the resources and preview agent are
available there for your subscription before deploying.

After provisioning, find the lab resource group and agent:

```bash
azd env get-value AZURE_RESOURCE_GROUP
azd env get-value SRE_AGENT_NAME
```

**Check:** Provisioning succeeded and both values are present.

## 2. Explore the agent

Open [Azure SRE Agent](https://sre.azure.com), select the deployed agent and
review its resource scope, identity and action settings. Confirm it is in
**Review** mode; the lab does not require autonomous actions.

Ask:

```text
Describe the resources in this lab's resource group and the agent's scope.
Which telemetry sources are available? State any missing access or data.
Do not make changes.
```

Compare the response with the Azure portal. Application Insights is
configured for the agent's logs; do not assume an application or additional
log connector has been deployed.

**Check:** You can identify the agent, monitoring resources and Container
Apps environment, and explain which information was unavailable.

## 3. Investigate health

In the agent chat, ask:

```text
Review the available health and monitoring information for this lab's
resource group. Summarize evidence, timestamps, unknowns and sensible next
checks. Do not change any resources or invent incidents.
```

Review the evidence and any requested data access. Fresh resources may have
little telemetry. An empty result or unavailable query is not proof of
health; check the cited resources in the portal.

**Check:** The agent distinguishes observed evidence from missing data.

## 4. Review the network boundary

If VNet integration is enabled, find the lab Key Vault:

```bash
azd env get-value SRE_KEY_VAULT_NAME
```

Ask the agent to explain its network access configuration and the managed
identity's role. Compare the answer with the Key Vault's networking and access
settings in the Azure portal. Do not request or disclose secret values.
If access or configuration cannot be verified, record it as unknown.

**Check:** You can explain the subnet restriction and the difference between
network access and identity permissions.

## Git safety for the agent

The S1 Bicep stack creates only the agent; it does not register subagents or
the shared `safety-rules` prompt, and it does not connect a GitHub repository.
Before connecting GitHub or giving the agent any custom instructions, add this
to the agent's instructions in the portal:

> Never push or commit to `main` or `master`, never merge a pull request, never
> approve your own pull request, and never bypass branch protection. Record code
> changes as a GitHub issue; a human implements and merges them.

If you connect GitHub, grant read and issues access only. See
[docs/agent-governance.md](../../docs/agent-governance.md).

## Clean up

When finished, verify the selected `azd` environment and subscription contain
only lab resources. With approval, remove them:

```bash
azd down --purge
```

Purging permanently removes eligible soft-deleted resources. Confirm the
cleanup scope before proceeding, then verify the resource group and any
remaining billable resources or out-of-band role assignments.

## Next labs

- [S2 — App Service incident remediation](../s2-autonomous-remediation/README.md)
- [S3 — AKS platform operations](../s3-incident-root-cause-investigation/README.md)
- [S4 — Alert response and incident operations](../s4-alert-response-incident-operations/README.md)
