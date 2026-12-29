#!/usr/bin/env python3
import copy
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch
from urllib.error import HTTPError


ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("s1_postprovision", ROOT / "scripts/s1-postprovision.py")
s1 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s1)


class FakeAgent:
    def __init__(self, resources=()):
        self.objects = {kind: copy.deepcopy(body) for kind, body in resources}
        self.writes = []

    def request(self, method, kind, body):
        if method == "GET":
            return self.objects.get(kind)
        self.writes.append(kind)
        self.objects[kind] = copy.deepcopy(body)


class S1Tests(unittest.TestCase):
    def setUp(self):
        self.resources = s1.desired_resources("rg-s1")

    def test_new_task_is_paused_and_created_after_guard(self):
        client = FakeAgent()
        s1.reconcile(client, self.resources)
        self.assertEqual(client.writes, ["hooks", "skills", "agents", "scheduledtasks"])
        self.assertEqual(client.objects["scheduledtasks"]["properties"]["status"], "Paused")
        self.assertEqual(client.objects["scheduledtasks"]["properties"]["agentMode"], "review")
        self.assertEqual(client.objects["hooks"]["properties"]["hook"]["failMode"], "Block")

    def test_write_guard_denies(self):
        guard = self.resources[0][1]["properties"]["hook"]["script"]
        result = subprocess.run([sys.executable, "-c", guard], text=True, capture_output=True, check=True)
        decision = json.loads(result.stdout)
        self.assertFalse(decision["ok"])
        self.assertEqual(decision["hookSpecificOutput"]["permissionDecision"], "deny")

    def test_matching_configuration_is_not_overwritten_or_paused(self):
        client = FakeAgent(self.resources)
        client.objects["scheduledtasks"]["properties"]["status"] = "Active"
        s1.reconcile(client, self.resources)
        self.assertEqual(client.writes, [])
        self.assertEqual(client.objects["scheduledtasks"]["properties"]["status"], "Active")

    def test_drift_or_missing_guard_with_active_task_fails_before_writes(self):
        client = FakeAgent(self.resources)
        client.objects["agents"]["properties"]["tools"].append("RunAzCliWriteCommands")
        with self.assertRaises(ValueError):
            s1.reconcile(client, self.resources)
        self.assertEqual(client.writes, [])

        client = FakeAgent(self.resources)
        del client.objects["hooks"]
        client.objects["scheduledtasks"]["properties"]["status"] = "Active"
        with self.assertRaises(ValueError):
            s1.reconcile(client, self.resources)
        self.assertEqual(client.writes, [])

    def test_invalid_scope_is_rejected_before_agent_requests(self):
        azd_values = {
            "SRE_AGENT_ID": "/subscriptions/sub/resourceGroups/rg-s1/providers/Microsoft.App/agents/agent",
            "AZURE_RESOURCE_GROUP": "rg-s1",
            "AZURE_SUBSCRIPTION_ID": "sub",
        }
        with patch.object(s1, "azd_value", side_effect=lambda key: azd_values[key]), \
             patch.object(s1, "azure", side_effect=["other-sub", "{}"]), \
             patch.object(s1, "AgentClient") as client:
            with self.assertRaises(ValueError):
                s1.main()
            client.assert_not_called()

    def test_api_404_must_be_json_and_empty_put_is_accepted(self):
        client = s1.AgentClient("https://agent.example", "token")
        body = {"name": "example"}
        missing = HTTPError("https://agent.example", 404, "missing", {"Content-Type": "application/json"}, io.BytesIO(b"{}"))
        with patch.object(client.opener, "open", side_effect=missing):
            self.assertIsNone(client.request("GET", "hooks", body))
        html = HTTPError("https://agent.example", 404, "missing", {"Content-Type": "text/html"}, io.BytesIO(b""))
        with patch.object(client.opener, "open", side_effect=html):
            with self.assertRaises(RuntimeError):
                client.request("GET", "hooks", body)
        with patch.object(client.opener, "open") as opener:
            opener.return_value.__enter__.return_value = io.BytesIO(b"")
            self.assertIsNone(client.request("PUT", "hooks", body))

    def test_unsafe_tool_configuration_is_rejected(self):
        with patch.object(s1, "READ_TOOLS", {"SearchMemory"}):
            with self.assertRaises(ValueError):
                s1.desired_resources("rg-s1")


if __name__ == "__main__":
    unittest.main()
