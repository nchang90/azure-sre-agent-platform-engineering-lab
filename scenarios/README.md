# Scenarios

S1 uses azd and Bicep; the Terraform guidance below applies to Terraform-based scenarios.

- [S1 Intelligent triage and scheduled automation](./s1-detect-triage/)
- [S2 AI Web App Production Incident (Autonomous Remediation)](./s2-autonomous-remediation/)
- [S3 Incident Root Cause Investigation](./s3-incident-root-cause-investigation/)
- [S4 Alert Response and Incident Operations](./s4-alert-response-incident-operations/)
- [S5 PIM Elevation Audit & Alignment](./s5-pim-elevation-audit/README.md)

## Scenario steps and tfvars guidance

Terraform-based scenarios use a matching file in `infra/terraform/environments/*.tfvars` and backend file. Deploy through the workflow, which applies the Terraform data-plane catalog before running `apply-extras.sh`. For existing resources, follow the [adoption instructions](../infra/terraform/components/data-plane/README.md). S1 uses azd and Bicep.

Terraform manages scenario-scoped prompts, skills, knowledge files and the repository. `apply-extras.sh` registers the remaining hooks, tools, subagents and response plans:

- Response plans are selected by scenario and incident platform; S4 with Azure Monitor uses `s4-orders-api-errors`.
- The `demo` Terraform environment enables Azure SRE Agent workspace egress through a delegated VNet subnet.
- `scenario = "s1"|"s2"|"s3"|"s4"|"s5"` is the primary scenario selector.
- Runtime scope is fixed for `s1 -> containerapps`, `s3 -> aks`, `s4 -> webapp`, and `s5 -> none`; S2 dynamically follows the deployed Terraform `runtime_stack` (`webapp` or `containerapps`).

| Scenario | Recommended tfvars | Required deployment step | Optional step |
|---|---|---|---|
| S1 Agent onboarding | N/A (uses `azd`/Bicep) | `azd env new s1-demo` then `azd provision` | Inspect resource scope and health in the agent portal |
| S2 AI Web App production incident | `environments/sbox.tfvars` | Deploy `sbox` through the workflow | Configure GitHub in Azure SRE Agent portal (only if needed) |
| S3 AKS incident root cause, triggered from ServiceNow | `environments/demo.tfvars` (or any tfvars with `scenario = "s3"`) | Deploy the environment through the workflow | `bash scripts/servicenow-incident.sh demo` to open the incident that starts the investigation |
| S4 Alert response and incident operations | Any tfvars with `scenario = "s4"` and monitoring connectors | Deploy the environment through the workflow | Configure GitHub or ITSM connectors when creating follow-up records |
| S5 PIM elevation audit | Any tfvars with `scenario = "s5"` | Deploy the environment through the workflow | Configure Entra audit data access |

For S2 with another environment such as `prod.tfvars`, keep the same S2-critical settings used by `sbox.tfvars`: `scenario = "s2"`, `access_level = "High"`, `enable_app_insights_connector = true`, `enable_log_analytics_connector = true`, and `enable_sev01_incident_filter = true`.

## ServiceNow connector tfvars

For scenarios that integrate with ServiceNow (for example S3), the selected
tfvars file can also set:

- `enable_service_now_connector = true`
- `service_now_instance = "https://<instance>.service-now.com"`
- `service_now_username = "<integration-user>"`

Keep the password out of tfvars. `scripts/apply-extras.sh` reads it from the
environment (`TF_VAR_service_now_password`, `SERVICENOW_PASSWORD`, or
`SERVICENOW_PASS`).
