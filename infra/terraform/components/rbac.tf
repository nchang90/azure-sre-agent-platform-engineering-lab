resource "azurerm_role_assignment" "monitoring_contributor" {
  scope              = data.azurerm_subscription.current.id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/749f88d5-cbae-40b8-bcfc-e573ddc772fa"
  principal_id       = local.effective_principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "monitoring_reader" {
  scope                = azurerm_resource_group.agent.id
  role_definition_name = "Monitoring Reader"
  principal_id         = local.effective_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "self_log_reader" {
  scope                = azurerm_resource_group.agent.id
  role_definition_name = "Log Analytics Reader"
  principal_id         = local.effective_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "orders_api_action_contributor" {
  count                = local.apps_enabled && lower(var.access_level) == "high" ? 1 : 0
  scope                = azurerm_container_app.orders_api[0].id
  role_definition_name = "Contributor"
  principal_id         = local.effective_principal_id
  principal_type       = "ServicePrincipal"
}

# S2 on App Service: the agent may read and update this one app's settings.
# It cannot restart, stop, deploy to or delete the app.
resource "azurerm_role_definition" "orders_api_settings_operator" {
  count       = local.scenario_value == "s2" && local.webapps_enabled && lower(var.access_level) == "high" ? 1 : 0
  name        = "SRE Lab S2 App Settings Operator ${local.suffix}"
  scope       = azurerm_resource_group.agent.id
  description = "Read and update App Service configuration for the S2 lab app."

  permissions {
    actions = [
      "Microsoft.Web/sites/read",
      "Microsoft.Web/sites/config/read",
      "Microsoft.Web/sites/config/write",
      "Microsoft.Web/sites/config/list/action",
    ]
  }

  assignable_scopes = [azurerm_resource_group.agent.id]
}

resource "azurerm_role_assignment" "orders_api_settings_operator" {
  count              = length(azurerm_role_definition.orders_api_settings_operator)
  scope              = azurerm_linux_web_app.orders_api[0].id
  role_definition_id = azurerm_role_definition.orders_api_settings_operator[0].role_definition_resource_id
  principal_id       = local.effective_principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "aks_action_contributor" {
  count                = local.aks_enabled && lower(var.access_level) == "high" ? 1 : 0
  scope                = azurerm_kubernetes_cluster.aks[0].id
  role_definition_name = "Contributor"
  principal_id         = local.effective_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "deployer_admin" {
  count              = var.deploy_sre_agent ? 1 : 0
  scope              = azapi_resource.sre_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_admin_role_id}"
  principal_id       = data.azurerm_client_config.current.object_id
}


resource "azurerm_role_assignment" "uami_admin" {
  count              = var.deploy_sre_agent ? 1 : 0
  scope              = azapi_resource.sre_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_admin_role_id}"
  principal_id       = local.effective_principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "standard_user_principals" {
  for_each           = var.deploy_sre_agent ? toset(var.standard_user_principal_ids) : toset([])
  scope              = azapi_resource.sre_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_standard_user_role_id}"
  principal_id       = each.value
}

resource "azurerm_role_assignment" "admin_principals" {
  for_each           = var.deploy_sre_agent ? toset(var.admin_principal_ids) : toset([])
  scope              = azapi_resource.sre_agent[0].id
  role_definition_id = "/subscriptions/${data.azurerm_subscription.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${local.sre_agent_admin_role_id}"
  principal_id       = each.value
}
