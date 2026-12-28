# Agent governance

Repository-wide Git safety for all scenarios (S1–S7), human and AI.

## Architecture (S7 flagship)

```text
Azure Monitor/ServiceNow → Azure SRE Agent (read-only investigation)
  → GitHub issue → Copilot coding agent (feature branch, draft PR)
  → GitHub Actions (validate.yml) → human approval + merge
  → Flux (read-only pull of main) → AKS
```

## Rules

1. No commits/pushes to `main` or `master`.
2. No agent merges, approves its own PR, enables auto-merge, or bypasses protection.
3. Feature branches, commits on them, and draft PRs are allowed.
4. Human review + approval before merge (code owners, `.github/CODEOWNERS`).
5. Least privilege everywhere.

Enforced in layers: [`AGENTS.md`](../AGENTS.md) and [`.github/copilot-instructions.md`](../.github/copilot-instructions.md) (Copilot); `safety-rules.yaml` common prompt (all SRE Agent subagents in every scenario), plus reminders in `aks-remediator` and its skill; the repository ruleset (hard enforcement); and the `governance` CI job.

## Permissions

| Principal | Access | Notes |
|---|---|---|
| Azure SRE Agent GitHub connection | Read repo; create issues | The `github-repo` config is for change correlation only. Do not grant `contents: write` or `pull_requests: write`. |
| Copilot coding agent | Branches/PRs via its own sandbox | Cannot push to protected branches; PRs need human approval. |
| `validate.yml` | `contents: read` | Workflow-level default. |
| `deploy.yml` / `destroy.yml` | `contents: read`, `id-token: write` | Unchanged; manual/scheduled, not agent-triggered. |
| gh-aw docs drift | Existing write via safe-outputs | Creates draft PRs only; unchanged. |
| Flux | Read-only to repo | No write secret. |
| Humans | Merge after approval | Only path to `main`. |

## Scenario changes

- S1–S6: no functional change; governed by the shared safety prompt and instructions.
- S3/AKS: `infra/k8s/kustomization.yaml` added so Flux reconciles only `checkout-api.yaml`. Existing `kubectl apply -f <file>` usage is unaffected.
- S7: new scenario docs, `infra/flux/`, issue template `incident-fix`.
- S7 is documentation and GitOps manifests; it is not yet a selectable `scenario` value in Terraform or `scripts/catalog.sh`.

## Manual configuration (not doable from the repo)

1. **Ruleset:** Settings → Rules → Rulesets → Import `.github/rulesets/protect-default-branch.json` (or `gh api repos/OWNER/REPO/rulesets --input .github/rulesets/protect-default-branch.json`). Keep bypass list empty. Confirm the required check names match the jobs in `validate.yml`.
   Note: with a single maintainer, "require last push approval" and code-owner review mean a second reviewer or Copilot-authored PRs are needed; adjust the approval count only knowingly.
2. Disable "Allow auto-merge"; restrict who can approve/merge; require signed commits if desired.
3. Settings → Actions → General: default workflow token to read-only; do not allow Actions to approve PRs.
4. SRE Agent portal: authorize the GitHub connector with read + issues scope only.
5. Flux: install on AKS with a read-only deploy key or public read access; apply `infra/flux/*.yaml`.
6. Enable Copilot coding agent for the repo and assign `incident-fix` issues to it.

## Validation status

See the PR description for what was and was not verified locally; the ruleset and Flux/Azure pieces require the manual steps above and live testing.
