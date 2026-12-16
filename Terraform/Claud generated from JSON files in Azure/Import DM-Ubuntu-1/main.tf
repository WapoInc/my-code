resource "azurerm_linux_virtual_machine" "res-0" {
  admin_username                                         = "rootadmin"
  allow_extension_operations                             = true
  bypass_platform_safety_checks_on_user_schedule_enabled = true
  computer_name                                          = "DM-Ubuntu-1"
  disable_password_authentication                        = false # VM uses password sign-in
  disk_controller_type                                   = "SCSI"
  location                                               = "southafricanorth"
  name                                                   = "DM-Ubuntu-1"
  network_interface_ids                                  = ["/subscriptions/0cfd0d2a-2b38-4c93-ba14-cf79185bc683/resourceGroups/southafricanorth-region/providers/Microsoft.Network/networkInterfaces/DM-Ubuntu-1-NIC"]
  patch_assessment_mode                                  = "AutomaticByPlatform"
  patch_mode                                             = "AutomaticByPlatform"
  provision_vm_agent                                     = true
  resource_group_name                                    = "southafricanorth-region"
  size                                                   = "Standard_B2s"
  boot_diagnostics {
  }
  os_disk {
    caching              = "ReadWrite"
    disk_size_gb         = 30
    name                 = "DM-Ubuntu-1-OSDisk"
    storage_account_type = "Standard_LRS"
  }
  source_image_reference {
    offer     = "ubuntu-24_04-lts"
    publisher = "Canonical"
    sku       = "server"
    version   = "latest"
  }
}
