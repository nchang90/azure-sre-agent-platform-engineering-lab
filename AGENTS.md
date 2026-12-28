# AGENTS.md

Instructions for all AI coding agents working in this repository (Azure SRE Agent lab).

## Git safety and agent governance (applies to S1–S7)

These rules are mandatory for every human and AI agent (Copilot, Azure SRE Agent, gh-aw workflows). Details: [`docs/agent-governance.md`](docs/agent-governance.md).

**Azure SRE Agent: never push or commit to `main`/`master`, never merge PRs. Its only write path is creating GitHub issues (and optionally draft PRs from a feature branch).**

1. **Never commit or push directly to `main` or `master`.** Work on a feature branch (`feature/*`, `fix/*`, `copilot/*`, `agent/*`).
2. **Never merge your own PR**, enable auto-merge, approve your own PR, force-push a protected branch, or bypass branch protection/rulesets.
3. Feature branches, feature-branch commits, and **draft PRs are allowed**. Open PRs as drafts; a human marks them ready.
4. **A human must review and approve** every PR before merge. Agents never hold bypass or admin rights.
5. Use least-privilege tokens and workflow `permissions:`; default to `contents: read` and grant write only per job.
6. Never commit secrets. Never run `terraform apply`, `kubectl apply` against shared clusters, or deploy workflows to "fix" an incident; production changes reach clusters only through merged PRs reconciled by Flux (S7).
7. Do not weaken tests, validation, or these rules to make a change pass. If blocked, stop and report.

## Scenario notes

- S7 (`scenarios/s7-gitops-agent-remediation/`) is the flagship flow: SRE Agent investigates → GitHub issue → Copilot fixes on a feature branch → GitHub Actions validates → human approves → Flux deploys.
- S1–S6 remain investigation/remediation labs; any repository change they produce follows the rules above.

## Repository orientation

- `infra/terraform/` infrastructure, `infra/k8s/` AKS manifests, `infra/flux/` Flux GitOps config.
- `.github/skills/`, `recipes/`, `knowledge-base/`, `scripts/apply-extras.sh` — agent skills, configs, runbooks, registration.
- Validate before pushing: `terraform fmt -check`, `shellcheck scripts/*.sh`; CI runs `.github/workflows/validate.yml`.
