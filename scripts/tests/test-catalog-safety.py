#!/usr/bin/env python3
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class CatalogSafetyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.directory = Path(self.tmp.name)
        self.env = os.environ.copy()
        self.env["PATH"] = f"{self.directory}:{self.env['PATH']}"
        self.env["GITHUB_OUTPUT"] = str(self.directory / "outputs")
        self.env["FAKE_CALLS"] = str(self.directory / "calls")
        self.env["FAKE_URLS"] = str(self.directory / "urls")
        self.inputs = self.directory / "inputs.json"
        self.inputs.write_text(json.dumps({"sreagent_data_agent_resource_id": "/agent"}))
        self.stub("az", """
case "$1 $2 $3" in
  "storage blob exists") printf '%s\\n' "${FAKE_EXISTS:-false}" ;;
  "storage blob download")
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "--file" ]]; then printf '%s' "$FAKE_LEGACY" >"$2"; exit; fi
      shift
    done
    exit 1 ;;
  "resource show "*)
    if [[ "$*" == *"/checkout"* ]]; then
      echo "${FAKE_CHECKOUT_ENDPOINT:-https://checkout.azuresre.ai}"
    else
      echo "https://agent.azuresre.ai"
    fi ;;
  "account get-access-token"*) echo "fake-token" ;;
  *) exit 1 ;;
esac
""")
        self.stub("terraform", """
echo "$*" >>"$FAKE_CALLS"
case "$2 $3" in
  "show -json")
    if [[ -n "${FAKE_PLAN:-}" ]]; then printf '%s\\n' "$FAKE_PLAN"; else echo '{"variables":{"sreagent_data_agent_resource_id":{"value":"/agent"}},"resource_changes":[]}'; fi ;;
  "state list") printf '%s' "${FAKE_STATE:-}" ;;
  "init "*) exit 0 ;;
  "plan "*) exit 0 ;;
  "apply "*) exit 0 ;;
  *) exit 1 ;;
esac
""")
        self.stub("curl", """
for arg in "$@"; do
  case "$arg" in https://*) echo "$arg" >>"$FAKE_URLS" ;; esac
done
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "-o" ]]; then printf '{}' >"$2"; break; fi
  shift
done
printf '%s %s' "${FAKE_HTTP:-404}" "${FAKE_CONTENT_TYPE:-application/json}"
""")
        self.stub("bash", """
if [[ "$1" == "scripts/apply-extras.sh" ]]; then
  printf '{"sreagent_data_agent_resource_id":"/agent"}'
else
  exec /bin/bash "$@"
fi
""")

    def stub(self, name, body):
        path = self.directory / name
        path.write_text("#!/bin/bash\nset -eu\n" + body)
        path.chmod(0o755)

    def run_script(self, name, *args, **values):
        env = self.env | values
        return subprocess.run(
            ["/bin/bash", str(ROOT / "scripts" / name), *args],
            cwd=ROOT, env=env, text=True, capture_output=True, check=False,
        )

    def test_legacy_state_fails_closed(self):
        run = lambda **values: self.run_script("check-legacy-data-plane-state.sh", "dev", **values)
        self.assertEqual(run().returncode, 0)
        self.assertEqual(run(FAKE_EXISTS="true", FAKE_LEGACY='{"version":4,"resources":[]}').returncode, 0)
        managed = '{"version":4,"resources":[{"mode":"managed"}]}'
        self.assertNotEqual(run(FAKE_EXISTS="true", FAKE_LEGACY=managed).returncode, 0)
        self.assertNotEqual(run(FAKE_EXISTS="true", FAKE_LEGACY="{}").returncode, 0)
        self.assertNotEqual(run(FAKE_EXISTS="unknown").returncode, 0)

    def test_planned_creations_reject_existing_or_unavailable_objects(self):
        plan = json.dumps({"variables": {"sreagent_data_agent_resource_id": {"value": "/agent"}}, "resource_changes": [{
            "type": "sreagent_skill", "address": 'sreagent_skill.lab["example"]',
            "change": {"actions": ["create"], "after": {"name": "example"}},
        }]})
        args = ("check-catalog-creates.sh", "unused", "catalog.tfplan", str(self.inputs))
        self.assertEqual(self.run_script(*args, FAKE_PLAN=plan, FAKE_HTTP="404").returncode, 0)
        existing = self.run_script(*args, FAKE_PLAN=plan, FAKE_HTTP="200")
        self.assertNotEqual(existing.returncode, 0)
        self.assertIn("must be imported", existing.stderr)
        self.assertNotEqual(self.run_script(*args, FAKE_PLAN=plan, FAKE_HTTP="403").returncode, 0)
        self.assertNotEqual(self.run_script(*args, FAKE_PLAN=plan, FAKE_CONTENT_TYPE="text/html").returncode, 0)
        self.assertEqual(self.run_script(*args).returncode, 0)
        self.assertNotEqual(self.run_script(*args, FAKE_PLAN='{"variables":{"sreagent_data_agent_resource_id":{"value":"/other"}},"resource_changes":[]}').returncode, 0)

    def test_destroy_guards_and_empty_plan(self):
        run = lambda mode, **values: self.run_script("destroy-catalog.sh", mode, "dev", **values)
        self.assertEqual(run("plan").returncode, 0)
        self.assertIn("has_catalog=false", (self.directory / "outputs").read_text())
        self.assertEqual(run("check").returncode, 0)
        managed = 'sreagent_skill.lab["example"]'
        self.assertNotEqual(run("check", FAKE_STATE=managed).returncode, 0)
        self.assertNotEqual(run("plan", FAKE_STATE='sreagent_hook.s1_guard[0]').returncode, 0)
        self.assertEqual(run("plan", FAKE_STATE=managed).returncode, 0)
        self.assertIn("has_catalog=true", (self.directory / "outputs").read_text())
        self.assertEqual(run("apply", FAKE_STATE=managed).returncode, 0)
        self.assertIn("apply -input=false catalog-destroy.tfplan", (self.directory / "calls").read_text())

    def test_a2a_creations_check_both_agents_and_saved_target(self):
        self.inputs.write_text(json.dumps({
            "sreagent_data_agent_resource_id": "/agent",
            "sreagent_data_s3_checkout_a2a": {"checkout_agent_id": "/checkout"},
        }))
        changes = [
            ("sreagent_subagent", 'sreagent_subagent.checkout_investigator[0]',
             {"name": "checkout-investigator"}),
            ("sreagent_a2a_incoming_connection", 'sreagent_a2a_incoming_connection.checkout_platform[0]',
             {"tenant_id": "TENANT", "object_id": "CALLER"}),
            ("sreagent_a2a_outgoing_connection", 'sreagent_a2a_outgoing_connection.platform_checkout[0]',
             {"name": "checkout-investigator"}),
        ]
        plan = {
            "variables": {
                "sreagent_data_agent_resource_id": {"value": "/agent"},
                "sreagent_data_s3_checkout_a2a": {"value": {"checkout_agent_id": "/checkout"}},
            },
            "resource_changes": [
                {"type": kind, "address": address, "change": {"actions": ["create"], "after": after}}
                for kind, address, after in changes
            ],
        }
        args = ("check-catalog-creates.sh", "unused", "catalog.tfplan", str(self.inputs))
        result = self.run_script(*args, FAKE_PLAN=json.dumps(plan))
        self.assertEqual(result.returncode, 0, result.stderr)
        urls = (self.directory / "urls").read_text().splitlines()
        self.assertIn("https://checkout.azuresre.ai/api/v2/extendedAgent/agents/checkout-investigator", urls)
        self.assertIn("https://checkout.azuresre.ai/api/v2/extendedAgent/a2aIncomingConnections/tenant_caller", urls)
        self.assertIn("https://agent.azuresre.ai/api/v2/extendedAgent/a2aOutgoingConnections/checkout-investigator", urls)
        self.assertNotEqual(
            self.run_script(*args, FAKE_PLAN=json.dumps(plan), FAKE_CHECKOUT_ENDPOINT="https://invalid.example").returncode,
            0,
        )
        plan["variables"]["sreagent_data_s3_checkout_a2a"]["value"]["checkout_agent_id"] = "/other"
        self.assertNotEqual(self.run_script(*args, FAKE_PLAN=json.dumps(plan)).returncode, 0)


class WorkflowSafetyTests(unittest.TestCase):
    def job(self, workflow, name):
        source = (ROOT / ".github" / "workflows" / workflow).read_text()
        match = re.search(rf"(?ms)^  {name}:\n(.*?)(?=^  [a-z_]+:\n|\Z)", source)
        self.assertIsNotNone(match, f"Missing job: {name}")
        return match.group(1)

    def test_approval_gates_are_separate_from_azure_jobs(self):
        for workflow, gate, apply_job, dependencies in (
            ("deploy.yml", "approve_infrastructure", "deploy", "[plan, approve_infrastructure]"),
            ("deploy.yml", "approve_catalog", "data_plane_apply", "[deploy, approve_catalog]"),
            ("destroy.yml", "approve_destroy", "destroy", "[plan, approve_destroy]"),
        ):
            with self.subTest(gate=gate):
                approval = self.job(workflow, gate)
                apply = self.job(workflow, apply_job)
                self.assertIn("environment: terraform-apply", approval)
                self.assertIn("permissions: {}", approval)
                self.assertNotIn("azure/login", approval)
                self.assertNotIn("environment: terraform-apply", apply)
                self.assertIn("azure/login", apply)
                self.assertIn(f"needs: {dependencies}", apply)

    def test_catalog_downloads_use_producer_attempt(self):
        for workflow, producer, consumer in (
            ("deploy.yml", "deploy", "data_plane_apply"),
            ("destroy.yml", "plan", "destroy"),
        ):
            with self.subTest(workflow=workflow):
                source = self.job(workflow, producer)
                destination = self.job(workflow, consumer)
                output = re.search(r"(?m)^      catalog_artifact_name: (.+)$", source)
                self.assertIsNotNone(output)
                self.assertIn(f"name: {output.group(1)}", source)
                self.assertIn(
                    f"name: ${{{{ needs.{producer}.outputs.catalog_artifact_name }}}}",
                    destination,
                )


if __name__ == "__main__":
    unittest.main()
