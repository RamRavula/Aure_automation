variable "project" {
  description = "Short project name used in resource names (lowercase letters/numbers)."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.project))
    error_message = "project must be 2-10 lowercase letters or numbers."
  }
}

variable "environment" {
  description = "Environment name (dev, test, prod)."
  type        = string
  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be dev, test or prod."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus"
}

variable "vnet_address_space" {
  description = "Address space for the workload VNet."
  type        = list(string)
  default     = ["10.20.0.0/16"]
}

variable "pe_subnet_prefix" {
  description = "Address prefix for the private endpoint subnet."
  type        = string
  default     = "10.20.1.0/24"
}

variable "sql_admin_login" {
  description = "SQL authentication admin login (password is generated and stored in Key Vault)."
  type        = string
  default     = "sqladminuser"
}

variable "entra_admin" {
  description = "Optional Entra ID (Azure AD) admin for the SQL servers - ideally a group."
  type = object({
    login_username = string
    object_id      = string
  })
  default = null
}

variable "sql_servers" {
  description = "Map of SQL logical servers to create, each with its databases."
  type = map(object({
    databases = map(object({
      sku_name              = string
      max_size_gb           = number
      zone_redundant        = optional(bool, false)
      backup_retention_days = optional(number, 7)
    }))
  }))
}

variable "log_retention_days" {
  description = "Log Analytics retention in days."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Extra tags applied to every resource."
  type        = map(string)
  default     = {}
}
