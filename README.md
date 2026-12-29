# Azure SRE Agent - Platform Engineering Lab

Hands-on Azure SRE Agent lab with six progressive incident scenarios.

**Prerequisites:** [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), [Terraform 1.7+](https://developer.hashicorp.com/terraform/install), and an identity that can create role assignments at the target scopes (Owner or User Access Administrator) — see [`infra/terraform/components/rbac.tf`](infra/terraform/components/rbac.tf).

## Scenarios

| Scenario | Purpose |
|---|---|
| [S1 - Intelligent triage and scheduled automation](scenarios/s1-detect-triage/README.md) | Deploy the foundation, connect telemetry and schedule a governed, read-only health review. |
| [S2 - AI Web App incident remediation](scenarios/s2-autonomous-remediation/README.md) | **`orders-api` on Azure App Service.** A Web App backend regression is causing `/api/orders` failures. Azure Monitor and Application Insights drive recovery. |
| [S3 - Platform Operations](scenarios/s3-incident-root-cause-investigation/README.md) | Guided AKS routing investigation with ServiceNow, recovery verification, a cost review, and a live health report. |
| [S4 - Alert response & incident ops](scenarios/s4-alert-response-incident-operations/README.md) | Validate monitoring, alert routing, telemetry and escalation; optionally triage a GitHub issue using a connector trigger. |
| [S5 - PIM elevation audit](scenarios/s5-pim-elevation-audit/README.md) | Audit Entra PIM activations and correlate Azure Activity. |
| [S6 - Front Door incident response](scenarios/s6-frontdoor-incident-response/README.md) | Inject backend faults with Chaos Studio and correlate Front Door health probes with App Insights. |

Steps and tfvars guidance: [scenarios/README.md](scenarios/README.md).

## Deploy

`azd up` (see [azure.yaml](azure.yaml)), or run the workflows:

- [`deploy.yml`](.github/workflows/deploy.yml) — daily schedule + manual. Inputs: `environment` (`demo`/`sbox`/`dev`), `runtime` (`containerapps` default, `webapp`, or `aks`), `plan`, `apply`. Scheduled runs use Container Apps. Runtime selection takes precedence over the environment's scenario; Web App and AKS are opt-in.
- [`destroy.yml`](.github/workflows/destroy.yml) — daily schedule + manual.

For direct Terraform deployments, select `-var="runtime=webapp"` for the App Service scenarios or `-var="runtime=aks"` for the AKS scenario. Without a runtime selection, Terraform defaults to Container Apps (S5 remains monitoring-only).

State lives in the `tfstate` container of the `terraformstatesboxprd` storage account (`terraform-tfstate` resource group), one key per environment — see [`infra/terraform/backend/`](infra/terraform/backend/).
The infrastructure Terraform root is [`infra/terraform/components/`](infra/terraform/components/); optional SRE Agent data-plane management uses its [separate root](infra/terraform/components/data-plane/README.md).

Workflows authenticate with workload identity federation, no client secrets: the `uami-github` identity is pinned to `refs/heads/main`, and `ARM_USE_OIDC=true` plus `ARM_CLIENT_ID`/`ARM_TENANT_ID`/`ARM_SUBSCRIPTION_ID` covers both the providers and the state backend. To add a branch, add another federated credential rather than loosening the subject.

## Layout

```
infra/           # Terraform, Bicep modules (AVM-based), K8s manifests for Orders API
scenarios/       # Progressive learning scenarios, each with its own README
knowledge-base/  # Runbooks by service, on-call handoff, incident report, issue triage
recipes/         # Reference agent configs: azmon-lawappinsights, dynatrace-servicenow
src/             # orders-api (.NET sample), change-lookup (git change discovery)
scripts/         # Automation & deployment scripts
.github/         # Workflows & Copilot skills
```

The upstream `azmon-lawappinsights` recipe is integrated here: [.github/skills/](.github/skills/), [recipes/azmon-lawappinsights/](recipes/azmon-lawappinsights/), [scripts/apply-extras.sh](scripts/apply-extras.sh).
