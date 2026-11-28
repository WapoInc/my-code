locals {
  virtual_machines = {
    onprem-vm1 = { subnet_id = azurerm_subnet.onprem_hub.id }
    onprem-vm2 = { subnet_id = azurerm_subnet.onprem_subnet_4.id }
    azure-vm1  = { subnet_id = azurerm_subnet.azure_hub.id }
  }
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
  }

  depends_on = [azurerm_subnet_route_table_association.azure_hub]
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
