# SRE Agent data-plane Terraform

This shared Terraform root uses `microsoft/sreagent` pinned to `0.1.2` to
manage prompts, skills, subagents, knowledge files, and the connected
repository. The root in `infra/terraform/components` creates each SRE Agent first. This
root runs afterwards with that agent's resource ID and a separate state key.
Use the same code for demo, dev, and sbox, but **never share state keys**
between environments or with their control-plane states.

Adoption is **manual and opt-in**. The deployment workflow does not yet run
this root, supply its inputs, or disable overlapping script operations.
The existing deployment continues to use `scripts/apply-extras.sh`.

Provider v0.1.2 does not expose subagent handoffs or agent mode. New Terraform
subagents will not have the lab's configured handoffs; redeploying does not
restore them. Hooks and response plans remain script-managed to preserve their
settings. ServiceNow tools remain script-managed because their Python code
contains credentials and the provider stores code in state.

## Adopt an environment

1. Stop deployments and other data-plane writers. Back up the current state
   and inventory the agent's existing resources. Ensure the backend exists.
2. Authenticate with Azure CLI locally, or configure the provider's documented
   OIDC environment variables in automation. The identity needs data-plane
   access. Set `TF_VAR_sreagent_data_agent_resource_id` to the existing agent's
   ARM resource ID.
3. Initialize the backend with a **separate key per environment**, for example:

   ```sh
   terraform -chdir=infra/terraform/components/data-plane init \
     -backend-config=../../backend/sbox.backend.tfvars \
     -backend-config="key=sbox_sreagent_data.tfstate"
   ```

   Use distinct keys such as `demo_sreagent_data.tfstate` and
   `dev_sreagent_data.tfstate` for the other environments. Reconfigure the
   backend when switching environments.
4. Configure `sreagent_data_common_prompts`, `sreagent_data_skills`,
   `sreagent_data_subagents`, and `sreagent_data_knowledge_files` to the names
   selected by `scripts/catalog.sh` for the environment. These are JSON arrays
   when passed via `TF_VAR_` environment variables; all default to empty.
   For an S2 application prompt set `TF_VAR_runtime_stack` to `containerapps`
   or `webapp`. Set `sreagent_data_repository_url` to the canonical
   `https://github.com/owner/repo` URL to manage the connected repository.
   Include `servicenow-incident-update` only when its script-managed tools have
   been configured.
5. Import each selected resource that already exists before applying. For
   example, with the data-plane variables set:

   ```sh
   terraform -chdir=infra/terraform/components/data-plane import \
     'sreagent_common_prompt.lab["investigation-guidelines"]' investigation-guidelines
   terraform -chdir=infra/terraform/components/data-plane import \
     'sreagent_skill.lab["azure-cost"]' azure-cost
   terraform -chdir=infra/terraform/components/data-plane import \
     'sreagent_subagent.lab["incident-orchestrator"]' incident-orchestrator
   terraform -chdir=infra/terraform/components/data-plane import \
     'sreagent_repository.lab[0]' github-repo
   ```

   Knowledge resources use the filename without `.md` as their connector name.
   Check existing connector names first; the old upload API may have assigned
   different names. Import matching connectors, for example:

   ```sh
   terraform -chdir=infra/terraform/components/data-plane import \
     'sreagent_knowledge_file.lab["incident-report.md"]' incident-report
   ```

   Resolve differing connector names before applying to avoid duplicates. An
   imported knowledge file is re-uploaded on its first apply. Review the
   complete plan for unexpected changes and deletions.
6. Apply the reviewed plan, then set the following flags to `true` for every
   `scripts/apply-extras.sh` invocation, including automation:

   ```sh
   export SREAGENT_TERRAFORM_COMMON_PROMPTS=true
   export SREAGENT_TERRAFORM_SKILLS=true
   export SREAGENT_TERRAFORM_SUBAGENTS=true
   export SREAGENT_TERRAFORM_KNOWLEDGE=true
   export SREAGENT_TERRAFORM_REPOSITORY=true
   ```

   Set a flag only after its resources have been adopted. Configure or disable
   the scheduled deployment workflow before resuming it: it does not set these
   flags or apply this root. **Every subsequent plan must receive the adopted
   inputs**; omitting an input defaults it to empty and plans to delete the
   corresponding managed resources. Import existing resources newly entering
   scope before applying scope changes.

The scheduled destroy workflow also does not manage this data-plane state.
Before destroying an adopted agent, disable that workflow and deliberately
reconcile its data-plane resources and state while the agent is still available.
