variable "subscription_id" {
  description = "Azure subscription ID. If omitted, set ARM_SUBSCRIPTION_ID."
  type        = string
  default     = null
}

variable "resource_group_name" {
  description = "Name of the existing resource group to deploy into."
  type        = string
}

variable "location" {
  description = "Azure region for all resources. Defaults to the existing resource group's location."
  type        = string
  default     = null
}

variable "admin_username" {
  description = "Administrator username for the Linux virtual machines."
  type        = string
  default     = "adminazure"
}

variable "admin_password" {
  description = "Administrator password for the Linux virtual machines."
  type        = string
  sensitive   = true
}

variable "ssh_source_cidr" {
  description = "Your public IPv4 address followed by /32, allowed to SSH to both on-prem VMs."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.ssh_source_cidr)) && can(regex("/32$", var.ssh_source_cidr))
    error_message = "ssh_source_cidr must be a single IPv4 address followed by /32; wider networks and IPv6 are not allowed."
  }
}

variable "vpn_gateway_sku" {
  description = "Smallest Azure VPN Gateway SKU that supports availability zones."
  type        = string
  default     = "VpnGw1AZ"

  validation {
    condition     = var.vpn_gateway_sku == "VpnGw1AZ"
    error_message = "The instructor lab requires the VpnGw1AZ SKU."
  }
}

variable "vpn_shared_key" {
  description = "Pre-shared key used by both reciprocal IPsec VPN connections."
  type        = string
  sensitive   = true

  validation {
    condition     = length(trimspace(var.vpn_shared_key)) > 0
    error_message = "The VPN pre-shared key cannot be empty or whitespace."
  }
}

variable "log_analytics_workspace_name" {
  description = "Name of the Log Analytics workspace that receives Azure Firewall logs."
  type        = string
  default     = "law-mea-tech-community-day"
}

variable "log_analytics_retention_in_days" {
  description = "Log Analytics retention period in days."
  type        = number
  default     = 30

  validation {
    condition     = var.log_analytics_retention_in_days >= 30 && floor(var.log_analytics_retention_in_days) == var.log_analytics_retention_in_days
    error_message = "Log Analytics retention must be a whole number of at least 30 days."
  }
}

variable "tags" {
  description = "Optional resource tags."
  type        = map(string)
  default = {
    workload    = "MEA-Tech-Community-Day"
    environment = "Lab"
  }
}
