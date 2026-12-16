# Brings the existing VM under Terraform management. Applying this does not
# create or change the VM as long as the plan shows "1 to import, 0 to add,
# 0 to change, 0 to destroy". The block can be deleted after the first apply.
import {
  to = azurerm_linux_virtual_machine.res-0
  id = "/subscriptions/0cfd0d2a-2b38-4c93-ba14-cf79185bc683/resourceGroups/southafricanorth-region/providers/Microsoft.Compute/virtualMachines/DM-Ubuntu-1"
}
