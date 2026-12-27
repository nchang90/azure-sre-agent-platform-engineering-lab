terraform {
  required_version = ">= 1.7"

  required_providers {
    sreagent = {
      source  = "microsoft/sreagent"
      version = "= 0.1.2"
    }
  }

  backend "azurerm" {}
}

provider "sreagent" {
  agent_resource_id = var.sreagent_data_agent_resource_id
}
