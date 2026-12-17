output "id" {
  description = "Resource ID of the ExpressRoute Direct port."
  value       = azurerm_express_route_port.this[var.name].id
}

output "mtu" {
  description = "MTU of the physical ports (set by Azure)."
  value       = azurerm_express_route_port.this[var.name].mtu
}

output "ethertype" {
  value = azurerm_express_route_port.this[var.name].ethertype
}

output "link1" {
  value = azurerm_express_route_port.this[var.name].link1
}

output "link2" {
  value = azurerm_express_route_port.this[var.name].link2
}
