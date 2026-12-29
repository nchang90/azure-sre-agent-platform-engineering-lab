locals {
  checkout_agent_name       = "${substr(var.agent_name, 0, 43)}-checkout-${local.aks_suffix}"
  effective_identity_client = local.create_identity ? azurerm_user_assigned_identity.agent[0].client_id : data.azurerm_user_assigned_identity.existing[0].client_id
}

resource "azurerm_user_assigned_identity" "checkout_agent" {
  count               = local.s3_checkout_a2a ? 1 : 0
  name                = "${local.checkout_agent_name}-id"
  resource_group_name = azurerm_resource_group.agent.name
  location            = var.location
  tags                = var.tags
}

resource "azapi_resource" "checkout_agent" {
  count                     = local.s3_checkout_a2a ? 1 : 0
  schema_validation_enabled = false
  type                      = "Microsoft.App/agents@2026-11-01-preview"
  name                      = local.checkout_agent_name
  location                  = var.location
  parent_id                 = azurerm_resource_group.agent.id
  tags                      = var.tags
  response_export_values    = ["properties.agentEndpoint"]

  identity {
    type         = "SystemAssigned, UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.checkout_agent[0].id]
  }

  body = {
    properties = {
      knowledgeGraphConfiguration = {
        identity         = azurerm_user_assigned_identity.checkout_agent[0].id
        managedResources = [azurerm_resource_group.agent.id]
      }
      actionConfiguration = {
        accessLevel = "Low"
        identity    = azurerm_user_assigned_identity.checkout_agent[0].id
        mode        = "Review"
      }
      logConfiguration = {
        applicationInsightsConfiguration = {
          appId            = local.effective_ai_app_id
          connectionString = local.effective_ai_conn_str
        }
      }
      upgradeChannel        = var.upgrade_channel
      monthlyAgentUnitLimit = var.monthly_agent_unit_limit
      defaultModel = {
        provider = var.default_model_provider
        name     = var.default_model_name
      }
      experimentalSettings = {
        EnableWorkspaceTools = true
        EnableV2AgentLoop    = true
        EnableA2A            = true
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_role_assignment" "checkout_workspace_user" {
  count                = local.s3_checkout_a2a ? 1 : 0
  scope                = local.resolved_law_id
  role_definition_name = "Log Analytics Reader"
  principal_id         = azurerm_user_assigned_identity.checkout_agent[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "checkout_workspace_system" {
  count                = local.s3_checkout_a2a ? 1 : 0
  scope                = local.resolved_law_id
  role_definition_name = "Log Analytics Reader"
  principal_id         = azapi_resource.checkout_agent[0].identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "checkout_aks_reader" {
  count                = local.s3_checkout_a2a ? 1 : 0
  scope                = azurerm_kubernetes_cluster.aks[0].id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.checkout_agent[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "checkout_deployer_admin" {
  count              = local.s3_checkout_a2a ? 1 : 0
  scope              = azapi_resource.checkout_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_admin_role_id}"
  principal_id       = data.azurerm_client_config.current.object_id
}

resource "azurerm_role_assignment" "checkout_a2a_caller" {
  count              = local.s3_checkout_a2a ? 1 : 0
  scope              = azapi_resource.checkout_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/40c75cfd-e05f-496e-ab43-b82ca3eb3a16"
  principal_id       = local.effective_principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "checkout_a2a_standard_user" {
  count              = local.s3_checkout_a2a ? 1 : 0
  scope              = azapi_resource.checkout_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_standard_user_role_id}"
  principal_id       = local.effective_principal_id
  principal_type     = "ServicePrincipal"
}

resource "azapi_resource" "checkout_log_analytics" {
  count                     = local.s3_checkout_a2a ? 1 : 0
  schema_validation_enabled = false
  type                      = "Microsoft.App/agents/connectors@2026-01-01"
  name                      = "log-analytics"
  parent_id                 = azapi_resource.checkout_agent[0].id
  body = {
    properties = local.log_analytics_connector.properties
  }

  depends_on = [azurerm_role_assignment.checkout_workspace_system]

  retry = {
    error_message_regex  = ["context deadline exceeded"]
    interval_seconds     = 30
    max_interval_seconds = 300
  }

  timeouts {
    create = "30m"
    read   = "30m"
    update = "30m"
    delete = "30m"
  }
}
