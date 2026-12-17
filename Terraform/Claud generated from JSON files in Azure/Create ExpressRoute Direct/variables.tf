variable "resource_group_name" {
  description = "Name of the resource group Terraform creates for the ExpressRoute Direct port."
  type        = string

  validation {
    # Azure RG names: 1-90 chars, letters, digits, underscores, hyphens, periods, parentheses; no spaces; can't end in a period.
    condition     = can(regex("^[-\\w.()]{1,90}$", var.resource_group_name)) && !endswith(var.resource_group_name, ".")
    error_message = "resource_group_name may only contain letters, digits, underscores, hyphens, periods and parentheses (no spaces), max 90 chars, and must not end with a period."
  }
}

variable "name" {
  description = "Name of the ExpressRoute Direct port to create and show in outputs."
  type        = string
}

variable "port_names" {
  description = "Previously deployed port names to retain. deploy.sh populates this from local state; include all existing names when running Terraform directly."
  type        = list(string)
  default     = []
}

variable "location" {
  description = "Azure region for the port resource."
  type        = string
}

variable "peering_location" {
  description = "ExpressRoute Direct peering location."
  type        = string
}

variable "bandwidth_in_gbps" {
  description = "Port bandwidth in Gbps (10 or 100)."
  type        = number

  validation {
    condition     = contains([10, 100], var.bandwidth_in_gbps)
    error_message = "bandwidth_in_gbps must be 10 or 100."
  }
}

variable "encapsulation" {
  description = "Encapsulation method on the physical ports."
  type        = string

  validation {
    condition     = contains(["Dot1Q", "QinQ"], var.encapsulation)
    error_message = "encapsulation must be Dot1Q or QinQ."
  }
}

variable "billing_type" {
  description = "Billing type of the port."
  type        = string

  validation {
    condition     = contains(["MeteredData", "UnlimitedData"], var.billing_type)
    error_message = "billing_type must be MeteredData or UnlimitedData."
  }
}

variable "tags_by_resource" {
  description = "Optional tags keyed by resource type, mirroring the ARM tagsByResource parameter."
  type        = map(map(string))
  default     = {}
}
