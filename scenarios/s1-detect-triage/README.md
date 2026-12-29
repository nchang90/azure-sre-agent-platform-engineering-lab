# Lab S1: Onboard Azure SRE Agent and investigate resource health

## Introduction

Zavatech's platform team wants a daily, evidence-based view of its Azure
resources. In this hands-on lab, you deploy an Azure SRE Agent, connect its
telemetry, investigate the lab environment, and review a scheduled health task.

**Estimated time:** 45–60 minutes, plus deployment and the first task run.

### Learning objectives

After you finish this lab, you'll be able to:

- Deploy and explore a Low-access, Review-mode SRE Agent.
- Connect Log Analytics and investigate resource health using evidence.
- Inspect an investigator, its limited write guard, and a scheduled task.
- Distinguish observed health from missing or inaccessible telemetry.

### Lab scenario

You are a platform engineer onboarding an agent to a dedicated lab resource
group. Your team wants a daily read-only review, not automatic remediation. You
will compare the agent's findings with Azure Monitor and identify anything it
cannot verify.

## Architecture

```mermaid
flowchart LR
    Operator["Operator"] --> Agent["SRE Agent<br/>Low access / Review mode"]
    Task["Daily health review<br/>initially paused"] --> Investigator["Health investigator<br/>read-only tools"]
    Agent --> Investigator
    Investigator --> Monitor["Azure Monitor<br/>resource health"]
    Investigator --> Connector["Log Analytics connector<br/>configured by operator"]
    Connector --> Workspace["Lab Log Analytics workspace"]
    Agent --> AppInsights["Application Insights<br/>agent telemetry"]
```

The foundation also includes a Container Apps environment and, by default, a
subnet and Key Vault. No application, alert-triggered incident or failure is
created in S1; practice incident remediation in [S2](../s2-autonomous-remediation/README.md).

## Prerequisites

- An isolated Azure subscription and permissions to deploy resources, create
  role assignments, and administer the agent.
- Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli),
  [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd),
  Python 3.9+ and PyYAML (`python3 -m pip install pyyaml`).
- A local clone of this repository, with your terminal at its root.
- Review and update `adminPrincipalIds` in
  [main.parameters.json](../../infra/bicep/main.parameters.json) for your
  environment before deployment.

This lab deploys an agent in **Low** access and **Review** mode, monitoring
resources, a Container Apps environment, and by default a subnet and Key Vault.
It does not deploy an application, inject failures or create incidents.
Resources and scheduled agent runs incur charges.

> [!IMPORTANT]
> Use a dedicated S1 agent. Its write guard applies agent-wide and blocks only
> `RunAzCliWriteCommands`; it does not block all writes or direct Azure access.
> Stop other data-plane writers before provisioning. Review the guard before
> enabling the scheduled task.

## Exercise 1: Deploy the lab foundation

In this exercise, you create an azd environment and deploy the resources.

### Task 1: Sign in and select the environment

1. From the repository root, sign in to Azure CLI and azd:

   ```bash
   az login
   azd auth login
   ```

2. Create a new environment in UK South:

   ```bash
   azd env new s1-demo --location uksouth
   ```

   The location flag avoids a location prompt when creating this environment;
   azd may still ask you to select a subscription. If you already have an
   environment for this lab, select it instead with
   `azd env select <environment>`.

3. Configure the selected environment:

   ```bash
   azd env set AZURE_LOCATION uksouth
   azd env set AZD_LOCATION uksouth
   azd env set AGENT_ACCESS_LEVEL Low
   azd env set AGENT_ACTION_MODE Review
   ```

4. Confirm the Azure CLI account and azd environment target the intended
   subscription. Switch the Azure CLI subscription if necessary.

   ```bash
   az account show --query "{subscription:name,id:id}" -o table
   azd env get-value AZURE_SUBSCRIPTION_ID
   ```

   If the azd subscription is not set, set it with
   `azd env set AZURE_SUBSCRIPTION_ID <subscription-id>`. If either selection
   is wrong, correct it before provisioning.

### Task 2: Provision and verify

1. Confirm the preview agent is available in `uksouth`, then provision:

   ```bash
   azd provision
   ```

   The post-provision hook configures the S1 guard, skill, investigator, and
   scheduled task. New tasks are paused.

2. Get the resource group and agent names:

   ```bash
   azd env get-value AZURE_RESOURCE_GROUP
   azd env get-value SRE_AGENT_NAME
   ```

3. In the Azure portal, open the resource group and confirm it contains the
   agent and monitoring resources. In [Azure SRE Agent](https://sre.azure.com),
   select the agent and confirm **Review** mode.

**Checkpoint:** The deployment succeeds, the expected agent and resource group
exist, and the post-provision message reports that the S1 configuration was
verified. Stop and resolve errors before continuing.

## Exercise 2: Explore the agent

In this exercise, you compare an agent response with the deployed resources.

### Task 1: Ask about the environment

1. In the SRE Agent portal, start a chat with your agent.
2. Submit this prompt:

   ```text
   Describe the resources in this lab's resource group, your scope and available
   telemetry. State what is missing. Do not make changes.
   ```

3. Compare the response with the resource group in the Azure portal. Note one
   supported observation and any missing or unverified information.

**Checkpoint:** You can distinguish deployed resources from unsupported claims.
Application Insights captures agent logs; it does not mean an application is
deployed.

## Exercise 3: Connect telemetry and investigate

In this exercise, you connect the lab workspace and compare the agent's findings
with Azure Monitor.

### Task 1: Connect the workspace

1. Get the workspace and user-assigned managed identity resource IDs:

   ```bash
   azd env get-value SRE_LOG_ANALYTICS_WORKSPACE_ID
   azd env get-value SRE_MANAGED_IDENTITY_ID
   ```

2. In the SRE Agent portal, open **Build + setup > Extensions > Connectors**.
   Add a **Log Analytics Workspace** connector for the lab workspace and
   managed identity. Enable read/query operations only.
3. Confirm that the connector reports connected. The identity has Monitoring
   Reader and Log Analytics Reader on the lab resource group; the connector
   wizard may require role-assignment permissions.

### Task 2: Query and compare

1. In the Azure portal, open the lab Log Analytics workspace and select
   **Logs**. Run this read-only query:

   ```kusto
   search *
   | where TimeGenerated > ago(24h)
   | take 10
   ```

2. Record whether the query succeeded and whether it returned any rows. An
   empty result is possible; it does not prove that resources are healthy.
3. In agent chat, submit:

   ```text
   Use the connected Log Analytics workspace to review the available health
   and monitoring information for this resource group over the last 24 hours.
   Cite evidence and timestamps, identify unknowns, and suggest next checks.
   Do not change resources or invent incidents.
   ```

4. Compare a cited source and timestamp with Azure Monitor. Record missing or
   inaccessible data as unknown.

**Checkpoint:** The connector is connected, the workspace query succeeds, and
you can explain which parts of the agent's answer you could verify. Stop and
troubleshoot a failed query or connector before continuing.

## Exercise 4: Inspect and run the daily health review

In this exercise, you inspect the safety configuration before running or
enabling the task.

### Task 1: Inspect the guard and investigator

1. In **Build + setup > Hooks**, open `s1-deny-azure-cli-writes` and confirm:
   - Event: `PreToolUse`, with activation mode **always**.
   - Matcher: `^RunAzCliWriteCommands$`.
   - Failure mode: **Block**.
2. Inspect `s1-health-investigator` and its `investigate-azure-alerts` skill.
   Confirm that they use only `RunAzCliReadCommands`,
   `QueryAppInsightsUsingAppId`, `QueryLogAnalyticsByWorkspaceId`, and
   `SearchMemory`, with no unexpected handoffs.
3. Remember that inspecting the hook configuration does not prove the hook
   runs, and that this hook does not block other write tools or direct Azure
   access.

If post-provision failed, resolve its reported error before retrying:

```bash
python3 scenarios/s1-detect-triage/postprovision.py
```

The hook checks the selected subscription and requires Low access and Review
mode. It refuses to overwrite different existing objects. If an earlier
Terraform state owns them, stop that writer and reconcile its ownership
before using this hook.

### Task 2: Review the scheduled task

1. In **Automation > Scheduled tasks**, open `s1-daily-health-check`.
2. Confirm that it uses `s1-health-investigator`, targets the lab resource
   group, uses Review mode, and is scheduled for **08:00 UTC**.
3. After verifying the guard and investigator, run the task now if that option
   is available. Otherwise, enable it and wait for the next scheduled run.
4. Open the result and identify its scope, sources, timestamps, observations,
   unknowns, and recommended next checks.

**Checkpoint:** The result distinguishes observations from unknowns and does
not invent an incident. This is a scheduled health review, not an
alert-triggered investigation. Pause the task if a guard or verification
fails.

### Example of an evidence-grounded result

The following is a **format example**, not a prediction of your lab's state.
Actual resources, timestamps and findings will vary.

| Section | Example |
| --- | --- |
| Scope | Lab resource group; review window: last 24 hours |
| Observation | A resource's reported state, with the Azure Monitor source and observation time |
| Unknown | No relevant workspace records returned; application health cannot be inferred |
| Next check | Verify the connector and whether the expected telemetry is being collected |

A useful result cites real sources and timestamps, does not invent an incident,
and does not treat an empty query as proof of health. If it does not, inspect
the connected sources and the task's instructions before relying on it.

## Exercise 5: Review the network boundary

If VNet integration was disabled, the Key Vault is not deployed; skip this
exercise.

1. Get the Key Vault name:

   ```bash
   azd env get-value SRE_KEY_VAULT_NAME
   ```

2. Ask the agent to explain the vault's network access and identity:

   ```text
   Explain the lab Key Vault's network access configuration and the agent's
   identity. Cite your sources, identify what you cannot verify, and do not read
   or disclose secret values or make changes.
   ```

3. Compare the response with the Key Vault and agent identity settings in the
   Azure portal. Do not disclose secret values.

**Checkpoint:** You can identify which access details are supported by the
portal and which remain unverified.

## Knowledge check

1. Does an empty Log Analytics query prove that the resources are healthy?
2. Which tool does the S1 hook block, and does it block every possible write?
3. Is the daily health review an alert-triggered incident investigation?

<details>
<summary>Review the answers</summary>

1. No. Empty or missing telemetry is an unknown.
2. `RunAzCliWriteCommands`; no, other tools and direct Azure access are outside
   this hook's scope.
3. No. It is a scheduled review; S1 does not create an incident.

</details>

## Troubleshooting

| Problem | What to check |
| --- | --- |
| azd asks for a location | Create a new environment with `azd env new s1-demo --location uksouth`, or select the existing environment and set `AZURE_LOCATION` as shown above. Subscription selection is separate. |
| Deployment or role assignment is denied | Confirm the selected subscription and that your account can deploy resources and create role assignments. |
| Connector cannot query the workspace | Check the workspace and identity IDs, connector status and read permissions. Treat inaccessible data as unknown. |
| Post-provision configuration fails | Read the reported error, confirm the azd environment and Azure CLI use the same subscription, then retry `python3 scenarios/s1-detect-triage/postprovision.py`. Reconcile conflicting existing objects rather than overwriting them. |
| Task or guard is missing or unexpected | Leave the task paused. Inspect the hook, investigator and task as described above; do not assume the guard blocks other write tools. |

## Clean up

1. Pause the scheduled task in the SRE Agent portal.
2. Confirm the selected azd environment and subscription contain only the lab
   resources you intend to remove.
3. With approval, run the following command. The `--purge` option permanently
   removes eligible soft-deleted resources.

   ```bash
   azd down --purge
   ```

4. Check the subscription for remaining billable lab resources.

## Summary

You deployed and explored an SRE Agent, connected a workspace, compared its
investigation with Azure Monitor, and inspected a scheduled read-only review.
You also learned why missing telemetry must be reported as unknown.

## Next labs

- [S2 — App Service incident remediation](../s2-autonomous-remediation/README.md)
- [S3 — AKS platform operations](../s3-incident-root-cause-investigation/README.md)
- [S4 — Alert response and incident operations](../s4-alert-response-incident-operations/README.md)
