# ---------- Key Vault for generated SQL admin passwords ----------------------
resource "azurerm_key_vault" "this" {
  name                       = "kv-${local.name_base}-${local.suffix}" # max 24 chars
  location                   = azurerm_resource_group.this.location
  resource_group_name        = azurerm_resource_group.this.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = var.environment == "prod"
  tags                       = local.tags

  # GitHub-hosted runners have no fixed IP, so the data plane stays reachable
  # but is protected by Entra ID + RBAC. For prod, use self-hosted runners in
  # the VNet and set default_action = "Deny" with a Key Vault private endpoint.
  network_acls {
    default_action = "Allow"
    bypass         = "AzureServices"
  }
}

# Pipeline identity needs data-plane rights to write the secrets
resource "azurerm_role_assignment" "kv_deployer" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# RBAC propagation can take up to a minute
resource "time_sleep" "kv_rbac_propagation" {
  depends_on      = [azurerm_role_assignment.kv_deployer]
  create_duration = "60s"
}

resource "random_password" "sql_admin" {
  for_each = var.sql_servers

  length           = 24
  special          = true
  override_special = "!#%*()-_=+[]{}:?"
  min_lower        = 2
  min_upper        = 2
  min_numeric      = 2
  min_special      = 2
}

resource "azurerm_key_vault_secret" "sql_admin_password" {
  for_each = var.sql_servers

  name         = "${each.key}-admin-password"
  value        = random_password.sql_admin[each.key].result
  key_vault_id = azurerm_key_vault.this.id
  content_type = "SQL admin password for ${azurerm_mssql_server.this[each.key].name} (login: ${var.sql_admin_login})"
  tags         = local.tags

  depends_on = [time_sleep.kv_rbac_propagation]
}
