# Instructor lab - Terraform

Terraform conversion of [the instructor Bicep template](../../MEA%20Tech%20Community%20Day/Instructor/main.bicep).

The configuration deploys into an **existing resource group**, matching the
Bicep resource-group deployment scope. It preserves the resource names (except
the storage account), address ranges, three Ubuntu 22.04 `Standard_B2s` VMs,
password authentication, Standard Azure Firewall and its three allow rules,
firewall logging, route tables, and two
`VpnGw1AZ` Generation1 gateways with zone-redundant public IPs. All eleven Bicep
output names are preserved.

The lab also adds `azure-vm2` beside `azure-vm1` in the existing Azure hub
subnet. All four VMs use the same administrator credential variables, Ubuntu
image, VM size, disk configuration, and boot-diagnostics storage account.

The two reciprocal IPsec VPN connections, `onprem-to-azure` and
`azure-to-onprem`, connect each virtual network gateway to the opposite local
network gateway. Both connections use the same sensitive `vpn_shared_key`.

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
interactive prompts. Supply `vpn_shared_key` through `TF_VAR_vpn_shared_key`
or the deployment script's hidden prompt. Do not commit passwords or VPN keys.
For manual Terraform commands, set `ssh_source_cidr` to your public IPv4
followed by `/32` in your local variable file or through
`TF_VAR_ssh_source_cidr`. The deployment script supplies an automatic default.

### Deployment script

After optionally configuring `terraform.tfvars`, run (Azure CLI, Terraform and `jq` must be installed):

```sh
./deploy.sh
```

[deploy.sh](./deploy.sh) works from any working directory. It runs `az login`,
lists enabled subscriptions, and prompts you to select one by number. It sets
the Azure CLI subscription and exports its subscription and tenant IDs for
Terraform. The selected subscription is also passed explicitly to the plan,
overriding any `subscription_id` in variable files or environment variables.
It then initializes Terraform, checks formatting, and validates the configuration.
For an existing deployment, it reads the selected workspace's state and reuses
the resource group, VM region, administrator username and password, and VPN
shared key without prompting for those values. Secrets remain in memory and
are not printed or written to variable files. Missing or conflicting saved
settings stop deployment, as does selecting a subscription different from
the one in state. Explicit `TF_VAR_*` values override reused defaults; variable
files retain Terraform's usual precedence for region and credentials.
For a first deployment without VMs in state, it prompts for a resource group
unless `TF_VAR_resource_group_name` is set. The chosen group overrides
`resource_group_name` in variable files, so it matches the Azure CLI checks.
If the group is missing, type `create` to approve creation and enter an Azure
region such as `westeurope` if no reused or explicit `TF_VAR_location` exists.
The script creates the group in the selected
subscription before planning. Leave Terraform's `location` unset to deploy
resources in that group's region, or set it explicitly in your variable file.

For a first deployment, the script prompts for the VM administrator password
without echoing it unless `TF_VAR_admin_password` is supplied. Use that variable or the
script's prompt for the password, not variable files, which take precedence.
On a first deployment it also prompts without echoing for the shared VPN key unless
`TF_VAR_vpn_shared_key` is supplied. Use the same key for both tunnels.
There are no public-IP or SSH source-IP prompts. When `TF_VAR_ssh_source_cidr`
is unset or empty, the script uses `curl` to query `https://api.ipify.org` for
this computer's public IPv4, validates it, and supplies that address as a `/32`
default. The lookup requires Internet access and exposes the caller's public
IP to that service. Detection failure or an invalid response stops deployment;
there is no fallback to allowing the entire Internet.
Export `TF_VAR_ssh_source_cidr` to skip detection and use your own public IPv4
followed by `/32` instead.
An explicit `ssh_source_cidr` in a variable file overrides the detected default
according to Terraform's normal variable precedence.
Both deployment and destroy planning disable Terraform input prompts; a missing
required variable causes an error without applying changes. Do not use
any wider network such as `0.0.0.0/0` or `/24`: Terraform requires a single
IPv4 `/32` and rejects IPv6. Update this value when your public IP changes.
It shows a saved plan and applies that exact plan only after you type
`apply`. An interactive terminal is required. A resource group created by the
script is outside Terraform state and is retained if planning fails, deployment
is cancelled, or `terraform destroy` is run.
The private temporary plan is removed on exit, including cancellation or
failure. Terraform state remains and must be protected.

### Deployment progress and gateway concurrency

The script prints Azure Portal links to the selected resource group's resources
and Activity Log. Terraform displays per-resource creation progress in the
terminal and applies with up to ten concurrent operations.

The two VPN gateways have independent dependency chains and can provision
concurrently once each gateway's prerequisites are ready. The Azure gateway
still waits for its GatewaySubnet route-table association to preserve the
existing routing setup. Both local network gateways can provision concurrently
as soon as their respective remote public IPs exist; they no longer wait for
the VPN gateways to finish. VPN connections wait for their own virtual network
gateway and the corresponding local network gateway.

Individually managed Terraform resources do not produce an Azure
**Deployments** history entry. The script does not create an empty ARM deployment
that would misleadingly appear to track them. Tracking every resource in one
real ARM deployment would require changing resource ownership to an ARM
template deployment; that conversion is not performed here.

To intentionally destroy the tracked lab and redeploy from fresh local state:

```sh
RESET_TERRAFORM_STATE=true ./deploy.sh
```

This opt-in environment variable defaults to `false` and requires `jq`.
It supports only the local backend's default `terraform.tfstate` path in the
default workspace, with an existing state file. The script shows a saved
destroy plan and requires `destroy-and-redeploy` confirmation. **Every tracked
resource is in scope, including resources in other resource groups; VM data
will be lost and gateway connectivity interrupted.** Review the selected
subscription and the entire destroy plan carefully.

Before applying the destroy plan, the script copies state and any state backup
into a private, Git-ignored `.state-backup.*` directory. Only after destruction
succeeds and no managed resources remain does it move the current state files
into that backup directory, then produce a fresh deployment plan. Redeployment
still requires the normal `apply` confirmation. If destruction fails, the
current state is retained and neither reset nor redeployment is attempted.
Do not run another Terraform process concurrently with this operation.

This does **not** delete resource groups or resources absent from state. Resolve
untracked gateway/IP dependencies before resetting; remaining untracked
resources with matching names can also block redeployment. Backups can contain
passwords and historical VPN keys: keep them protected and do not restore a
pre-destroy backup after successful destruction as though those resources
still exist.

Run `bash tests/deploy-reset.sh` on macOS to test the interactive reset flow
with mocked Azure CLI and Terraform commands in temporary directories. It does
not access Azure or the lab's state.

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

### Recovery after changing the target resource group

Selecting another resource group in [deploy.sh](./deploy.sh) reuses the same
Terraform state. It proposes replacing the tracked resources, not creating an
independent lab. Review deletions carefully; gateway replacement interrupts
connectivity. Use separate state for an independent lab.

If an apply fails with `PublicIPAddressCannotBeDeleted`, the public IP is still
attached to a live resource. For a VPN gateway, delete its connections before
deleting the gateway, and only then delete the IP. Do not try to detach the
gateway's required IP or remove the IP from Terraform state to bypass the error.
If the attached gateway is absent from state, Terraform cannot manage its
deletion order. Either import it for Terraform management or, when intentionally
retiring the old lab, explicitly approve and delete the old gateway and its
connections in Azure.

After the attached gateway has been deleted (or the old resource group has
already been removed), rerun [deploy.sh](./deploy.sh), select the replacement
resource group, and review the new plan before typing `apply`. Terraform
refreshes state during planning and retains successful resources from the
partial apply. Do not delete the state, reuse an earlier saved plan, or run
`terraform destroy` against mixed old/new state as a recovery shortcut.
The opt-in reset above is for intentionally destroying the entire tracked lab,
not for bypassing deletion failures.

## Lab considerations

- For an existing deployment without VPN connections, the next plan creates
  `onprem-to-azure` and `azure-to-onprem`. Review it before applying. Both
  connections must have matching keys; check their Azure connection status
  after provisioning and generate traffic to verify the tunnel data path.
  Terraform state and saved plans contain the VPN key and must remain protected.
- Firewall and VPN gateways incur ongoing charges. Gateways may take 30-60
  minutes to provision. Use `terraform destroy` only after reviewing the
  resources to remove; the existing resource group is not managed or deleted.
- `onprem-vm1` and `onprem-vm2` each have a Standard static IPv4 public IP,
  attached to their existing NIC without changing the private address.
  `terraform output onpremVmPublicIpAddresses` shows both addresses.
  `azure-vm1` and `azure-vm2` remain private-only in the Azure hub subnet.
  Both on-prem NICs share `onprem-vm-nsg`,
  which allows inbound TCP 22 from `ssh_source_cidr` only. Other Internet
  inbound traffic remains denied by the default NSG rules. No Bastion is added.
  Password authentication is retained for parity with the lab.
- Sensitive variables are hidden in CLI output, but passwords
  remain in Terraform state. Protect state and saved plans; use a secured
  remote backend for shared use. Local state, variable files, and plans are
  ignored by Git; the provider lock file should be committed.
- Logging retains the source's `AzureFirewallNetworkRule` category and
  `Dedicated` destination, as well as its `AZFWNetworkRule` output/query.
  This conversion does not change the source's logging category; if that
  table does not populate, check the deployed firewall's supported categories
  and select its resource-specific `AZFWNetworkRule` category as appropriate.
