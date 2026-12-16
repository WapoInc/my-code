output "id" {
  description = "Resource ID of the ExpressRoute Direct port."
  value       = azurerm_express_route_port.this.id
}

output "mtu" {
  description = "MTU of the physical ports (set by Azure)."
  value       = azurerm_express_route_port.this.mtu
}

output "ethertype" {
  value = azurerm_express_route_port.this.ethertype
}

output "link1" {
  value = azurerm_express_route_port.this.link1
}

output "link2" {
  value = azurerm_express_route_port.this.link2
}
