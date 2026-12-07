project     = "sqldemo"
environment = "dev"
location    = "eastus"

vnet_address_space = ["10.20.0.0/16"]
pe_subnet_prefix   = "10.20.1.0/24"

sql_admin_login = "sqladminuser"

# Optional: Entra ID group as SQL admin (recommended)
# entra_admin = {
#   login_username = "sg-sql-admins"
#   object_id      = "00000000-0000-0000-0000-000000000000"
# }

# Two Azure SQL servers in East US, one database each
sql_servers = {
  sql01 = {
    databases = {
      appdb = {
        sku_name    = "S0"
        max_size_gb = 10
      }
    }
  }
  sql02 = {
    databases = {
      reportdb = {
        sku_name    = "S0"
        max_size_gb = 10
      }
    }
  }
}

tags = {
  owner      = "platform-team"
  costCenter = "it-001"
}
