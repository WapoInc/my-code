output "bootDiagnosticsStorageAccountName" {
  value = azurerm_storage_account.boot_diagnostics.name
}

output "logAnalyticsWorkspaceName" {
  value = azurerm_log_analytics_workspace.this.name
}

output "logAnalyticsWorkspaceId" {
  value = azurerm_log_analytics_workspace.this.id
}

output "firewallDiagnosticSettingName" {
  value = azurerm_monitor_diagnostic_setting.firewall.name
}

output "networkRuleTableName" {
  value = "AZFWNetworkRule"
}

output "networkRuleSampleQuery" {
  value = "AZFWNetworkRule | where TimeGenerated > ago(1h) | order by TimeGenerated desc"
}

output "firewallPrivateIpAddress" {
  value = azurerm_firewall.this.ip_configuration[0].private_ip_address
}

output "firewallPublicIpAddress" {
  value = azurerm_public_ip.firewall.ip_address
}

output "onpremGatewayPublicIpAddress" {
  value = azurerm_public_ip.onprem_gateway.ip_address
}

output "azureGatewayPublicIpAddress" {
  value = azurerm_public_ip.azure_gateway.ip_address
}

output "vpnGatewaySkuName" {
  value = var.vpn_gateway_sku
}

output "onpremVmPublicIpAddresses" {
  value = { for name, pip in azurerm_public_ip.onprem_vm : name => pip.ip_address }
}
