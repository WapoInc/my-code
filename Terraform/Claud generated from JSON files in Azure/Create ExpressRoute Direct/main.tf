locals {
  port_tags = lookup(var.tags_by_resource, "Microsoft.Network/expressRoutePorts", {})
  rg_tags   = lookup(var.tags_by_resource, "Microsoft.Resources/resourceGroups", {})
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.rg_tags
}

resource "azurerm_express_route_port" "this" {
  for_each = toset(concat([var.name], var.port_names))

  name                = each.value
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  peering_location    = var.peering_location
  bandwidth_in_gbps   = var.bandwidth_in_gbps
  encapsulation       = var.encapsulation
  billing_type        = var.billing_type

  tags = local.port_tags
}
