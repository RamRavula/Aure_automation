# ---------- Azure SQL logical servers ----------------------------------------
resource "azurerm_mssql_server" "this" {
  for_each = var.sql_servers

  name                          = "sql-${var.project}-${each.key}-${var.environment}-${local.suffix}"
  resource_group_name           = azurerm_resource_group.this.name
  location                      = azurerm_resource_group.this.location
  version                       = "12.0"
  administrator_login           = var.sql_admin_login
  administrator_login_password  = random_password.sql_admin[each.key].result
  minimum_tls_version           = "1.2"
  public_network_access_enabled = false # reachable only through the private endpoint
  tags                          = local.tags

  identity {
    type = "SystemAssigned"
  }

  dynamic "azuread_administrator" {
    for_each = var.entra_admin == null ? [] : [var.entra_admin]
    content {
      login_username              = azuread_administrator.value.login_username
      object_id                   = azuread_administrator.value.object_id
      tenant_id                   = data.azurerm_client_config.current.tenant_id
      azuread_authentication_only = false
    }
  }
}

# ---------- Databases --------------------------------------------------------
resource "azurerm_mssql_database" "this" {
  for_each = local.databases

  name           = each.value.name
  server_id      = azurerm_mssql_server.this[each.value.server_key].id
  sku_name       = each.value.sku_name
  max_size_gb    = each.value.max_size_gb
  zone_redundant = each.value.zone_redundant
  collation      = "SQL_Latin1_General_CP1_CI_AS"
  tags           = local.tags

  short_term_retention_policy {
    retention_days = each.value.backup_retention_days
  }

  lifecycle {
    prevent_destroy = false # set true for prod to block accidental deletes
  }
}

# ---------- Private endpoints -------------------------------------------------
resource "azurerm_private_endpoint" "sql" {
  for_each = var.sql_servers

  name                          = "pe-${azurerm_mssql_server.this[each.key].name}"
  location                      = azurerm_resource_group.this.location
  resource_group_name           = azurerm_resource_group.this.name
  subnet_id                     = azurerm_subnet.private_endpoints.id
  custom_network_interface_name = "nic-pe-${azurerm_mssql_server.this[each.key].name}"
  tags                          = local.tags

  private_service_connection {
    name                           = "psc-${azurerm_mssql_server.this[each.key].name}"
    private_connection_resource_id = azurerm_mssql_server.this[each.key].id
    subresource_names              = ["sqlServer"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.sql.id]
  }

  depends_on = [azurerm_private_dns_zone_virtual_network_link.sql]
}

# ---------- Microsoft Defender for SQL alerts --------------------------------
resource "azurerm_mssql_server_security_alert_policy" "this" {
  for_each = var.sql_servers

  resource_group_name = azurerm_resource_group.this.name
  server_name         = azurerm_mssql_server.this[each.key].name
  state               = "Enabled"
}

# ---------- Auditing -> Log Analytics ----------------------------------------
# Server-level audit events flow through a diagnostic setting on the master DB
resource "azurerm_monitor_diagnostic_setting" "sql_master" {
  for_each = var.sql_servers

  name                       = "diag-audit-to-law"
  target_resource_id         = "${azurerm_mssql_server.this[each.key].id}/databases/master"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  enabled_log {
    category = "SQLSecurityAuditEvents"
  }
}

resource "azurerm_mssql_server_extended_auditing_policy" "this" {
  for_each = var.sql_servers

  server_id              = azurerm_mssql_server.this[each.key].id
  log_monitoring_enabled = true

  depends_on = [azurerm_monitor_diagnostic_setting.sql_master]
}

# Per-database operational logs
resource "azurerm_monitor_diagnostic_setting" "sql_db" {
  for_each = local.databases

  name                       = "diag-to-law"
  target_resource_id         = azurerm_mssql_database.this[each.key].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  enabled_log {
    category = "Errors"
  }
  enabled_log {
    category = "Timeouts"
  }
  enabled_log {
    category = "Blocks"
  }
  enabled_log {
    category = "Deadlocks"
  }
}
