# SRE Agent data-plane Terraform

This root uses `microsoft/sreagent` 0.1.2. The deployment workflow manages
prompts, skills, knowledge files and the connected
repository. Hooks, subagents, response plans and ServiceNow tools remain
script-managed.

[`catalog.yaml`](catalog.yaml) maps each scenario and runtime to a catalog
profile. `scripts/catalog.sh` remains in use for script-managed resources.

## Adopt an existing environment

1. Stop deployments, destroy runs and other data-plane writers. Back up
   state and inventory the existing resources. The agent must already exist;
   authenticate with an identity that has data-plane access. The workflow
   refuses to proceed while `${ENVIRONMENT}_sreagent_data.tfstate` owns
   resources; transfer or otherwise reconcile that legacy state first.
2. Initialize the **catalog-only** state for the target environment. Do not
   share it with control-plane, S1 or other data-plane states:

   ```sh
   ENVIRONMENT=sbox
   terraform -chdir=infra/terraform/components/data-plane init -reconfigure \
     -backend-config="../../backend/${ENVIRONMENT}.backend.tfvars" \
     -backend-config="key=${ENVIRONMENT}_sreagent_catalog.tfstate"
   CATALOG_TMP_DIR="$(mktemp -d)"
   CATALOG_VARS="$CATALOG_TMP_DIR/inputs.tfvars.json"
   bash scripts/apply-extras.sh --data-plane-inputs "$ENVIRONMENT" >"$CATALOG_VARS"
   ```

   Use the same repository and ServiceNow configuration as the deployment
   workflow so the selected catalog matches. If an object is already managed
   in another Terraform state, transfer its ownership rather than importing
   it into two states.
3. Reconcile ownership and remove unselected legacy prompts and skills before
   resuming deployment; the new state cannot remove objects it never imported.
   Import **each existing** selected resource before applying. Examples:

   ```sh
   terraform -chdir=infra/terraform/components/data-plane import -var-file="$CATALOG_VARS" \
     'sreagent_common_prompt.lab["investigation-guidelines"]' investigation-guidelines
   terraform -chdir=infra/terraform/components/data-plane import -var-file="$CATALOG_VARS" \
     'sreagent_skill.lab["investigate-azure-alerts"]' investigate-azure-alerts
   terraform -chdir=infra/terraform/components/data-plane import -var-file="$CATALOG_VARS" \
     'sreagent_knowledge_file.lab["incident-report.md"]' incident-report
   terraform -chdir=infra/terraform/components/data-plane import -var-file="$CATALOG_VARS" \
     'sreagent_repository.lab[0]' github-repo
   rm -f "$CATALOG_VARS"
   rmdir "$CATALOG_TMP_DIR"
   ```

   Import only objects that exist. Check knowledge connector names first;
   legacy uploads may have different names. Resolve mismatches before applying
   to avoid duplicates. Imported knowledge files re-upload on first apply.
4. Configure required reviewers on the GitHub `terraform-apply` environment.
   The workflow checks planned creations against the live agent and stops if
   an existing object needs importing. Repeat this when expanding the catalog.
   The environment gates approval-only jobs; Azure-authenticating jobs use
   the GitHub branch subject and repository-level Azure credentials.
5. Run **Deploy SRE Agent Lab**. After infrastructure apply, the same workflow
   creates a data-plane plan artifact and waits for separate approval before
   applying it and finishing deployment. Inspect the plan for unexpected
   changes or deletions. A plan-only run covers infrastructure only.

   Saved Terraform plans can contain sensitive values. Restrict access to
   workflow artifacts; these plans are uploaded without additional encryption.

For local deployment, run `scripts/deploy.sh --infrastructure-only ENVIRONMENT`
with a reviewed infrastructure plan, then `scripts/deploy.sh --data-plane-plan
ENVIRONMENT`. Review and apply the resulting `catalog.tfplan` from the
data-plane root, then run `scripts/deploy.sh --finish ENVIRONMENT`. The finish
step stops if the catalog has drift. Direct `apply-extras.sh` calls only
register the remaining script-managed resources; apply the catalog first and
specify the environment. If subagents were separately managed by Terraform,
reconcile their ownership before allowing the script to manage them.

Stop older scripts and other writers from changing Terraform-managed resources.
The destroy workflow plans the catalog and infrastructure separately. Review
both artifacts and approve the `terraform-apply` environment; it applies the
catalog destroy first and checks that its state is empty before destroying
infrastructure. Configure environment protection to require approval, including
for scheduled runs. Unexpected catalog resources and nonempty legacy state
block both stages. Other independently managed states must be reconciled
separately before destroying their agent.

## Optional S3 checkout investigator

The [checkout A2A recipe](../../../../recipes/zavatech-checkout-azmon-law-a2a/README.md)
adds a separate investigator and incoming and outgoing A2A connections. These
preview resources have not been validated against a live Azure deployment.
Stop other writers and reconcile existing objects before applying.

The automated destroy guard deliberately rejects A2A resources. Follow the
recipe's disable procedure while both agents still exist, then use the normal
catalog destroy workflow.

## S1 and provider limitations

The [S1 lab](../../../../scenarios/s1-detect-triage/README.md) uses azd and
Bicep rather than this Terraform catalog. Manage any existing Terraform-owned
resources separately.

Provider 0.1.2 does not model subagent handoffs or agent mode. ServiceNow
tools remain script-managed because their Python code contains credentials and
Terraform stores it in state.
