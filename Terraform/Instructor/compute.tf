locals {
  virtual_machines = {
    onprem-vm1 = { subnet_id = azurerm_subnet.onprem_hub.id, public_ip = true }
    onprem-vm2 = { subnet_id = azurerm_subnet.onprem_subnet_4.id, public_ip = true }
    azure-vm1  = { subnet_id = azurerm_subnet.azure_hub.id, public_ip = false }
    azure-vm2  = { subnet_id = azurerm_subnet.azure_hub.id, public_ip = false }
  }
}

resource "azurerm_public_ip" "onprem_vm" {
  for_each = { for name, vm in local.virtual_machines : name => vm if vm.public_ip }

  name                = "${each.key}-pip"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = local.location
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_network_interface" "this" {
  for_each = local.virtual_machines

  name                = "${each.key}-nic"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = local.location
  tags                = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    private_ip_address_allocation = "Dynamic"
    subnet_id                     = each.value.subnet_id
    public_ip_address_id          = each.value.public_ip ? azurerm_public_ip.onprem_vm[each.key].id : null
  }

  depends_on = [azurerm_subnet_route_table_association.azure_hub]
}

resource "azurerm_network_security_group" "onprem_vm" {
  name                = "onprem-vm-nsg"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = local.location
  tags                = var.tags

  security_rule {
    name                       = "Allow-SSH-From-Trusted-Source"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.ssh_source_cidr
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_interface_security_group_association" "onprem_vm" {
  for_each = azurerm_public_ip.onprem_vm

  network_interface_id      = azurerm_network_interface.this[each.key].id
  network_security_group_id = azurerm_network_security_group.onprem_vm.id
}

resource "azurerm_linux_virtual_machine" "this" {
  for_each = local.virtual_machines

  name                            = each.key
  computer_name                   = each.key
  resource_group_name             = data.azurerm_resource_group.this.name
  location                        = local.location
  size                            = "Standard_B2s"
  admin_username                  = var.admin_username
  admin_password                  = var.admin_password
  disable_password_authentication = false
  network_interface_ids           = [azurerm_network_interface.this[each.key].id]
  tags                            = var.tags

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts-gen2"
    version   = "latest"
  }

  boot_diagnostics {
    storage_account_uri = azurerm_storage_account.boot_diagnostics.primary_blob_endpoint
  }
}
