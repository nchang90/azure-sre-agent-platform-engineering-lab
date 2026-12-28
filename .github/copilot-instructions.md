<!-- Repo-level Copilot guidance for the Azure SRE Agent lab -->

# Azure SRE Agent Lab

This repository contains the sample app, Azure infrastructure, runbooks, and agent skills for incident response and issue triage.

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

## What to optimize for

- Keep changes small, safe, and reversible.
- Prefer existing runbooks, knowledge-base docs, and skill files over inventing new workflows.
- Preserve the lab’s incident response flow: detect, triage, correlate, remediate, and summarize.
- Use the architecture and incident templates when generating reports or GitHub issues.

## Key locations

- `skills/` — agent skills used by the SRE agent runtime.
- `.github/skills/` — Copilot-discoverable skills for this repository.
- `knowledge-base/` — runbooks, architecture notes, and issue templates.
- `recipes/azmon-lawappinsights/agents/` — agent configuration and handoff definitions.
- `scripts/apply-extras.sh` — registers subagents, skills, response plans, and scheduled tasks with the agent data plane.

## When working on incidents

- Use `incident-orchestrator-coordination` for incident updates and delegation.
- Use `containerapps-500-diagnostics` for HTTP 500 and Container Apps investigations.
- Follow the structured incident report template when writing summaries or GitHub issues.

## Style guidance

- Be concise, explicit, and evidence-driven.
- Distinguish facts from hypotheses.
- Prefer safe mitigations first.
