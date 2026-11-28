# Instructor lab - Terraform

Terraform conversion of [the instructor Bicep template](../../MEA%20Tech%20Community%20Day/Instructor/main.bicep).

The configuration deploys into an **existing resource group**, matching the
Bicep resource-group deployment scope. It preserves the resource names (except
the storage account), address ranges, three Ubuntu 22.04 `Standard_B2s` VMs,
password authentication, Standard Azure Firewall and its three allow rules,
firewall logging, route tables, and two
`VpnGw1AZ` Generation1 gateways with zone-redundant public IPs. All eleven Bicep
output names are preserved.

The two reciprocal IPsec VPN connections have been removed to eliminate
VPN pre-shared-key authentication. Both virtual network gateways and local
network gateways remain, but there is no VPN connectivity between the networks.

The boot-diagnostics storage account uses `bootdiag` plus a deterministic
13-character SHA-256 suffix derived from the resource group ID. Terraform has
no native equivalent of Bicep's `uniqueString`, so its name differs.
Subnet route-table associations are separate Terraform resources.

Shared Key access is disabled on the boot-diagnostics storage account.
The AzureRM provider uses Microsoft Entra authentication for storage Blob
and Queue APIs (`storage_use_azuread = true`), including reads during planning.
This avoids `KeyBasedAuthenticationNotPermitted` errors on accounts where
Shared Key access is prohibited.

## Usage

Requires Terraform 1.7 or later, Azure CLI authentication (or AzureRM-supported
service-principal/workload-identity authentication), an Azure subscription,
and a region supporting availability zones and `VpnGw1AZ`. Manual Terraform
commands require an existing resource group; the deployment script can offer
to create one.

The identity running Terraform must also have storage data-plane permissions,
such as **Storage Blob Data Contributor** and **Storage Queue Data Contributor**
on the storage account or an inherited scope. Management-plane Contributor
alone is not sufficient. For a new account, arrange inherited permissions
before deployment; for an existing account, grant access before planning.
Allow time for role assignments to propagate. If Entra-authenticated storage
requests return `403 AuthorizationPermissionMismatch`, check these permissions
rather than re-enabling Shared Key access.

```sh
cd /Users/vinceresente/MyGithub/my-code/Terraform/Instructor
az login
export ARM_SUBSCRIPTION_ID="<subscription-id>"
cp terraform.tfvars.example terraform.tfvars
```

Edit `resource_group_name` in `terraform.tfvars`. Leave `location` unset to use
the resource group's location, or set it explicitly. Supply `admin_password`
through secure environment-variable injection (`TF_VAR_admin_password`) or
interactive prompts. Do not commit passwords.

### Deployment script

After optionally configuring `terraform.tfvars`, run (Azure CLI and Terraform must be installed):

```sh
./deploy.sh
```

[deploy.sh](./deploy.sh) works from any working directory. It runs `az login`,
lists enabled subscriptions, and prompts you to select one by number. It sets
the Azure CLI subscription and exports its subscription and tenant IDs for
Terraform. The selected subscription is also passed explicitly to the plan,
overriding any `subscription_id` in variable files or environment variables.
It then initializes Terraform, checks formatting, and validates the configuration.
It prompts for a resource group name, using `TF_VAR_resource_group_name` as an
optional prompt default. This selection overrides `resource_group_name` in
variable files, so Terraform uses the same group that the script checks.
If the group is missing, type `create` to approve creation and enter an Azure
region such as `westeurope`. The script creates the group in the selected
subscription before planning. Leave Terraform's `location` unset to deploy
resources in that group's region, or set it explicitly in your variable file.

The script then prompts for the VM administrator password without echoing it
unless `TF_VAR_admin_password` is already supplied. Use that variable or the
script's prompt for the password, not variable files, which take precedence.
It shows a saved plan and applies that exact plan only after you type
`apply`. An interactive terminal is required. A resource group created by the
script is outside Terraform state and is retained if planning fails, deployment
is cancelled, or `terraform destroy` is run.
The private temporary plan is removed on exit, including cancellation or
failure. Terraform state remains and must be protected.

### Manual commands

```sh
terraform init
terraform fmt -check -recursive
terraform validate
terraform test
terraform plan
terraform apply
```

`terraform test` uses a mocked provider and does not access Azure.
Review the plan before approving an apply. This is a new Terraform deployment,
not an automatic migration of resources already deployed with Bicep; import
existing resources into state before attempting to manage them here.

## Lab considerations

- For an existing Terraform-managed deployment, the next plan will propose
  destroying `onprem-to-azure` and `azure-to-onprem`. Review and apply it to
  remove the live connections; editing the configuration alone does not
  change Azure. Remove obsolete `vpn_shared_key` entries from variable files
  and unset `TF_VAR_vpn_shared_key`. Historical state and saved plans may
  still contain the old VPN key and must remain protected.
- Firewall and VPN gateways incur ongoing charges. Gateways may take 30-60
  minutes to provision. Use `terraform destroy` only after reviewing the
  resources to remove; the existing resource group is not managed or deleted.
- These are private-only VMs, with no public IPs, Bastion, or NSGs added by this
  conversion. Password authentication is retained for parity with the lab.
- Sensitive variables are hidden in CLI output, but passwords
  remain in Terraform state. Protect state and saved plans; use a secured
  remote backend for shared use. Local state, variable files, and plans are
  ignored by Git; the provider lock file should be committed.
- Logging retains the source's `AzureFirewallNetworkRule` category and
  `Dedicated` destination, as well as its `AZFWNetworkRule` output/query.
  This conversion does not change the source's logging category; if that
  table does not populate, check the deployed firewall's supported categories
  and select its resource-specific `AZFWNetworkRule` category as appropriate.
