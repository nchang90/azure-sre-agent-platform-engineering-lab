# S7 — GitOps Agent Remediation (flagship)

**Persona:** Platform / On-call  
**Prerequisite:** S3 AKS environment (`checkout-api`) with Flux installed  
**Governance:** [`docs/agent-governance.md`](../../docs/agent-governance.md)

## Flow

```text
Azure SRE Agent investigates incident
   → creates GitHub issue (template: incident-fix)
   → Copilot implements the fix on a feature branch, opens a DRAFT PR
   → GitHub Actions validates (terraform, shellcheck, kubernetes-manifests, governance)
   → human reviews and approves, human merges
   → Flux reconciles main to the cluster
```

No agent pushes to `main`/`master`, merges, approves, or applies to the cluster.

## Setup

1. Apply the ruleset in [`.github/rulesets/protect-default-branch.json`](../../.github/rulesets/protect-default-branch.json) (see governance doc).
2. Install Flux on the AKS cluster (`az k8s-configuration flux create` or `flux bootstrap` with a read-only key), then:
   ```bash
   kubectl apply -f infra/flux/gitrepository.yaml -f infra/flux/kustomization.yaml
   flux get kustomizations checkout-api
   ```
   Flux reconciles `infra/k8s/` via its `kustomization.yaml`, which lists only `checkout-api.yaml`; the broken fixtures are excluded.

## Run

1. Inject the S3 fault (`kubectl apply -f infra/k8s/checkout-api-broken.yaml` on a lab cluster; this is the fault injection, not a remediation).
2. SRE Agent investigates and opens an issue from the `incident-fix` template with evidence and a proposed manifest change.
3. Assign the issue to Copilot; confirm it works on a feature branch and the PR is a draft.
4. Wait for green checks; review and approve as a human; merge.
5. Verify: `flux get kustomizations checkout-api` shows the new revision and `kubectl rollout status deploy/checkout-api` succeeds.

## Verify guardrails

- A direct `git push origin main` is rejected by the ruleset.
- The PR author (or Copilot) cannot approve or merge it; code-owner review is required.
