# S4 — Alert Response and Incident Operations

**Persona:** On-call SRE | **Time:** ~15 minutes plus deployment | **Runtime:** Azure App Service

Investigate synthetic HTTP 500 responses and prepare an operator update.

## Architecture

<img src="../../images/s4-alert-response-infrastructure.svg" alt="S4 alert response architecture diagram" width="700" />

## 1. Prepare an isolated lab

Use an isolated Azure subscription or resource group and Terraform state. Do not
use a production application: this exercise generates HTTP 500 responses.

The checked-in `dev` environment is **S2 / High / Autonomous**, not S4. Do not
repurpose it without reviewing the impact. Create
`infra/terraform/environments/s4lab.tfvars` and a matching
`infra/terraform/backend/s4lab.backend.tfvars` using your own resource names,
administrator IDs, and existing Terraform state storage with a unique state key.
Set these values in the environment file:

```hcl
scenario                       = "s4"
runtime                        = "webapp"
access_level                   = "Low"
action_mode                    = "Review"
webapp_port                    = 8080
enable_app_insights_connector  = true
enable_log_analytics_connector = true
enable_azure_monitor_connector = true
enable_service_now_connector   = false
```

With Azure CLI, Terraform, `jq`, Python 3 and PyYAML available, and Azure
authentication and permissions configured, initialize the backend, create
and review the plan, then deploy it from the repository root:

<details>
<summary>Deployment commands</summary>

```bash
terraform -chdir=infra/terraform/components init -reconfigure -backend-config=../backend/s4lab.backend.tfvars
terraform -chdir=infra/terraform/components plan -var-file=../environments/s4lab.tfvars -out=tfplan
terraform -chdir=infra/terraform/components show tfplan
bash scripts/deploy.sh s4lab tfplan # only after reviewing the plan
```

The script registers the S4 response plan and builds the application image.
</details>

The GitHub workflow only accepts its listed environments and uses the selected
repository revision; local edits alone do not change a workflow run.

## 2. Simulate an incident

1. In the Azure portal, open the isolated `conference-web-*` App Service.
   Open its default domain and check that `/health` is healthy.
2. Open `/api/orders/fail` on the same domain and refresh it at least 10 times.
   Each request deliberately returns HTTP 500; no orders are created.
3. In Azure Monitor, look for **Orders API HTTP 5xx spike**. It evaluates every
   five minutes and fires for more than five failed requests in a five-minute
   window; telemetry ingestion can add delay. If needed, repeat the refreshes
   and check the failed-request count in Application Insights.

## 3. Review the investigation

In [Azure SRE Agent](https://sre.azure.com), open the alert investigation thread.
Check the evidence and whether the configured handoff completed:

```text
alert-investigator → incident-summary-agent → incident-comms-agent
```

Confirm the summary distinguishes evidence from suspected cause and provides
an operator-ready next step. Do not assume remediation occurred. If no thread
appears, check the Azure Monitor connector and the `s4-orders-api-errors`
response plan. Handoffs may be unavailable in workspace mode; inspect the
thread rather than assuming every agent ran.

## 4. Verify and clean up

Stop refreshing the test endpoint and check `/health` again. The test endpoint
always returns 500, but does not change application settings or break normal
orders. Confirm the alert resolves after the evaluation window. Clean up the
isolated resources and state using your approved process when finished.

## Optional: GitHub issue trigger

This separate **public preview** exercise does not start the alert handoff.
Use a dedicated test repository with Issues enabled and an eligible
owner, organization member, or collaborator account.

1. In the agent portal, authorize the repository under **Builder > Code access**
   and wait for indexing.
2. In **Builder > Agent Canvas**, create `lab-issue-reader` to summarize issues,
   identify missing evidence, and suggest next steps. Select only read-only
   tools and verify its policies block writes. Do not use `issue-triager`,
   which can update issues and post comments. Stop if read-only access cannot
   be enforced.
3. Under **Automation > Create > Connector trigger**, choose **Respond to new
   GitHub issue**, the test repository, and `lab-issue-reader`. Review scope
   and polling, then save.
4. Create a new issue titled `[Lab] Orders API errors` with a synthetic failure
   description and a request to summarize it without making changes.
5. Inspect the trigger thread and tool calls to confirm the summary and that
   no issue or Azure resources were changed.

Only eligible new issues created after activation are processed; delivery may
be retried. If no thread appears, check indexing, author eligibility, scope,
and polling. Disable or delete the trigger, handle the test issue per repository
policy, and remove the custom agent when finished. Already accepted work may
continue after the trigger is disabled.

[Connector trigger documentation](https://sre.azure.com/docs/capabilities/connector-triggers)
