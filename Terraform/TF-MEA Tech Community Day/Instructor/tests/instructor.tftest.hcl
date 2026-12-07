mock_provider "azurerm" {
  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworks/test-vnet/subnets/test-subnet"
    }
  }

  mock_resource "azurerm_public_ip" {
    defaults = {
      id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/publicIPAddresses/test-pip"
      ip_address = "203.0.113.10"
    }
  }

  mock_resource "azurerm_firewall_policy" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/firewallPolicies/test-policy"
    }
  }

  mock_resource "azurerm_firewall" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/azureFirewalls/test-firewall"
      ip_configuration = {
        private_ip_address = "10.70.3.4"
      }
    }
  }

  mock_resource "azurerm_route_table" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/routeTables/test-route-table"
    }
  }

  mock_resource "azurerm_virtual_network_gateway" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworkGateways/test-gateway"
    }
  }

  mock_resource "azurerm_local_network_gateway" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/localNetworkGateways/test-local-gateway"
    }
  }

  mock_resource "azurerm_network_interface" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/networkInterfaces/test-nic"
    }
  }

  mock_resource "azurerm_network_security_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/networkSecurityGroups/onprem-vm-nsg"
    }
  }

  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.OperationalInsights/workspaces/test-workspace"
    }
  }

  mock_resource "azurerm_storage_account" {
    defaults = {
      primary_blob_endpoint = "https://testbootdiag.blob.core.windows.net/"
    }
  }

  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test"
      name     = "rg-instructor-test"
      location = "westeurope"
    }
  }
}

variables {
  resource_group_name = "rg-instructor-test"
  admin_password      = "Test-only-not-a-real-password1!"
  vpn_shared_key      = "Test-only-not-a-real-vpn-key!"
  ssh_source_cidr     = "203.0.113.1/32"
}

override_resource {
  target = azurerm_subnet.azure_firewall
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworks/azure-vnet/subnets/AzureFirewallSubnet"
  }
}

override_resource {
  target = azurerm_subnet.onprem_gateway
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworks/onprem-vnet/subnets/GatewaySubnet"
  }
}

override_resource {
  target = azurerm_subnet.azure_gateway
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworks/azure-vnet/subnets/GatewaySubnet"
  }
}

override_resource {
  target = azurerm_virtual_network_gateway.onprem
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworkGateways/onprem-gateway"
  }
}

override_resource {
  target = azurerm_virtual_network_gateway.azure
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/virtualNetworkGateways/azure-gateway"
  }
}

override_resource {
  target = azurerm_local_network_gateway.onprem
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/localNetworkGateways/onprem-local-gateway"
  }
}

override_resource {
  target = azurerm_local_network_gateway.azure
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/localNetworkGateways/azure-local-gateway"
  }
}

override_resource {
  target = azurerm_public_ip.onprem_vm["onprem-vm1"]
  values = {
    id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/publicIPAddresses/onprem-vm1-pip"
    ip_address = "203.0.113.11"
  }
}

override_resource {
  target = azurerm_public_ip.onprem_vm["onprem-vm2"]
  values = {
    id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/publicIPAddresses/onprem-vm2-pip"
    ip_address = "203.0.113.12"
  }
}

override_resource {
  target = azurerm_network_interface.this["onprem-vm1"]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/networkInterfaces/onprem-vm1-nic"
  }
}

override_resource {
  target = azurerm_network_interface.this["onprem-vm2"]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-instructor-test/providers/Microsoft.Network/networkInterfaces/onprem-vm2-nic"
  }
}

run "instructor_topology" {
  command = apply

  assert {
    condition = (
      toset(azurerm_virtual_network.onprem.address_space) == toset(["192.168.0.0/22", "192.168.4.0/22"]) &&
      toset(azurerm_virtual_network.azure.address_space) == toset(["10.70.0.0/22"]) &&
      azurerm_subnet.onprem_hub.address_prefixes == tolist(["192.168.1.0/24"]) &&
      azurerm_subnet.onprem_subnet_4.address_prefixes == tolist(["192.168.4.0/24"]) &&
      azurerm_subnet.onprem_gateway.address_prefixes == tolist(["192.168.0.0/27"]) &&
      azurerm_subnet.azure_hub.address_prefixes == tolist(["10.70.1.0/24"]) &&
      azurerm_subnet.azure_gateway.address_prefixes == tolist(["10.70.0.0/27"]) &&
      azurerm_subnet.azure_firewall.address_prefixes == tolist(["10.70.3.0/26"])
    )
    error_message = "The VNet and subnet address ranges must match the Bicep lab."
  }

  assert {
    condition = (
      length(azurerm_route_table.azure_hub.route) == 2 &&
      length(azurerm_route_table.azure_gateway.route) == 1 &&
      azurerm_route_table.azure_hub.bgp_route_propagation_enabled &&
      azurerm_route_table.azure_gateway.bgp_route_propagation_enabled &&
      alltrue([
        for route in concat(tolist(azurerm_route_table.azure_hub.route), tolist(azurerm_route_table.azure_gateway.route)) :
        route.next_hop_type == "VirtualAppliance" &&
        route.next_hop_in_ip_address == azurerm_firewall.this.ip_configuration[0].private_ip_address
      ])
    )
    error_message = "Both Azure route tables must retain BGP propagation and firewall forwarding."
  }

  assert {
    condition = (
      length(azurerm_firewall_policy_rule_collection_group.default.network_rule_collection[0].rule) == 3 &&
      azurerm_firewall_policy_rule_collection_group.default.network_rule_collection[0].action == "Allow" &&
      alltrue([
        for rule in azurerm_firewall_policy_rule_collection_group.default.network_rule_collection[0].rule :
        toset(rule.protocols) == toset(["TCP", "UDP", "ICMP"]) && toset(rule.destination_ports) == toset(["*"])
      ])
    )
    error_message = "The three bidirectional firewall allow rules must retain their protocols and ports."
  }

  assert {
    condition = alltrue([
      for gateway in [azurerm_virtual_network_gateway.onprem, azurerm_virtual_network_gateway.azure] :
      gateway.sku == "VpnGw1AZ" && gateway.generation == "Generation1" &&
      gateway.type == "Vpn" && gateway.vpn_type == "RouteBased" &&
      !gateway.active_active && !gateway.bgp_enabled
      ]) && alltrue([
      for pip in [azurerm_public_ip.onprem_gateway, azurerm_public_ip.azure_gateway] :
      pip.sku == "Standard" && pip.allocation_method == "Static" && toset(pip.zones) == toset(["1", "2", "3"])
    ])
    error_message = "Both VPN gateways must retain the source SKU, generation, routing mode, and public IP zones."
  }

  assert {
    condition = (
      toset(azurerm_local_network_gateway.azure.address_space) == toset(["10.70.0.0/22"]) &&
      toset(azurerm_local_network_gateway.onprem.address_space) == toset(["192.168.0.0/22", "192.168.4.0/22"])
    )
    error_message = "The retained local network gateways must advertise the opposite network."
  }

  assert {
    condition = (
      azurerm_virtual_network_gateway_connection.onprem_to_azure.type == "IPsec" &&
      azurerm_virtual_network_gateway_connection.onprem_to_azure.virtual_network_gateway_id == azurerm_virtual_network_gateway.onprem.id &&
      azurerm_virtual_network_gateway_connection.onprem_to_azure.local_network_gateway_id == azurerm_local_network_gateway.azure.id &&
      azurerm_virtual_network_gateway_connection.onprem_to_azure.shared_key == var.vpn_shared_key &&
      azurerm_virtual_network_gateway_connection.azure_to_onprem.type == "IPsec" &&
      azurerm_virtual_network_gateway_connection.azure_to_onprem.virtual_network_gateway_id == azurerm_virtual_network_gateway.azure.id &&
      azurerm_virtual_network_gateway_connection.azure_to_onprem.local_network_gateway_id == azurerm_local_network_gateway.onprem.id &&
      azurerm_virtual_network_gateway_connection.azure_to_onprem.shared_key == var.vpn_shared_key
    )
    error_message = "Both reciprocal IPsec connections must target the opposite local gateway and use the supplied PSK."
  }

  assert {
    condition = (
      toset(keys(azurerm_linux_virtual_machine.this)) == toset(["onprem-vm1", "onprem-vm2", "azure-vm1", "azure-vm2"]) &&
      length(azurerm_network_interface.this) == 4 &&
      alltrue([
        for vm in azurerm_linux_virtual_machine.this :
        vm.size == "Standard_B2s" && !vm.disable_password_authentication &&
        vm.admin_username == var.admin_username && vm.admin_password == var.admin_password &&
        vm.boot_diagnostics[0].storage_account_uri == azurerm_storage_account.boot_diagnostics.primary_blob_endpoint &&
        vm.source_image_reference[0].publisher == "Canonical" &&
        vm.source_image_reference[0].offer == "0001-com-ubuntu-server-jammy" &&
        vm.source_image_reference[0].sku == "22_04-lts-gen2" &&
        vm.source_image_reference[0].version == "latest" &&
        vm.os_disk[0].storage_account_type == "Standard_LRS"
      ])
    )
    error_message = "The four Ubuntu lab VMs must use the shared credentials, boot diagnostics, image, size, and disk tier."
  }

  assert {
    condition = (
      toset(keys(azurerm_public_ip.onprem_vm)) == toset(["onprem-vm1", "onprem-vm2"]) &&
      alltrue([
        for name, pip in azurerm_public_ip.onprem_vm :
        pip.sku == "Standard" && pip.allocation_method == "Static" &&
        azurerm_network_interface.this[name].ip_configuration[0].public_ip_address_id == pip.id &&
        output.onpremVmPublicIpAddresses[name] == pip.ip_address
      ]) &&
      alltrue([
        for name in ["azure-vm1", "azure-vm2"] :
        azurerm_network_interface.this[name].ip_configuration[0].subnet_id == azurerm_subnet.azure_hub.id &&
        azurerm_linux_virtual_machine.this[name].network_interface_ids == tolist([azurerm_network_interface.this[name].id]) &&
        (azurerm_network_interface.this[name].ip_configuration[0].public_ip_address_id == null ||
        azurerm_network_interface.this[name].ip_configuration[0].public_ip_address_id == "")
      ])
    )
    error_message = "Only the two on-prem VMs must receive their own Standard static public IPs, with their addresses exposed in the output."
  }

  assert {
    condition = (
      toset(keys(azurerm_network_interface_security_group_association.onprem_vm)) == toset(["onprem-vm1", "onprem-vm2"]) &&
      alltrue([
        for name, association in azurerm_network_interface_security_group_association.onprem_vm :
        association.network_interface_id == azurerm_network_interface.this[name].id &&
        association.network_security_group_id == azurerm_network_security_group.onprem_vm.id
      ]) &&
      length(azurerm_network_security_group.onprem_vm.security_rule) == 1 &&
      alltrue([
        for rule in azurerm_network_security_group.onprem_vm.security_rule :
        rule.access == "Allow" && rule.direction == "Inbound" && rule.protocol == "Tcp" &&
        rule.destination_port_range == "22" && rule.source_address_prefix == var.ssh_source_cidr
      ])
    )
    error_message = "SSH must be allowed only from the supplied source CIDR on TCP 22, with the NSG attached only to the two on-prem NICs."
  }

  assert {
    condition = (
      azurerm_log_analytics_workspace.this.retention_in_days == 30 &&
      azurerm_log_analytics_workspace.this.allow_resource_only_permissions &&
      azurerm_monitor_diagnostic_setting.firewall.log_analytics_destination_type == "Dedicated" &&
      one(azurerm_monitor_diagnostic_setting.firewall.enabled_log).category == "AzureFirewallNetworkRule" &&
      azurerm_storage_account.boot_diagnostics.min_tls_version == "TLS1_2" &&
      azurerm_storage_account.boot_diagnostics.https_traffic_only_enabled &&
      !azurerm_storage_account.boot_diagnostics.shared_access_key_enabled &&
      !azurerm_storage_account.boot_diagnostics.allow_nested_items_to_be_public &&
      azurerm_firewall.this.location == "westeurope"
    )
    error_message = "Diagnostics and location fallback must match the source, and storage must enforce HTTPS, TLS 1.2, no public blobs, and no Shared Key access."
  }
}

run "explicit_location" {
  command = apply

  variables {
    location = "northeurope"
  }

  assert {
    condition     = azurerm_firewall.this.location == "northeurope" && alltrue([for name in ["azure-vm1", "azure-vm2"] : azurerm_linux_virtual_machine.this[name].location == "northeurope"])
    error_message = "An explicitly supplied location must override the resource group's location."
  }
}

run "reject_unsupported_gateway_sku" {
  command = plan

  variables {
    vpn_gateway_sku = "VpnGw2AZ"
  }

  expect_failures = [var.vpn_gateway_sku]
}

run "reject_short_retention" {
  command = plan

  variables {
    log_analytics_retention_in_days = 29
  }

  expect_failures = [var.log_analytics_retention_in_days]
}

run "reject_empty_vpn_key" {
  command = plan

  variables {
    vpn_shared_key = "   "
  }

  expect_failures = [var.vpn_shared_key]
}

run "reject_invalid_ssh_source" {
  command = plan

  variables {
    ssh_source_cidr = "not-a-cidr"
  }

  expect_failures = [var.ssh_source_cidr]
}

run "reject_internet_ssh_source" {
  command = plan

  variables {
    ssh_source_cidr = "0.0.0.0/0"
  }

  expect_failures = [var.ssh_source_cidr]
}

run "reject_network_ssh_source" {
  command = plan

  variables {
    ssh_source_cidr = "203.0.113.0/24"
  }

  expect_failures = [var.ssh_source_cidr]
}

run "reject_ipv6_ssh_source" {
  command = plan

  variables {
    ssh_source_cidr = "2001:db8::1/32"
  }

  expect_failures = [var.ssh_source_cidr]
}
