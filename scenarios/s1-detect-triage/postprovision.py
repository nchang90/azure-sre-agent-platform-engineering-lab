#!/usr/bin/env python3
"""Configure the S1 agent after azd provisions its Bicep resources."""
import json
import subprocess
import sys
import time
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
import yaml


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from global_instructions import merge as merge_global_instructions  # noqa: E402

GLOBAL_INSTRUCTIONS_PATH = "/api/v2/agent/customInstructions"
READ_TOOLS = {
    "RunAzCliReadCommands", "QueryAppInsightsUsingAppId",
    "QueryLogAnalyticsByWorkspaceId", "SearchMemory",
}


def azd_value(name):
    return subprocess.check_output(["azd", "env", "get-value", name], text=True).strip()


def azure(*args):
    return subprocess.check_output(["az", *args], text=True).strip()


def load_yaml(path):
    return yaml.safe_load((ROOT / path).read_text(encoding="utf-8"))


def desired_resources(resource_group):
    hook = load_yaml("recipes/azmon-lawappinsights/config/hooks/s1-deny-azure-cli-writes.yaml")
    task = load_yaml("recipes/azmon-lawappinsights/automations/scheduled-tasks/s1-daily-health-check.yaml")
    investigator = load_yaml("recipes/azmon-lawappinsights/agents/alert-investigator.yaml")["spec"]
    skill_content = (ROOT / ".github/skills/investigate-azure-alerts/SKILL.md").read_text(encoding="utf-8")
    skill_metadata = yaml.safe_load(skill_content.split("---", 2)[1])
    skill_tools = json.loads((ROOT / "scripts/skill-tools.json").read_text(encoding="utf-8"))["investigate-azure-alerts"]
    hook_spec = hook["spec"]
    guard = hook_spec["hook"]
    if not (
        hook_spec["eventType"] == "PreToolUse"
        and hook_spec["activationMode"] == "always"
        and guard["type"] == "command"
        and guard["failMode"].lower() == "block"
        and guard["matcher"] == "^RunAzCliWriteCommands$"
    ):
        raise ValueError("S1 requires the fail-closed Azure CLI write guard.")
    if not set(skill_tools) or not set(skill_tools) <= READ_TOOLS:
        raise ValueError("The S1 skill must use only approved read tools.")
    if not set(investigator["tools"]) or not set(investigator["tools"]) <= READ_TOOLS:
        raise ValueError("The S1 investigator must use only approved read tools.")

    skill_name = "investigate-azure-alerts"
    agent_name = task["spec"]["handlingAgent"]
    agent_properties = {
        "instructions": (
            f"Perform read-only health reviews for resource group {resource_group}. "
            "Use Azure Monitor and available Log Analytics data. Cite evidence and timestamps; "
            "distinguish missing data from health. Recommend next checks. "
            "Never change resources or create incidents."
        ),
        "handoffDescription": "Reviews S1 resource health and telemetry using read-only tools.",
        "tools": investigator["tools"],
        "allowedSkills": [skill_name],
        "enableSkills": True,
        "mcpTools": [],
        "commonTools": [],
        "commonPrompts": [],
        "connectors": [],
        "handoffs": [],
    }
    task_properties = {
        "description": task["spec"]["description"],
        "cronExpression": task["spec"]["schedule"],
        "agentPrompt": task["spec"]["prompt"].replace("{resource_group}", resource_group),
        "agent": agent_name,
        "agentMode": "review",
        "status": "Paused",
    }
    return [
        ("hooks", {"name": hook["metadata"]["name"], "type": "GlobalHook", "properties": hook_spec}),
        ("skills", {"name": skill_name, "type": "Skill", "properties": {
            "description": skill_metadata["description"], "skillContent": skill_content,
            "tools": skill_tools, "additionalFiles": [],
        }}),
        ("agents", {"name": agent_name, "type": "ExtendedAgent", "properties": agent_properties}),
        ("scheduledtasks", {"name": task["metadata"]["name"], "type": "ScheduledTask", "properties": task_properties}),
    ]


def matches(actual, desired, allow_active=False):
    if actual.get("name") != desired["name"] or actual.get("type") != desired["type"]:
        return False
    props = actual.get("properties")
    if not isinstance(props, dict):
        return False
    for key in ("sourcePluginInstallation", "sourceCodeRepo", "pluginName", "marketplaceName", "workspacePath", "isBuiltIn", "isSystem"):
        if props.get(key):
            return False
    for key, expected in desired["properties"].items():
        value = props.get(key)
        if isinstance(expected, list):
            if sorted(value or []) != sorted(expected):
                return False
        elif isinstance(expected, dict):
            if not isinstance(value, dict) or any(value.get(k) != v for k, v in expected.items()):
                return False
            if any(value.get(k) for k in ("command", "prompt", "model")):
                return False
        elif key == "status" and allow_active:
            if value not in ("Paused", "Active"):
                return False
        elif value != expected:
            return False
    return True


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError("SRE Agent API redirected the request; refusing to send credentials.")


class AgentClient:
    def __init__(self, endpoint, token):
        self.endpoint = endpoint.rstrip("/")
        self.token = token
        self.opener = build_opener(NoRedirect())

    def request(self, method, kind, body):
        return self.send(method, f"/api/v2/extendedAgent/{kind}/{quote(body['name'], safe='')}", body)

    def send(self, method, path, body=None):
        data = json.dumps(body).encode() if method == "PUT" else None
        request = Request(self.endpoint + path, data=data, method=method, headers={
            "Authorization": f"Bearer {self.token}", "Content-Type": "application/json",
        })
        try:
            with self.opener.open(request, timeout=60) as response:
                if method == "PUT":
                    return None
                return json.load(response)
        except HTTPError as error:
            if method == "GET" and error.code == 404 and "json" in error.headers.get("Content-Type", "").lower():
                json.load(error)
                return None
            raise RuntimeError(f"SRE Agent {method} {path} failed with HTTP {error.code}.") from error


def apply_global_instructions(client):
    """Add the lab's source-control rules, keeping any text an operator wrote."""
    merged = merge_global_instructions(client.send("GET", GLOBAL_INSTRUCTIONS_PATH))
    if merged is None:
        return
    client.send("PUT", GLOBAL_INSTRUCTIONS_PATH, {"instructions": merged})
    for attempt in range(5):
        if merge_global_instructions(client.send("GET", GLOBAL_INSTRUCTIONS_PATH)) is None:
            return
        if attempt < 4:
            time.sleep(2)
    raise ValueError("Global instructions were not saved correctly.")


def reconcile(client, resources):
    """Create missing resources and verify them; never overwrite different resources."""
    existing = {}
    for kind, desired in resources:
        actual = client.request("GET", kind, desired)
        if actual is not None and not matches(actual, desired, allow_active=kind == "scheduledtasks"):
            raise ValueError(f"Existing {kind}/{desired['name']} differs from S1; reconcile it before continuing.")
        existing[kind] = actual
    task = existing["scheduledtasks"]
    if task and task["properties"]["status"] == "Active" and any(value is None for value in existing.values()):
        raise ValueError("Pause the active S1 task before restoring missing configuration.")
    for kind, desired in resources:
        if existing[kind] is not None:
            continue
        client.request("PUT", kind, desired)
        actual = None
        for attempt in range(5):
            actual = client.request("GET", kind, desired)
            if actual is not None and matches(actual, desired):
                break
            if attempt < 4:
                time.sleep(2)
        else:
            raise ValueError(f"Could not verify {kind}/{desired['name']}; leave the task paused.")
    print("S1 configuration verified. New scheduled tasks are paused; inspect the guard before enabling.")


def main():
    agent_id = azd_value("SRE_AGENT_ID")
    resource_group = azd_value("AZURE_RESOURCE_GROUP")
    subscription = azd_value("AZURE_SUBSCRIPTION_ID")
    current_subscription = azure("account", "show", "--query", "id", "-o", "tsv")
    agent = json.loads(azure("resource", "show", "--ids", agent_id, "-o", "json"))
    prefix = f"/subscriptions/{subscription}/resourcegroups/{resource_group}/providers/microsoft.app/agents/"
    action = agent.get("properties", {}).get("actionConfiguration", {})
    if (
        not agent_id or not resource_group or not subscription
        or current_subscription.lower() != subscription.lower()
        or agent.get("id", "").lower() != agent_id.lower()
        or not agent_id.lower().startswith(prefix.lower())
        or agent.get("resourceGroup", "").lower() != resource_group.lower()
        or action.get("accessLevel", "").lower() != "low"
        or action.get("mode", "").lower() != "review"
    ):
        raise ValueError("S1 requires the selected azd subscription and a Low-access, Review-mode agent.")
    endpoint = agent.get("properties", {}).get("agentEndpoint", "").rstrip("/")
    parsed = urlsplit(endpoint)
    if parsed.scheme != "https" or not parsed.hostname or not parsed.hostname.endswith(".azuresre.ai") or parsed.netloc != parsed.hostname or parsed.query or parsed.fragment:
        raise ValueError("Invalid SRE Agent endpoint.")
    token = azure("account", "get-access-token", "--resource", "https://azuresre.dev", "--query", "accessToken", "-o", "tsv")
    if not token:
        raise ValueError("Could not obtain an SRE Agent access token.")
    client = AgentClient(endpoint, token)
    apply_global_instructions(client)
    reconcile(client, desired_resources(resource_group))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, RuntimeError, OSError, yaml.YAMLError, subprocess.CalledProcessError, URLError) as exc:
        print(f"S1 post-provision failed: {exc}", file=sys.stderr)
        sys.exit(1)
