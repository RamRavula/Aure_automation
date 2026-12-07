data "azurerm_client_config" "current" {}

# Short random suffix keeps globally-unique names (SQL server, Key Vault) collision-free
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  name_base = "${var.project}-${var.environment}"
  suffix    = random_string.suffix.result

  tags = merge({
    project     = var.project
    environment = var.environment
    managedBy   = "terraform"
    repo        = "Azure_GitHub_Actions"
  }, var.tags)

  # Flatten { server => { databases } } into one map keyed "server-db"
  databases = merge([
    for server_key, server in var.sql_servers : {
      for db_key, db in server.databases :
      "${server_key}-${db_key}" => merge(db, {
        server_key = server_key
        name       = db_key
      })
    }
  ]...)
}

# ---------- Resource group ---------------------------------------------------
resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name_base}-eus"
  location = var.location
  tags     = local.tags
}

# ---------- Monitoring -------------------------------------------------------
resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name_base}-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  tags                = local.tags
}
