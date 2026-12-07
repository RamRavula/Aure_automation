output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "sql_servers" {
  description = "SQL server FQDNs and private endpoint IPs."
  value = {
    for k, s in azurerm_mssql_server.this : k => {
      name       = s.name
      fqdn       = s.fully_qualified_domain_name
      private_ip = azurerm_private_endpoint.sql[k].private_service_connection[0].private_ip_address
    }
  }
}

output "databases" {
  description = "Database IDs keyed by server-db."
  value       = { for k, d in azurerm_mssql_database.this : k => d.id }
}

output "key_vault_name" {
  description = "Key Vault holding the SQL admin passwords (<server>-admin-password)."
  value       = azurerm_key_vault.this.name
}

output "log_analytics_workspace_id" {
  value = azurerm_log_analytics_workspace.this.id
}
