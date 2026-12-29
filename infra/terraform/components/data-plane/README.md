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
   authenticate with an identity that has data-plane access.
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
The destroy workflow blocks environments with resources in the catalog state;
reconcile those resources and state before destroying their agent.

## S1 and provider limitations

Follow the [S1 lab](../../../../scenarios/s1-detect-triage/README.md) for its
separate state and task. Omitting its opt-in input plans to delete S1's managed
resources; the task's `enabled` input can reverse an out-of-band pause.

For an existing S1 agent, pause its task and stop other writers before
adoption. After initializing the dedicated S1 state and setting the S1
variables, import each object below **only if it exists and is not already
managed in this or another state**:

```sh
terraform -chdir=infra/terraform/components/data-plane import \
  'sreagent_hook.s1_guard[0]' s1-deny-azure-cli-writes
terraform -chdir=infra/terraform/components/data-plane import \
  'sreagent_skill.lab["investigate-azure-alerts"]' investigate-azure-alerts
terraform -chdir=infra/terraform/components/data-plane import \
  'sreagent_subagent.s1_investigator[0]' s1-health-investigator
terraform -chdir=infra/terraform/components/data-plane import \
  'sreagent_scheduled_task.s1_health_check[0]' s1-daily-health-check
```

Resolve any existing ownership in another state before importing. Provider
0.1.2 does not model subagent handoffs or agent mode, so inspect an adopted
investigator for unexpected handoffs before enabling the task. Pause through
Terraform to avoid a later apply re-enabling it; if a guard fails, pause the
task immediately in the portal, fix the guard and reconcile Terraform.

Provider 0.1.2 does not model subagent handoffs or agent mode. ServiceNow
tools remain script-managed because their Python code contains credentials and
Terraform stores it in state.
