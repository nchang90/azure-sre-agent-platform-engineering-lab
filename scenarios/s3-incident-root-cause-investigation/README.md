# Platform Operations — Azure SRE Agent lab

Investigate an AKS routing outage, restore service, and explore Azure SRE
Agent's reporting and cost tools.

**Time:** 60–90 minutes, plus deployment.

> **Lab only:** Use an isolated subscription and test ServiceNow instance.
> Resources incur charges. The agent runs in **Review** mode; approve actions
> individually.

![S3 AKS lab architecture](../../images/s3-aks-infrastructure.svg)

## What you need

| Requirement | Details |
|---|---|
| Azure | Isolated subscription; AKS and role-assignment permissions |
| Tools | Azure CLI, Terraform, Python 3, `kubectl`, `curl`, `jq`, GitHub CLI |
| Agent | Access to [Azure SRE Agent](https://sre.azure.com); GitHub Copilot CLI and Azure MCP server |
| ServiceNow | Test instance and user in [demo.tfvars](../../infra/terraform/environments/demo.tfvars); `SERVICENOW_PASSWORD` GitHub secret |
| Cluster | Permission to run `curlimages/curl:8.12.1` or an approved equivalent |

Run commands in Bash from the repository root. The `demo` configuration uses
`rg-sre-lab-summit-demo` and `sre-agent-demo-01`; substitute your names if
changed. This lab uses the [deployment workflow](../../.github/workflows/deploy.yml),
not S1's `azd` configuration.

For optional read-only delegation to a separate checkout investigator, see
the [checkout A2A recipe](../../recipes/zavatech-checkout-azmon-law-a2a/README.md).
The standard deployment does not enable it.


## 1. Deploy and check the lab

1. Deploy AKS (review a plan first for an existing environment):

   ```bash
   gh workflow run deploy.yml -f environment=demo -f runtime=aks -f plan=true -f apply=true
   gh run watch
   ```

2. Set the test ServiceNow password locally for the incident script:

   ```bash
   read -r -s -p 'ServiceNow password: ' SERVICENOW_PASS
   echo
   export SERVICENOW_PASS
   ```

   Check deployment output for `UpdateServiceNowIncident`,
   `UploadServiceNowAttachment` and `servicenow-incident-update`. If skipped,
   run `bash scripts/apply-extras.sh demo` with the password set.

3. Open the agent at [sre.azure.com](https://sre.azure.com). Check its lab
   scope, logs and `aks-incidents` response plan.

4. Select the lab cluster and confirm the current context:

   ```bash
   az aks list --resource-group rg-sre-lab-summit-demo --output table
   AKS_NAME='<lab-cluster-name>'
   az aks get-credentials --resource-group rg-sre-lab-summit-demo --name "$AKS_NAME" --admin
   kubectl config current-context
   kubectl get pods --namespace default -l app=checkout-api
   kubectl get endpoints checkout-api --namespace default
   ```

5. Test the Service from inside the cluster:

   ```bash
   kubectl run checkout-probe --namespace default --rm -i --restart=Never \
     --image=curlimages/curl:8.12.1 -- \
     --fail --silent --show-error --connect-timeout 5 --max-time 10 \
     http://checkout-api.default.svc.cluster.local/
   ```

   **Check:** The request succeeds and endpoints contain pod IPs. If the probe
   cannot start, check cluster policy and image access.

## 2. Introduce the outage

Confirm the `kubectl` context is the lab cluster, then apply the broken Service:

```bash
kubectl apply -f infra/k8s/checkout-api-service-no-endpoints.yaml
kubectl get pods --namespace default -l app=checkout-api
kubectl get endpoints checkout-api --namespace default
```

**Check:** Pods are ready, endpoints are empty, and the Exercise 1 probe fails
or times out after starting successfully.

The Azure Monitor alert may take several minutes; it does **not** start the
agent investigation. The ServiceNow incident does.

## 3. Start the investigation

In your **test ServiceNow instance**, go to **All > Incident > Create New**:

| Field | Value |
|---|---|
| Short description | `AKS checkout-api service has no endpoints` |
| Impact | `1` |
| Urgency | `1` |
| Description | Synthetic lab: requests fail while checkout-api pods are ready. |

Submit the incident and confirm it is Priority 1. Wait for the
`aks-incidents` response plan to start an investigation thread; do not create
a duplicate while waiting.

## 4. Debug the failure

In the agent's incident thread, ask:

```text
Investigate why checkout-api has no endpoints although its pods are Ready.
Use cluster and telemetry evidence, explain the impact and likely cause, and
propose a fix and verification. Distinguish observed facts from claims in
the incident. Do not change the cluster.
```

**Check:** Follow the triage, summary and communications handoffs. Confirm
the ServiceNow work note and RCA explain the selector mismatch, impact and
next steps with evidence.
Treat claims about the rollout and missing guardrails as hypotheses unless
supported by evidence.

> Never approve `investigate_yolo`: it bypasses individual approvals. If
> write-back is unavailable, review the draft but do not award the 25 points.

## 5. Restore and verify

Confirm the lab cluster context, then restore and check the Service:

```bash
kubectl apply -f infra/k8s/checkout-api.yaml
kubectl rollout status deployment/checkout-api --namespace default --timeout=180s
kubectl get endpoints checkout-api --namespace default
```

## 6. Schedule a weekly cost review

In a new agent chat, ask:

```text
Create a weekly scheduled task called "AKS lab cost review" and run it once.
Review available costs for rg-sre-lab-summit-demo, forecast next month and
recommend savings without changing resources. Produce an HTML report with
charts and tables; label missing data, estimates and assumptions.
```

**Check:** Under **Automation**, verify the schedule and open the HTML report
from the execution thread. If no run started, select **Run task now** once.
Fresh labs may lack cost history or permissions; missing data is not zero cost.

## 7. Create a live traffic and health report

Under **Live reports > + New report**, ask:

```text
Create a read-only "AKS lab traffic and health" report for
rg-sre-lab-summit-demo using the last 24 hours of available telemetry. Show
the cluster, checkout-api Deployment and Service in a dependency view, with
pod readiness, endpoints, events and alerts. Include traffic, failures and
latency if available, plus timestamps and filters. Label missing data,
unknown health and inferred relationships. Do not change resources.
```

**Check:** Approve only read-only tools; compare the saved report with
`kubectl`. Telemetry may lag, and request-level traffic may be unavailable.

## 8. Review agent consumption and the AAU budget

Open **Build + setup > Monitor > Agent consumption** (or **Settings > Agent
consumption**). Find the active-flow limit and usage by thread. Inspect
**Change AAU allocation**, then select **Cancel**.

At the limit, chat and actions stop until allowance is available. Always-on
agent charges and other Azure costs are separate.
[Agent usage](https://learn.microsoft.com/azure/sre-agent/monitor-agent-usage)
· [AAU limits](https://learn.microsoft.com/azure/sre-agent/pricing-billing#set-an-active-flow-spending-limit)

## Reset and clean up

- **Repeat:** Restore the Service, close the test incident, then repeat
  Exercises 2–3 with a new incident.
- **Clean up:** Remove the scheduled task, handle test ServiceNow records per
  policy and run `unset SERVICENOW_PASS`. Check for a leftover
  `checkout-probe` pod if the probe was interrupted.
- The [destroy workflow](../../.github/workflows/destroy.yml) destroys
  Terraform-managed resources **without an interactive plan**. Only run it
  after confirming the `demo` state and subscription contain no shared
  resources and you have approval:

  ```bash
  gh workflow run destroy.yml -f environment=demo -f destroy=true
  gh run watch
  ```

  Verify the run succeeds and check for remaining billable resources and
  out-of-band role assignments or records. Terraform does not remove
  ServiceNow incidents or resources outside its state.
