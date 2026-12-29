variable "sreagent_data_agent_resource_id" {
  type        = string
  description = "Resource ID of an existing SRE Agent from Terraform or azd."
}

variable "sreagent_data_s3_checkout_a2a" {
  description = "Control-plane outputs for the S3 checkout A2A recipe; null excludes it."
  type = object({
    checkout_agent_id       = string
    checkout_agent_endpoint = string
    platform_identity_id    = string
    platform_principal_id   = string
    platform_client_id      = string
    tenant_id               = string
    enabled                 = optional(bool, true)
  })
  default = null

  validation {
    condition = var.sreagent_data_s3_checkout_a2a == null ? true : (
      can(regex("^https://[^/]+\\.azuresre\\.ai/?$", var.sreagent_data_s3_checkout_a2a.checkout_agent_endpoint))
    )
    error_message = "The checkout agent must have a valid Azure SRE Agent HTTPS endpoint."
  }
}

variable "sreagent_data_catalog" {
  description = "Optional scenario-scoped catalog for provider-managed prompts, skills and knowledge files."
  type = object({
    scenario                 = string
    runtime_stack            = string
    include_servicenow_skill = optional(bool, false)
  })
  default = null

  validation {
    condition = var.sreagent_data_catalog == null ? true : (
      contains(["s1", "s2", "s3", "s4", "s5", "s6"], var.sreagent_data_catalog.scenario) &&
      contains(["containerapps", "webapp", "aks", "none"], var.sreagent_data_catalog.runtime_stack) &&
      (!var.sreagent_data_catalog.include_servicenow_skill || var.sreagent_data_catalog.runtime_stack == "aks")
    )
    error_message = "The catalog must select a supported scenario and runtime; ServiceNow tools are scoped to AKS."
  }
}

variable "runtime_stack" {
  type        = string
  description = "Application runtime used to select the S2 common prompt."
  default     = "containerapps"

  validation {
    condition     = contains(["containerapps", "webapp"], var.runtime_stack)
    error_message = "runtime_stack must be containerapps or webapp."
  }
}

variable "sreagent_data_common_prompts" {
  type        = set(string)
  description = "Common prompt names selected by the current environment's catalog."
  default     = []

  validation {
    condition = length(setsubtract(var.sreagent_data_common_prompts, toset([
      "investigation-guidelines",
      "safety-rules",
      "s2-orders-api-runtime",
      "s3-aks-incident",
      "s4-alert-response",
    ]))) == 0
    error_message = "common_prompts contains an unknown catalog entry."
  }

}

variable "sreagent_data_skills" {
  type        = set(string)
  description = "Skills selected by the current environment's catalog; empty until explicitly adopted."
  default     = []

  validation {
    condition = length(setsubtract(var.sreagent_data_skills, toset([
      "aks-change-triage-rollback", "azure-cost", "azure-kubernetes",
      "containerapps-500-diagnostics", "containerapps-latency-diagnostics",
      "evidence-before-after", "incident-orchestrator-coordination",
      "incident-root-cause-analysis", "investigate-azure-alerts",
      "servicenow-incident-update", "triage-app-errors",
    ]))) == 0
    error_message = "skills contains an unknown catalog entry."
  }
}

variable "sreagent_data_subagents" {
  type        = set(string)
  description = "Subagents selected by the current environment's catalog; empty until explicitly adopted."
  default     = []

  validation {
    condition = length(setsubtract(var.sreagent_data_subagents, toset([
      "aks-remediator", "aks-triage-agent", "alert-investigator",
      "incident-comms-agent", "incident-orchestrator", "incident-summary-agent",
      "issue-triager", "pim-elevation", "triage-agent",
    ]))) == 0
    error_message = "subagents contains an unknown catalog entry."
  }

}

variable "sreagent_data_knowledge_files" {
  type        = set(string)
  description = "Knowledge files selected by the current environment's catalog; empty until explicitly adopted."
  default     = []

  validation {
    condition = length(setsubtract(var.sreagent_data_knowledge_files, toset([
      "aks-network-connectivity.md", "aks-pod-failures.md",
      "aks-resource-exhaustion.md", "github-issue-triage.md",
      "http-500-errors.md", "incident-report.md", "on-call-handoff.md",
      "orders-architecture.md",
    ]))) == 0
    error_message = "knowledge_files contains an unknown catalog entry."
  }
}

variable "sreagent_data_repository_url" {
  type        = string
  description = "Canonical HTTPS URL of the GitHub repository; null excludes it from this state."
  default     = null
}
