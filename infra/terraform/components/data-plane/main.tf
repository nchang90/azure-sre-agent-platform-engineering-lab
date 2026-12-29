locals {
  prompt_directory = "${path.module}/../../../../recipes/azmon-lawappinsights/config/common-prompts"
  prompt_runtime   = var.sreagent_data_catalog == null ? var.runtime_stack : (var.sreagent_data_catalog.runtime_stack == "webapp" ? "webapp" : "containerapps")
  prompt_files = {
    investigation-guidelines = "investigation-guidelines.yaml"
    safety-rules             = "safety-rules.yaml"
    s2-orders-api-runtime    = "s2-orders-api-runtime-${local.prompt_runtime}.yaml"
    s3-aks-incident          = "s3-aks-incident.yaml"
    s4-alert-response        = "s4-alert-response.yaml"
  }
  skill_tools = jsondecode(file("${path.module}/../../../../scripts/skill-tools.json"))
  subagent_files = {
    aks-remediator         = "recipes/azmon-lawappinsights/agents/aks-remediator.yaml"
    aks-triage-agent       = "recipes/alert-response-incident-operations/config/subagents/aks-triage-agent.yaml"
    alert-investigator     = "recipes/azmon-lawappinsights/agents/alert-investigator.yaml"
    incident-comms-agent   = "recipes/alert-response-incident-operations/config/subagents/incident-comms-agent.yaml"
    incident-orchestrator  = "recipes/azmon-lawappinsights/agents/orchestrator-agent.yaml"
    incident-summary-agent = "recipes/alert-response-incident-operations/config/subagents/incident-summary-agent.yaml"
    issue-triager          = "recipes/azmon-lawappinsights/agents/issue-triager.yaml"
    pim-elevation          = "recipes/azmon-lawappinsights/agents/pim-elevation-agent.yaml"
    triage-agent           = "recipes/azmon-lawappinsights/agents/triage-agent.yaml"
  }
  subagents = {
    for name in var.sreagent_data_subagents :
    name => yamldecode(file("${path.module}/../../../../${local.subagent_files[name]}")).spec
  }

  s1_task = yamldecode(file("${path.module}/../../../../recipes/azmon-lawappinsights/automations/scheduled-tasks/s1-daily-health-check.yaml"))
  s1_hook = yamldecode(file("${path.module}/../../../../recipes/azmon-lawappinsights/config/hooks/s1-deny-azure-cli-writes.yaml"))
  s1_read_tools = toset([
    "RunAzCliReadCommands", "QueryAppInsightsUsingAppId", "QueryLogAnalyticsByWorkspaceId", "SearchMemory"
  ])
  s1_investigator_tools = toset(yamldecode(file("${path.module}/../../../../${local.subagent_files["alert-investigator"]}")).spec.tools)
  s1_scope_valid        = var.sreagent_data_s1_health_check == null ? true : try(lower(split("/", var.sreagent_data_agent_resource_id)[4]) == lower(var.sreagent_data_s1_health_check.resource_group), false)

  catalog           = yamldecode(file("${path.module}/catalog.yaml"))
  catalog_profile   = var.sreagent_data_catalog == null ? "disabled" : local.catalog.scenarios[var.sreagent_data_catalog.scenario][var.sreagent_data_catalog.runtime_stack]
  catalog_selection = local.catalog.profiles[local.catalog_profile]
  servicenow_skill = var.sreagent_data_catalog == null ? toset([]) : (
    var.sreagent_data_catalog.include_servicenow_skill ? toset(["servicenow-incident-update"]) : toset([])
  )
  s1_skill  = var.sreagent_data_s1_health_check == null ? toset([]) : toset(["investigate-azure-alerts"])
  prompts   = setunion(var.sreagent_data_common_prompts, toset(local.catalog.prompts[local.catalog_selection.prompts]))
  skills    = setunion(var.sreagent_data_skills, toset(local.catalog.skills[local.catalog_selection.skills]), local.servicenow_skill, local.s1_skill)
  knowledge = setunion(var.sreagent_data_knowledge_files, toset(local.catalog.knowledge[local.catalog_selection.knowledge]))
}

resource "sreagent_hook" "s1_guard" {
  count = var.sreagent_data_s1_health_check == null ? 0 : 1

  name            = local.s1_hook.metadata.name
  event_type      = local.s1_hook.spec.eventType
  activation_mode = local.s1_hook.spec.activationMode
  description     = local.s1_hook.spec.description
  type            = local.s1_hook.spec.hook.type
  matcher         = local.s1_hook.spec.hook.matcher
  fail_mode       = local.s1_hook.spec.hook.failMode
  script          = local.s1_hook.spec.hook.script

  lifecycle {
    precondition {
      condition     = local.s1_scope_valid
      error_message = "The S1 resource group must match the SRE Agent resource group."
    }

    precondition {
      condition = (
        local.s1_hook.spec.eventType == "PreToolUse" &&
        local.s1_hook.spec.activationMode == "always" &&
        local.s1_hook.spec.hook.type == "command" &&
        lower(local.s1_hook.spec.hook.failMode) == "block" &&
        local.s1_hook.spec.hook.matcher == "^RunAzCliWriteCommands$"
      )
      error_message = "S1 requires the fail-closed Azure CLI write guard."
    }
  }
}

resource "sreagent_subagent" "s1_investigator" {
  count = var.sreagent_data_s1_health_check == null ? 0 : 1

  name                = local.s1_task.spec.handlingAgent
  handoff_description = "Reviews S1 resource health and telemetry using read-only tools."
  instructions        = "Perform read-only health reviews for resource group ${var.sreagent_data_s1_health_check.resource_group}. Use Azure Monitor and available Log Analytics data. Cite evidence and timestamps; distinguish missing data from health. Recommend next checks. Never change resources or create incidents."
  tools               = local.s1_investigator_tools
  allowed_skills      = [sreagent_skill.lab["investigate-azure-alerts"].name]
  enable_skills       = true
  mcp_tools           = []
  common_tools        = []

  lifecycle {
    precondition {
      condition     = local.s1_scope_valid
      error_message = "The S1 resource group must match the SRE Agent resource group."
    }

    precondition {
      condition     = length(local.s1_investigator_tools) > 0 && length(setsubtract(local.s1_investigator_tools, local.s1_read_tools)) == 0
      error_message = "The S1 investigator must only use approved read-only tools."
    }
  }
}

resource "sreagent_scheduled_task" "s1_health_check" {
  count = var.sreagent_data_s1_health_check == null ? 0 : 1

  name            = local.s1_task.metadata.name
  description     = local.s1_task.spec.description
  cron_expression = local.s1_task.spec.schedule
  agent_prompt    = replace(local.s1_task.spec.prompt, "{resource_group}", var.sreagent_data_s1_health_check.resource_group)
  agent           = sreagent_subagent.s1_investigator[0].name
  agent_mode      = "review"
  enabled         = var.sreagent_data_s1_health_check.enabled

  depends_on = [sreagent_hook.s1_guard]
}

resource "sreagent_common_prompt" "lab" {
  for_each = local.prompts

  name   = each.key
  prompt = yamldecode(file("${local.prompt_directory}/${local.prompt_files[each.key]}")).spec.prompt
}

resource "sreagent_skill" "lab" {
  for_each = local.skills

  name          = each.key
  skill_content = file("${path.module}/../../../../.github/skills/${each.key}/SKILL.md")
  description   = yamldecode(split("---", file("${path.module}/../../../../.github/skills/${each.key}/SKILL.md"))[1]).description
  tools         = local.skill_tools[each.key]

  lifecycle {
    precondition {
      condition     = each.key != "investigate-azure-alerts" || local.s1_scope_valid
      error_message = "The S1 resource group must match the SRE Agent resource group."
    }

    precondition {
      condition     = each.key != "investigate-azure-alerts" || var.sreagent_data_s1_health_check == null || (length(local.skill_tools[each.key]) > 0 && length(setsubtract(toset(local.skill_tools[each.key]), local.s1_read_tools)) == 0)
      error_message = "The S1 alert skill must only use approved read-only tools."
    }
  }
}

resource "sreagent_knowledge_file" "lab" {
  for_each = local.knowledge

  name      = trimsuffix(each.key, ".md")
  file_name = each.key
  content   = file("${path.module}/../../../../knowledge-base/${each.key}")
}

resource "sreagent_repository" "lab" {
  count = var.sreagent_data_repository_url == null ? 0 : 1

  name        = "github-repo"
  url         = var.sreagent_data_repository_url
  branch      = "main"
  description = "Connected GitHub repository for deployment and change correlation"
}

resource "sreagent_subagent" "lab" {
  for_each = local.subagents

  name                = each.key
  handoff_description = each.value.handoff_description
  instructions        = each.value.system_prompt
  tools               = try(each.value.tools, [])
  common_prompts      = [for prompt in sreagent_common_prompt.lab : prompt.name]
  llm_model_name      = try(each.value.model, null)
}
