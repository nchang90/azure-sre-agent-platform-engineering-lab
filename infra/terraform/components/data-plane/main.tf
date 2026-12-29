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

  catalog           = yamldecode(file("${path.module}/catalog.yaml"))
  catalog_profile   = var.sreagent_data_catalog == null ? "disabled" : local.catalog.scenarios[var.sreagent_data_catalog.scenario][var.sreagent_data_catalog.runtime_stack]
  catalog_selection = local.catalog.profiles[local.catalog_profile]
  servicenow_skill = var.sreagent_data_catalog == null ? toset([]) : (
    var.sreagent_data_catalog.include_servicenow_skill ? toset(["servicenow-incident-update"]) : toset([])
  )
  prompts   = setunion(var.sreagent_data_common_prompts, toset(local.catalog.prompts[local.catalog_selection.prompts]))
  skills    = setunion(var.sreagent_data_skills, toset(local.catalog.skills[local.catalog_selection.skills]), local.servicenow_skill)
  knowledge = setunion(var.sreagent_data_knowledge_files, toset(local.catalog.knowledge[local.catalog_selection.knowledge]))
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
