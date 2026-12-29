locals {
  checkout_investigator = yamldecode(file("${path.module}/../../../../recipes/zavatech-checkout-azmon-law-a2a/config/checkout-investigator.yaml")).spec
  checkout_a2a_enabled  = var.sreagent_data_s3_checkout_a2a == null ? false : var.sreagent_data_s3_checkout_a2a.enabled
}

resource "sreagent_subagent" "checkout_investigator" {
  provider = sreagent.checkout
  count    = local.checkout_a2a_enabled ? 1 : 0

  name                     = local.checkout_investigator.name
  handoff_description      = local.checkout_investigator.handoff_description
  instructions             = local.checkout_investigator.system_prompt
  tools                    = local.checkout_investigator.tools
  allow_as_top_level_agent = true
  allow_as_subagent        = false
  enable_skills            = false
}

resource "sreagent_a2a_incoming_connection" "checkout_platform" {
  provider = sreagent.checkout
  count    = local.checkout_a2a_enabled ? 1 : 0

  tenant_id           = lower(var.sreagent_data_s3_checkout_a2a.tenant_id)
  object_id           = lower(var.sreagent_data_s3_checkout_a2a.platform_principal_id)
  handler             = sreagent_subagent.checkout_investigator[0].name
  caller_display_name = "S3 platform agent"
  enabled             = true
  managed_identity_reference = {
    type        = "userAssigned"
    resource_id = var.sreagent_data_s3_checkout_a2a.platform_identity_id
  }
}

resource "sreagent_a2a_outgoing_connection" "platform_checkout" {
  count = local.checkout_a2a_enabled ? 1 : 0

  name           = "checkout-investigator"
  description    = "Request read-only checkout-api investigation in the S3 AKS lab."
  agent_card_url = "${trimsuffix(var.sreagent_data_s3_checkout_a2a.checkout_agent_endpoint, "/")}/.well-known/agent-card.json"
  enabled        = true
  managed_identity = {
    type  = "client_id"
    value = var.sreagent_data_s3_checkout_a2a.platform_client_id
  }

  depends_on = [sreagent_a2a_incoming_connection.checkout_platform]
}
