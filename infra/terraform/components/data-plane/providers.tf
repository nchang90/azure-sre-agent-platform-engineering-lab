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
  preview           = var.sreagent_data_s3_checkout_a2a != null
}

provider "sreagent" {
  alias             = "checkout"
  agent_resource_id = var.sreagent_data_s3_checkout_a2a == null ? var.sreagent_data_agent_resource_id : var.sreagent_data_s3_checkout_a2a.checkout_agent_id
  preview           = var.sreagent_data_s3_checkout_a2a != null
}
