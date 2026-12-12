#!/usr/bin/env bash
# Run: bash deploy-tnetappgw.sh
# Requires Azure CLI, az login, and the intended subscription selected.
# Deploys private Application Gateway -> Windows VM / IIS serving Ciao World.
# Adds a route-based S2S VPN in GatewaySubnet; the VPN has its own public IP.
# No WAF policy, public App Gateway/VM frontend, Front Door, App Service, or Bastion.
# Configure the on-premises VPN device with the Azure VPN public IP printed below.
# The PSK is the resource group name as requested; use a random PSK in production.
# The PoC VM uses default outbound access for its agent and Run Command.
# Use explicit NAT/firewall egress for production.
set +x
set -euo pipefail

RG="tnet-appgw"
LOCATION="southafricanorth"
VNET="tnet-vnet"
VNET_CIDR="10.40.0.0/24"
GATEWAY_SUBNET_CIDR="10.40.0.0/27"
SUBNET_AGW="snet-appgw"
SUBNET_AGW_CIDR="10.40.0.64/26"
SUBNET_VM="snet-vm"
SUBNET_VM_CIDR="10.40.0.128/26"
AGW_NAME="tnet-appgw"
AGW_PRIVATE_IP="10.40.0.70"
AGW_NSG="nsg-appgw"
AGW_PROBE="iis-probe"
VM_NAME="win-iis"
VM_ADMIN="adminroot"
VM_SIZE="Standard_B2s"
VM_IMAGE="MicrosoftWindowsServer:WindowsServer:2025-datacenter-azure-edition:latest"
VM_PRIVATE_IP="10.40.0.132"
VM_NSG="nsg-win-iis"
VPN_GW_NAME="vpn-gw-tnet-appgw"
VPN_GW_SKU="VpnGw1AZ"
VPN_PUBLIC_IP="pip-vpn-gw-tnet-appgw"
LNG_NAME="tnet-appgw-lng"
ONPREM_PUBLIC_IP="156.155.28.158"
ONPREM_CIDR="192.168.2.0/24"
VPN_CONNECTION="tnet-appgw-s2s"

trap 'unset VM_PASSWORD VM_PASSWORD_CONFIRM' EXIT

say() { printf '\n>> %s\n' "$*"; }

resource_exists() {
  local count
  count=$(az resource list -g "$RG" --resource-type "$1" --name "$2" \
    --query "length(@)" -o tsv) || exit 1
  [ "$count" -gt 0 ]
}

run_vm_powershell() {
  local script="$1" marker="$2" output
  shift 2
  if ! output=$(az vm run-command invoke -g "$RG" -n "$VM_NAME" \
      --command-id RunPowerShellScript --scripts "$script" "$@" \
      --query "value[].message" -o tsv); then
    printf >&2 'ERROR: VM Run Command failed.\n%s\n' "$output"
    return 1
  fi
  printf '%s\n' "$output"
  # Provisioning success alone does not mean the PowerShell script succeeded.
  if ! printf '%s\n' "$output" | tr -d '\r' | grep -Fxq -- "$marker"; then
    printf >&2 "ERROR: VM did not confirm '%s'. See the output above.\n" "$marker"
    return 1
  fi
}

az account show --query '{subscription:name,id:id}' -o table
CREATE_VM=true
if [ "$(az group exists -n "$RG" -o tsv)" = true ]; then
  if resource_exists Microsoft.Compute/virtualMachines "$VM_NAME"; then
    CREATE_VM=false
  fi
fi

if [ "$CREATE_VM" = true ]; then
  printf 'Password for %s on %s: ' "$VM_ADMIN" "$VM_NAME" >&2
  if ! IFS= read -r -s VM_PASSWORD; then
    printf '\nERROR: Unable to read the password.\n' >&2
    exit 1
  fi
  printf '\nConfirm password: ' >&2
  if ! IFS= read -r -s VM_PASSWORD_CONFIRM; then
    printf '\nERROR: Unable to read password confirmation.\n' >&2
    exit 1
  fi
  printf '\n' >&2
  if [ -z "$VM_PASSWORD" ] || [ "$VM_PASSWORD" != "$VM_PASSWORD_CONFIRM" ]; then
    printf 'ERROR: Passwords must be nonempty and match.\n' >&2
    exit 1
  fi
  unset VM_PASSWORD_CONFIRM
fi

say "Registering private Application Gateway network isolation"
FEATURE_STATE=$(az feature show --namespace Microsoft.Network \
  --name EnableApplicationGatewayNetworkIsolation --query properties.state -o tsv)
if [ "$FEATURE_STATE" != Registered ]; then
  az feature register --namespace Microsoft.Network \
    --name EnableApplicationGatewayNetworkIsolation -o none
  for _ in {1..60}; do
    FEATURE_STATE=$(az feature show --namespace Microsoft.Network \
      --name EnableApplicationGatewayNetworkIsolation --query properties.state -o tsv)
    [ "$FEATURE_STATE" = Registered ] && break
    printf 'Waiting for feature registration (state: %s)...\n' "$FEATURE_STATE"
    sleep 30
  done
  if [ "$FEATURE_STATE" != Registered ]; then
    printf 'ERROR: Network isolation did not register within 30 minutes.\n' >&2
    exit 1
  fi
fi
az provider register --namespace Microsoft.Network --wait -o none

say "Creating resource group and subnets"
az group create -n "$RG" -l "$LOCATION" -o none
if ! resource_exists Microsoft.Network/virtualNetworks "$VNET"; then
  az network vnet create -g "$RG" -n "$VNET" -l "$LOCATION" \
    --address-prefixes "$VNET_CIDR" -o none
fi
az network vnet subnet create -g "$RG" --vnet-name "$VNET" \
  -n GatewaySubnet --address-prefixes "$GATEWAY_SUBNET_CIDR" -o none
az network vnet subnet create -g "$RG" --vnet-name "$VNET" \
  -n "$SUBNET_AGW" --address-prefixes "$SUBNET_AGW_CIDR" \
  --delegations Microsoft.Network/applicationGateways -o none
az network vnet subnet create -g "$RG" --vnet-name "$VNET" \
  -n "$SUBNET_VM" --address-prefixes "$SUBNET_VM_CIDR" \
  --default-outbound-access true -o none

say "Configuring network security groups"
for NSG in "$AGW_NSG" "$VM_NSG"; do
  if ! resource_exists Microsoft.Network/networkSecurityGroups "$NSG"; then
    az network nsg create -g "$RG" -n "$NSG" -l "$LOCATION" -o none
  fi
done
az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
  -n Allow-Private-HTTP --priority 100 --direction Inbound --access Allow \
  --protocol Tcp --source-address-prefixes VirtualNetwork \
  --destination-address-prefixes "$AGW_PRIVATE_IP" --destination-port-ranges 80 -o none
az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
  -n Allow-AzureLoadBalancer --priority 110 --direction Inbound --access Allow \
  --protocol '*' --source-address-prefixes AzureLoadBalancer \
  --destination-port-ranges '*' -o none
az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
  -n Allow-OnPrem-HTTP --priority 120 --direction Inbound --access Allow \
  --protocol Tcp --source-address-prefixes "$ONPREM_CIDR" \
  --destination-address-prefixes "$AGW_PRIVATE_IP" --destination-port-ranges 80 -o none
az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
  -n Deny-Other-Inbound --priority 4000 --direction Inbound --access Deny \
  --protocol '*' --source-address-prefixes '*' --destination-port-ranges '*' -o none
az network vnet subnet update -g "$RG" --vnet-name "$VNET" \
  -n "$SUBNET_AGW" --network-security-group "$AGW_NSG" -o none
az network nsg rule create -g "$RG" --nsg-name "$VM_NSG" \
  -n Allow-AppGW-HTTP --priority 100 --direction Inbound --access Allow \
  --protocol Tcp --source-address-prefixes "$SUBNET_AGW_CIDR" \
  --destination-port-ranges 80 -o none
az network nsg rule create -g "$RG" --nsg-name "$VM_NSG" \
  -n Deny-Other-HTTP --priority 110 --direction Inbound --access Deny \
  --protocol Tcp --source-address-prefixes '*' --destination-port-ranges 80 -o none

say "Creating Windows VM $VM_NAME"
if [ "$CREATE_VM" = true ]; then
  az vm create -g "$RG" -n "$VM_NAME" -l "$LOCATION" \
    --computer-name "$VM_NAME" --image "$VM_IMAGE" --size "$VM_SIZE" \
    --vnet-name "$VNET" --subnet "$SUBNET_VM" \
    --private-ip-address "$VM_PRIVATE_IP" --public-ip-address "" \
    --nsg "$VM_NSG" --nsg-rule NONE \
    --admin-username "$VM_ADMIN" --admin-password "$VM_PASSWORD" -o none
  unset VM_PASSWORD
fi
az vm wait -g "$RG" -n "$VM_NAME" --created -o none
VM_NIC_ID=$(az vm show -g "$RG" -n "$VM_NAME" \
  --query "networkProfile.networkInterfaces[0].id" -o tsv)
az network nic update --ids "$VM_NIC_ID" --network-security-group "$VM_NSG" -o none
VM_PRIVATE_IP=$(az network nic show --ids "$VM_NIC_ID" \
  --query "ipConfigurations[0].privateIPAddress" -o tsv)
if [ -z "$VM_PRIVATE_IP" ]; then
  printf 'ERROR: Windows VM has no private IP address.\n' >&2
  exit 1
fi

say "Installing IIS and Ciao World"
IIS_SCRIPT=$(cat <<'PSEOF'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$feature = Install-WindowsFeature -Name Web-Server -IncludeManagementTools
if (-not $feature.Success -or $feature.RestartNeeded -eq 'Yes') {
    throw 'IIS installation failed or requires a restart.'
}
Import-Module WebAdministration
Set-Service -Name W3SVC -StartupType Automatic
Start-Service -Name W3SVC
(Get-Service -Name W3SVC).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
@'
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Ciao World</title></head>
<body><h1>Ciao World</h1></body></html>
'@ | Set-Content -Path 'C:\inetpub\wwwroot\index.html' -Encoding UTF8
# Explicitly clear inherited defaults to avoid duplicate index.html entries.
@'
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <system.webServer>
    <defaultDocument enabled="true">
      <files><clear/><add value="index.html"/></files>
    </defaultDocument>
  </system.webServer>
</configuration>
'@ | Set-Content -Path 'C:\inetpub\wwwroot\web.config' -Encoding UTF8
if ((Get-Website -Name 'Default Web Site').State -ne 'Started') {
    Start-Website -Name 'Default Web Site'
}
Get-NetFirewallRule -Name 'IIS-WebServerRole-HTTP-In-TCP' | Enable-NetFirewallRule
$response = Invoke-WebRequest -Uri 'http://127.0.0.1/' -UseBasicParsing -TimeoutSec 30
if ($response.StatusCode -ne 200 -or $response.Content -notmatch '<h1>Ciao World</h1>') {
    throw 'IIS did not serve Ciao World.'
}
Write-Output 'CIAO_WORLD_IIS_READY'
PSEOF
)
run_vm_powershell "$IIS_SCRIPT" CIAO_WORLD_IIS_READY

say "Creating private Application Gateway (Standard_v2, no WAF)"
if ! resource_exists Microsoft.Network/applicationGateways "$AGW_NAME"; then
  az network application-gateway create -g "$RG" -n "$AGW_NAME" -l "$LOCATION" \
    --sku Standard_v2 --capacity 2 \
    --vnet-name "$VNET" --subnet "$SUBNET_AGW" \
    --private-ip-address "$AGW_PRIVATE_IP" --frontend-port 80 \
    --http-settings-protocol Http --http-settings-port 80 \
    --servers "$VM_PRIVATE_IP" --priority 100 -o none
fi
az network application-gateway wait -g "$RG" -n "$AGW_NAME" --created -o none
AGW_SKU=$(az network application-gateway show -g "$RG" -n "$AGW_NAME" --query sku.name -o tsv)
PUBLIC_FRONTENDS=$(az network application-gateway show -g "$RG" -n "$AGW_NAME" \
  --query "frontendIPConfigurations[?publicIPAddress != null] | length(@)" -o tsv)
WAF_POLICY_ID=$(az network application-gateway show -g "$RG" -n "$AGW_NAME" \
  --query firewallPolicy.id -o tsv)
if [ "$AGW_SKU" != Standard_v2 ] || [ "$PUBLIC_FRONTENDS" != 0 ] || [ -n "$WAF_POLICY_ID" ]; then
  printf 'ERROR: Expected Standard_v2 with no public frontend or WAF policy.\n' >&2
  exit 1
fi
FRONTEND_NAME=$(az network application-gateway frontend-ip list -g "$RG" \
  --gateway-name "$AGW_NAME" --query "[?privateIPAddress=='${AGW_PRIVATE_IP}'].name | [0]" -o tsv)
if [ -z "$FRONTEND_NAME" ]; then
  printf 'ERROR: Expected private frontend %s was not found.\n' "$AGW_PRIVATE_IP" >&2
  exit 1
fi
az network application-gateway http-listener update -g "$RG" \
  --gateway-name "$AGW_NAME" -n appGatewayHttpListener --frontend-ip "$FRONTEND_NAME" -o none
az network application-gateway address-pool update -g "$RG" \
  --gateway-name "$AGW_NAME" -n appGatewayBackendPool --servers "$VM_PRIVATE_IP" -o none
az network application-gateway probe create -g "$RG" --gateway-name "$AGW_NAME" \
  -n "$AGW_PROBE" --protocol Http --host "$VM_PRIVATE_IP" --path "/" \
  --interval 30 --timeout 30 --threshold 3 \
  --match-status-codes 200 --match-body "Ciao World" -o none
az network application-gateway http-settings update -g "$RG" \
  --gateway-name "$AGW_NAME" -n appGatewayBackendHttpSettings \
  --protocol Http --port 80 --host-name-from-backend-pool false --probe "$AGW_PROBE" -o none

say "Verifying the page through Application Gateway"
VERIFY_SCRIPT=$(cat <<'PSEOF'
param([string]$GatewayIp)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
for ($attempt = 1; $attempt -le 30; $attempt++) {
    try {
        $response = Invoke-WebRequest -Uri "http://$GatewayIp/" -UseBasicParsing -TimeoutSec 10
    } catch [System.Net.WebException] {
        Write-Warning "Gateway request $attempt failed: $($_.Exception.Message)"
        Start-Sleep -Seconds 10
        continue
    }
    if ($response.StatusCode -eq 200 -and $response.Content -match '<h1>Ciao World</h1>') {
        Write-Output 'CIAO_WORLD_GATEWAY_READY'
        exit 0
    }
    Write-Warning "Gateway request $attempt did not return Ciao World."
    Start-Sleep -Seconds 10
}
throw 'Application Gateway did not serve Ciao World after 30 attempts.'
PSEOF
)
run_vm_powershell "$VERIFY_SCRIPT" CIAO_WORLD_GATEWAY_READY \
  --parameters "GatewayIp=$AGW_PRIVATE_IP"

say "Creating the VPN gateway public IP"
if ! resource_exists Microsoft.Network/publicIPAddresses "$VPN_PUBLIC_IP"; then
  az network public-ip create -g "$RG" -n "$VPN_PUBLIC_IP" -l "$LOCATION" \
    --sku Standard --allocation-method Static --version IPv4 --zone 1 2 3 -o none
fi

say "Configuring local network gateway $LNG_NAME"
if resource_exists Microsoft.Network/localNetworkGateways "$LNG_NAME"; then
  az network local-gateway update -g "$RG" -n "$LNG_NAME" \
    --gateway-ip-address "$ONPREM_PUBLIC_IP" --local-address-prefixes "$ONPREM_CIDR" -o none
else
  az network local-gateway create -g "$RG" -n "$LNG_NAME" -l "$LOCATION" \
    --gateway-ip-address "$ONPREM_PUBLIC_IP" --local-address-prefixes "$ONPREM_CIDR" -o none
fi

say "Creating route-based VPN gateway $VPN_GW_NAME (can take 45 minutes or more)"
if ! resource_exists Microsoft.Network/virtualNetworkGateways "$VPN_GW_NAME"; then
  az network vnet-gateway create -g "$RG" -n "$VPN_GW_NAME" -l "$LOCATION" \
    --vnet "$VNET" --public-ip-addresses "$VPN_PUBLIC_IP" \
    --gateway-type Vpn --vpn-type RouteBased --sku "$VPN_GW_SKU" \
    --vpn-gateway-generation Generation1 --no-wait true -o none
fi
az network vnet-gateway wait -g "$RG" -n "$VPN_GW_NAME" \
  --created --interval 30 --timeout 3600 -o none

say "Creating IPsec site-to-site connection $VPN_CONNECTION"
printf 'WARNING: Using the resource group name as the PSK is for this PoC only.\n' >&2
az network vpn-connection create -g "$RG" -n "$VPN_CONNECTION" -l "$LOCATION" \
  --vnet-gateway1 "$VPN_GW_NAME" --local-gateway2 "$LNG_NAME" \
  --shared-key "$RG" -o none
az network vpn-connection wait -g "$RG" -n "$VPN_CONNECTION" \
  --created --interval 30 --timeout 600 -o none
VPN_IP_ADDRESS=$(az network public-ip show -g "$RG" -n "$VPN_PUBLIC_IP" \
  --query ipAddress -o tsv)
VPN_STATUS=$(az network vpn-connection show -g "$RG" -n "$VPN_CONNECTION" \
  --query connectionStatus -o tsv)
if [ -z "$VPN_IP_ADDRESS" ] || [ -z "$VPN_STATUS" ]; then
  printf 'ERROR: Unable to verify the VPN public IP or connection status.\n' >&2
  exit 1
fi
if [ "$VPN_STATUS" != Connected ]; then
  printf >&2 'WARNING: VPN connection status is %s; the tunnel is not established. Configure/check the on-premises VPN device.\n' "$VPN_STATUS"
fi

printf '\nWeb application verified. Resource group: %s\n' "$RG"
printf 'Ciao World URL: http://%s/\n' "$AGW_PRIVATE_IP"
printf 'Open from the VM or a VNet-connected network (VPN/ExpressRoute/peering).\n'
printf 'IIS VM: %s (%s); user: %s; no public IP.\n' "$VM_NAME" "$VM_PRIVATE_IP" "$VM_ADMIN"
printf 'HTML on VM: C:\\inetpub\\wwwroot\\index.html\n'
printf 'Azure VPN gateway: %s; SKU: %s; public IP: %s\n' "$VPN_GW_NAME" "$VPN_GW_SKU" "$VPN_IP_ADDRESS"
printf 'On-premises VPN peer: %s; LAN prefix: %s\n' "$ONPREM_PUBLIC_IP" "$ONPREM_CIDR"
printf 'On the on-premises VPN device, use Azure peer %s and remote prefix %s, with the same PSK.\n' "$VPN_IP_ADDRESS" "$VNET_CIDR"
printf 'VPN connection: %s; current tunnel status: %s\n' "$VPN_CONNECTION" "$VPN_STATUS"
