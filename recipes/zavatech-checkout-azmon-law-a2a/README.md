# Zavatech checkout investigator

This optional recipe adds a separate Azure SRE Agent for read-only investigation
of Zavatech's simulated `checkout-api` on AKS. The existing S3 platform agent
delegates checkout questions to it, then continues the existing triage, summary
and communications handoffs. ServiceNow updates remain with the existing
incident-update owner.

The peer can read AKS and Log Analytics evidence, but has no write or
ServiceNow tools. Its agent runs with Low access and Review mode. Missing
telemetry or an unavailable peer must not be reported as a healthy service.
The additional agent and its Azure resources incur charges.

## Enable

The recipe is off by default. In the **Deploy SRE Agent Lab** workflow, select
the S3 environment, `aks` runtime and **Enable the S3 checkout investigator**.
For example:

```bash
gh workflow run deploy.yml -f environment=demo -f runtime=aks \
  -f a2a=true -f plan=true -f apply=true
```

Review the infrastructure plan and the separately approved data-plane plan.
Use `a2a=true` on subsequent deployments while the recipe is enabled.
Scheduled deployments default to `a2a=false` and target `sbox`. If S3 is
deployed there, disable or adjust the schedule before enabling this recipe;
otherwise its infrastructure plan will try to remove the protected peer.
For local Terraform plans, use `-var='enable_s3_checkout_a2a=true'` with the S3
environment and AKS runtime before applying the infrastructure plan.

The control plane creates the checkout agent, identities, connector and role
assignments. The catalog data plane configures its top-level investigator and
the incoming and outgoing A2A connections. The final deployment step registers
the platform triage definition. Reconcile or import any pre-existing objects
before applying so that only one state or script owns each object; see the
[catalog instructions](../../infra/terraform/components/data-plane/README.md).

## Preview and lifecycle

A2A uses preview Azure APIs and `microsoft/sreagent` 0.1.2 preview resources.
The provider's connection API paths differ from those in the upstream example;
their interoperability, managed-identity authorization and agent-card
discovery have not been verified against a live deployment. Review the
deployment and confirm delegation and fallback behavior before relying on it.

The checkout agent has `prevent_destroy` to avoid orphaning its data-plane
connections. To disable it:

1. Stop deployments and destroy runs, and back up both Terraform states.
2. Keep the checkout agent ID in the data-plane provider configuration while
   planning the connection and investigator removals:

   ```bash
   ENVIRONMENT=demo
   tmpdir="$(mktemp -d)"
   env -u RUNTIME_STACK_OVERRIDE bash scripts/apply-extras.sh --data-plane-inputs "$ENVIRONMENT" >"$tmpdir/inputs.tfvars.json"
   jq '.sreagent_data_s3_checkout_a2a.enabled = false' "$tmpdir/inputs.tfvars.json" >"$tmpdir/disable.tfvars.json"
   terraform -chdir=infra/terraform/components/data-plane init -reconfigure \
     -backend-config="../../backend/${ENVIRONMENT}.backend.tfvars" \
     -backend-config="key=${ENVIRONMENT}_sreagent_catalog.tfstate"
   terraform -chdir=infra/terraform/components/data-plane plan \
     -var-file="$tmpdir/disable.tfvars.json" -out=disable-a2a.tfplan
   ```

3. Review and apply that data-plane plan while both agents exist. Remove the
   temporary input files afterward. The destroy workflow refuses A2A resources
   until they have been removed from the catalog state.
4. Deliberately remove `prevent_destroy`, review and apply the control-plane
   deletion with `enable_s3_checkout_a2a=false`, then rerun the finish step to
   restore normal platform triage. Restore the protection before enabling the
   recipe again.
