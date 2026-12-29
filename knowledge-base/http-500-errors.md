# Orders API HTTP 500 Incident Playbook (S2)

Use this runbook for S2 production incidents where `orders-api` starts returning HTTP 500s after a deployment.
Follow the flow: **detect → investigate → correlate → diagnose → remediate → verify**.

## Architecture and incident shape

`User → Outdoor Store website (served by orders-api) → Azure App Service orders-api → Foundry Agent / Azure SQL / external dependency → Application Insights (+ Log Analytics)`

Expected symptom pattern (App Service path):
- `POST /api/orders` returns HTTP 500 while the website (`/`), `/api/info` and
  `/health` stay available
- the App Service platform `Http5xx` metric alert fires when enough requests receive 5xx
- different causes can produce this same symptom; compare app settings with the
  deployed baseline and read the application logs before choosing a cause

`orders-api` serves the Outdoor Store website at `/` from the same App Service;
service metadata is at `/api/info`.
Request telemetry, application logs and App Service platform metrics all show the
failure.

Container Apps variant usually shows the same `/api/orders` failure pattern, but correlation evidence comes from revision/deployment events and Container Apps runtime logs.

## 1) Detect

- Confirm the incident trigger (Azure Monitor alert / App Insights 5xx SLO breach).
- Capture first-seen time, impacted endpoint(s), and current 5xx rate.

## 2) Investigate

- Check endpoint health and blast radius:
  - root request and backend action statuses
  - `GET /health`
  - `POST /api/orders`
- Review telemetry in App Insights:
  - failed requests (`resultCode startswith "5"`)
  - exceptions (`exceptions`)
  - failing/slow dependencies (`dependencies`)

## 3) Correlate

- Align first-failure time with:
  - recent App Service deployments or slot swaps
  - recent Container Apps revision/deployment changes (when runtime=containerapps)
  - active change request context from `change-lookup`
  - dependency degradation windows
- Keep facts separate from hypotheses.

## 4) Diagnose

Prioritize these regression variants:
1. Bad application configuration.
2. Database connection regression.
3. Dependency timeout.
4. Endpoint-specific code regression.
5. Slot configuration drift after swap.

## 5) Remediate (safe and reversible first)

1. Roll back to last known healthy deployment if regression is deployment-linked.
2. Correct confirmed app settings / connection configuration drift.
3. Restart the app only for transient runtime faults.
4. Apply dependency timeout/scale mitigations only when backed by telemetry.

For S2 on App Service, the agent may only restore one app setting to its deployed
baseline (`infra/terraform/components/webapps.tf`), after evidence confirms that
the setting caused the failure. A hook denies every other Azure CLI write,
including restarts; escalate those to a human with the evidence.

If action mode is **Review**, request approval before write actions.

## 6) Verify recovery

- Confirm:
  - `/health` and `/api/orders` recover
  - dependency failures return to baseline
  - 5xx and exception rates drop
  - alert condition clears
- Record root cause, evidence, remediation, and follow-up actions.

## Detailed reference

Use these runtime-specific supplements only as needed:
- `knowledge-base/runbooks/containers/http-500-errors.md` (Container Apps deep-dive commands and queries)
- `knowledge-base/orders-architecture.md` (runtime-neutral incident correlation context)
