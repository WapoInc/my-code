#!/usr/bin/env bash
###############################################################################
# South Africa North HLD deployment
#
#   [ connected private network ] --> [ App Gateway: 10.20.1.10 (WAF) ]
#                                                        |
#                                                        +--> [ Windows VM: IIS, Ciao World ]
# Browse http://10.20.1.10/ from the VNet or a connected network (VPN/ExpressRoute).
# IIS serves C:\inetpub\wwwroot\index.html over HTTP on the VM's private IP.
# No public gateway/VM frontend, App Service, Front Door, or Private Link.
##
# Each execution generates a new five-character suffix and deploys an independent
# environment. Dependency-sensitive resources are followed by an explicit wait
# so dependents are never built against a half-ready parent.
# #########@@@@@@Copilot
# Run:   chmod +x deploy-san-hld.sh && ./deploy-san-hld.sh
# Needs: az CLI >= 2.55, logged in (az login), correct subscription selected,
#        permission to register the Application Gateway network isolation feature
#        and execute VM Run Command. The VM needs outbound HTTPS for its agent.
# New runs create new environments; existing deployments are not modified.
###############################################################################
set -euo pipefail

###############################################################################
# 0. CORE SETTINGS  -- edit these ###-###
###############################################################################
LOCATION="southafricanorth"
SUBSCRIPTION=""                       # optional; leave "" to use current default
DEFAULT_RG="xxx-deploy-AppGw-AppService-WebApp-StorageAccWebApp-v1"
SUFFIX_HEX=$(od -An -N3 -tx1 /dev/urandom | tr -d ' \n')
UNIQUE_SUFFIX=${SUFFIX_HEX%?}
if [ "${#UNIQUE_SUFFIX}" -ne 5 ]; then
  printf 'ERROR: Unable to generate a five-character resource suffix.\n' >&2
  exit 1
fi

###############################################################################
# 1. RESOURCE NAMES (exactly as per the HLD)
#    The per-run suffix prevents collisions between independent deployments.
###############################################################################
AGW_NAME="mneu-agw-prod-mrk-001-v1-${UNIQUE_SUFFIX}"
AGW_NSG="mneu-nsg-agw-prod-mrk-001-v1-${UNIQUE_SUFFIX}"
VM_NAME="mneu-vm-prod-mrk-001-v1-${UNIQUE_SUFFIX}"

###############################################################################
# 2. NETWORKING
###############################################################################
VNET="mneu-vnet-prod-mrk-001-v1-${UNIQUE_SUFFIX}"
VNET_CIDR="10.20.0.0/16"
SUBNET_AGW="snet-agw-v1-${UNIQUE_SUFFIX}";       SUBNET_AGW_CIDR="10.20.1.0/24"   # App Gateway (dedicated)
SUBNET_WORKLOAD="snet-workload-v1-${UNIQUE_SUFFIX}"; SUBNET_WORKLOAD_CIDR="10.20.4.0/24"  # IIS VM, same VNet as AGW
AGW_PRIVATE_IP="10.20.1.10"           # static private frontend IP; must be inside SUBNET_AGW_CIDR
AGW_PROBE="appgw-iis-probe-${UNIQUE_SUFFIX}"
WAF_POLICY="mneu-wafpol-prod-mrk-001-v1-${UNIQUE_SUFFIX}"

###############################################################################
# 3. SKUs / SIZES  -- reasonable prod defaults, tune as needed
###############################################################################
APP_PLAN="mneu-asp-prod-mrk-001-v1-${UNIQUE_SUFFIX}"
APP_PLAN_SKU="P1v3"                   # Linux App Service plan
APP_RUNTIME="DOTNETCORE:8.0"          # change to NODE:20-lts, PYTHON:3.12, etc.
VM_SIZE="Standard_B2s"
VM_IMAGE="Win2022Datacenter"          # Windows Server 2022 Datacenter
VM_ADMIN="adminroot"
VM_COMPUTER_NAME="mneu-vm-${UNIQUE_SUFFIX}"
# !! Hard-coded plaintext password as requested. This is insecure (shell history,
# !! source control) and Azure's banned-password check may reject a common value
# !! like this at deploy time. Prefer a runtime prompt or Key Vault for anything real.
VM_ADMIN_PASSWORD='P@ssw0rd123!'
VM_NSG="mneu-nsg-vm-prod-mrk-001-v1-${UNIQUE_SUFFIX}" # NSG protecting the VM
NSG_WEB_RULE="Allow-Web-Outbound-${UNIQUE_SUFFIX}"

###############################################################################
# --- Helpers ---
###############################################################################
say()     { printf '\n===============================================================================\n>> %s\n===============================================================================\n' "$*"; }
found()   { printf '   [FOUND]  %s -- skipping create\n' "$*"; }
made()    { printf '   [OK]     %s\n' "$*"; }
waitmsg() { printf '   [WAIT]   %s\n' "$*"; }

# exists <az ... show ...> : returns 0 if the resource is found, 1 otherwise
exists() { "$@" -o none >/dev/null 2>&1; }

run_vm_powershell() {
  local script="$1" success_marker="$2" output
  shift 2

  if ! output=$(az vm run-command invoke -g "$RG" -n "$VM_NAME" \
      --command-id RunPowerShellScript --scripts "$script" "$@" \
      --query "value[].message" -o tsv); then
    printf >&2 "ERROR: VM Run Command failed on '%s'.\n%s\n" "$VM_NAME" "$output"
    return 1
  fi
  printf '%s\n' "$output"
  # Run Command can report provisioning success even when PowerShell fails.
  if ! printf '%s\n' "$output" | tr -d '\r' | grep -Fxq -- "$success_marker"; then
    printf >&2 "ERROR: VM script did not confirm '%s' on '%s'. See Run Command output above.\n" \
      "$success_marker" "$VM_NAME"
    return 1
  fi
}

###############################################################################
# --- Execution ---
###############################################################################
[ -n "$SUBSCRIPTION" ] && az account set --subscription "$SUBSCRIPTION"
SUBSCRIPTION_ID=$(az account show --query id -o tsv)

# App Service hostnames are global. Fail before creating any dependencies when
# this name belongs to an app outside the selected resource group/subscription.
validate_webapp_name

printf 'Resource group base name [%s]: ' "$DEFAULT_RG"
if ! IFS= read -r RG_INPUT; then
  printf '\nERROR: Unable to read the resource group name.\n' >&2
  exit 1
fi
RG="${RG_INPUT:-$DEFAULT_RG}-${UNIQUE_SUFFIX}"
printf 'Using suffix %s; resource group will be %s.\n' "$UNIQUE_SUFFIX" "$RG"

if ! az afd profile -h >/dev/null 2>&1; then
  printf 'ERROR: Azure Front Door CLI commands are unavailable. Install/update the Azure CLI cdn extension.\n' >&2
  exit 1
fi

say "Resource group: $RG"
if exists az group show -n "$RG"; then
  printf 'ERROR: Generated resource group %s already exists. Run the script again for a new suffix.\n' "$RG" >&2
  exit 1
fi
az group create -n "$RG" -l "$LOCATION" -o none
made "Resource group $RG created"

say "Virtual network: $VNET"
if exists az network vnet show -g "$RG" -n "$VNET"; then
  found "VNet $VNET"
else
  az network vnet create -g "$RG" -n "$VNET" -l "$LOCATION" \
    --address-prefixes "$VNET_CIDR" -o none
  made "VNet $VNET created"
fi
waitmsg "VNet $VNET to finish provisioning"
az network vnet wait -g "$RG" -n "$VNET" --created -o none

say "Subnet: $SUBNET_AGW (App Gateway)"
if exists az network vnet subnet show -g "$RG" --vnet-name "$VNET" -n "$SUBNET_AGW"; then
  found "Subnet $SUBNET_AGW"
else
  az network vnet subnet create -g "$RG" --vnet-name "$VNET" \
    -n "$SUBNET_AGW" --address-prefixes "$SUBNET_AGW_CIDR" -o none
  made "Subnet $SUBNET_AGW created"
fi
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET_AGW" \
  --delegations Microsoft.Network/applicationGateways -o none
made "App Gateway subnet delegated"

say "Subnet: $SUBNET_WORKLOAD (VM, same VNet as AGW)"
if exists az network vnet subnet show -g "$RG" --vnet-name "$VNET" -n "$SUBNET_WORKLOAD"; then
  found "Subnet $SUBNET_WORKLOAD"
else
  az network vnet subnet create -g "$RG" --vnet-name "$VNET" \
    -n "$SUBNET_WORKLOAD" --address-prefixes "$SUBNET_WORKLOAD_CIDR" -o none
  made "Subnet $SUBNET_WORKLOAD created"
fi
# This PoC retains default outbound access for the VM agent/Run Command, not
# inbound Internet access. Use explicit NAT/firewall egress for production.
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET_WORKLOAD" \
  --default-outbound-access true -o none

say "Application Gateway network isolation (required for a private-only frontend)"
FEATURE_STATE=$(az feature show --namespace Microsoft.Network \
  --name EnableApplicationGatewayNetworkIsolation --query properties.state -o tsv)
if [ "$FEATURE_STATE" != "Registered" ]; then
  az feature register --namespace Microsoft.Network \
    --name EnableApplicationGatewayNetworkIsolation -o none
  waitmsg "network isolation feature to register (up to 30 minutes)"
  for _ in {1..60}; do
    FEATURE_STATE=$(az feature show --namespace Microsoft.Network \
    --name EnableApplicationGatewayNetworkIsolation \
    --query properties.state -o tsv)
    [ "$FEATURE_STATE" = "Registered" ] && break
    sleep 30
  done
  if [ "$FEATURE_STATE" != "Registered" ]; then
    printf >&2 "ERROR: Network isolation feature did not register within 30 minutes (state: %s).\n" "$FEATURE_STATE"
    exit 1
  fi
else
  found "Feature EnableApplicationGatewayNetworkIsolation registered"
fi
az provider register --namespace Microsoft.Network --wait -o none

say "NSG for private Application Gateway: $AGW_NSG"
if exists az network nsg show -g "$RG" -n "$AGW_NSG"; then
  found "NSG $AGW_NSG"
else
  az network nsg create -g "$RG" -n "$AGW_NSG" -l "$LOCATION" -o none
  made "NSG $AGW_NSG created"
fi
if ! exists az network nsg rule show -g "$RG" --nsg-name "$AGW_NSG" -n Allow-Private-HTTP; then
  az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
    -n Allow-Private-HTTP --priority 100 --direction Inbound --access Allow \
    --protocol Tcp --source-address-prefixes VirtualNetwork \
    --destination-address-prefixes "$AGW_PRIVATE_IP" \
    --destination-port-ranges 80 -o none
  made "NSG allows connected private clients to TCP 80"
fi
if ! exists az network nsg rule show -g "$RG" --nsg-name "$AGW_NSG" -n Allow-AzureLoadBalancer; then
  az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
    -n Allow-AzureLoadBalancer --priority 120 --direction Inbound --access Allow \
    --protocol '*' --source-address-prefixes AzureLoadBalancer \
    --destination-port-ranges '*' -o none
  made "NSG allows Azure Load Balancer probes"
fi
if ! exists az network nsg rule show -g "$RG" --nsg-name "$AGW_NSG" -n Deny-Internet-Inbound; then
  az network nsg rule create -g "$RG" --nsg-name "$AGW_NSG" \
    -n Deny-Internet-Inbound --priority 200 --direction Inbound --access Deny \
    --protocol '*' --source-address-prefixes Internet \
    --destination-port-ranges '*' -o none
  made "NSG denies other Internet traffic"
fi
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET_AGW" \
  --network-security-group "$AGW_NSG" -o none
made "NSG $AGW_NSG associated with $SUBNET_AGW"

say "WAF policy: $WAF_POLICY"
if exists az network application-gateway waf-policy show -g "$RG" -n "$WAF_POLICY"; then
  found "WAF policy $WAF_POLICY"
else
  az network application-gateway waf-policy create -g "$RG" -n "$WAF_POLICY" -l "$LOCATION" -o none
  made "WAF policy $WAF_POLICY created"
fi
# Ensure Prevention mode (idempotent -- safe to re-apply)
az network application-gateway waf-policy policy-setting update \
  -g "$RG" --policy-name "$WAF_POLICY" --mode Prevention --state Enabled -o none

say "NSG for IIS VM: $VM_NSG"
if exists az network nsg show -g "$RG" -n "$VM_NSG"; then
  found "NSG $VM_NSG"
else
  az network nsg create -g "$RG" -n "$VM_NSG" -l "$LOCATION" -o none
  made "NSG $VM_NSG created"
fi
if ! exists az network nsg rule show -g "$RG" --nsg-name "$VM_NSG" -n Allow-AGW-HTTP; then
  az network nsg rule create -g "$RG" --nsg-name "$VM_NSG" \
    -n Allow-AGW-HTTP --priority 100 --direction Inbound --access Allow \
    --protocol Tcp --source-address-prefixes "$SUBNET_AGW_CIDR" \
    --destination-port-ranges 80 -o none
  made "VM NSG allows HTTP from the App Gateway subnet"
fi
if ! exists az network nsg rule show -g "$RG" --nsg-name "$VM_NSG" -n Deny-Other-HTTP; then
  az network nsg rule create -g "$RG" --nsg-name "$VM_NSG" \
    -n Deny-Other-HTTP --priority 110 --direction Inbound --access Deny \
    --protocol Tcp --source-address-prefixes '*' \
    --destination-port-ranges 80 -o none
  made "VM NSG denies direct HTTP from other clients"
fi
if exists az network nsg rule show -g "$RG" --nsg-name "$VM_NSG" -n "$NSG_WEB_RULE"; then
  found "NSG rule $NSG_WEB_RULE"
else
  az network nsg rule create -g "$RG" --nsg-name "$VM_NSG" \
    -n "$NSG_WEB_RULE" --priority 200 \
    --destination-port-ranges 80 443 --protocol Tcp \
    --access Allow --direction Outbound -o none
  made "NSG rule $NSG_WEB_RULE created (TCP 80 + 443 outbound)"
fi

say "IIS VM -- Windows Server 2022, in $SUBNET_WORKLOAD: $VM_NAME"
if exists az vm show -g "$RG" -n "$VM_NAME"; then
  found "VM $VM_NAME"
else
  az vm create -g "$RG" -n "$VM_NAME" -l "$LOCATION" \
    --computer-name "$VM_COMPUTER_NAME" \
    --image "$VM_IMAGE" --size "$VM_SIZE" \
    --vnet-name "$VNET" --subnet "$SUBNET_WORKLOAD" \
    --admin-username "$VM_ADMIN" --admin-password "$VM_ADMIN_PASSWORD" \
    --public-ip-address "" --nsg "$VM_NSG" -o none
  made "VM $VM_NAME created"
fi
waitmsg "VM $VM_NAME to finish provisioning"
az vm wait -g "$RG" -n "$VM_NAME" --created -o none
VM_NIC_ID=$(az vm show -g "$RG" -n "$VM_NAME" \
  --query "networkProfile.networkInterfaces[0].id" -o tsv)
az network nic update --ids "$VM_NIC_ID" --network-security-group "$VM_NSG" -o none
VM_PRIVATE_IP=$(az network nic show --ids "$VM_NIC_ID" \
  --query "ipConfigurations[0].privateIPAddress" -o tsv)
if [ -z "$VM_PRIVATE_IP" ]; then
  printf >&2 "ERROR: No private IP found for IIS VM '%s'.\n" "$VM_NAME"
  exit 1
fi

say "Install IIS and deploy Ciao World on $VM_NAME"
IIS_SCRIPT=$(cat <<'PSEOF'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$feature = Install-WindowsFeature -Name Web-Server -IncludeManagementTools
if (-not $feature.Success -or $feature.RestartNeeded -eq 'Yes') {
    throw 'IIS installation failed or requires a restart. Resolve this before continuing.'
}
Import-Module WebAdministration
Set-Service -Name W3SVC -StartupType Automatic
Start-Service -Name W3SVC
(Get-Service -Name W3SVC).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))

$html = @'
<!DOCTYPE html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ciao World</title>
<style>
  body { margin:0; height:100vh; display:flex; align-items:center;
         justify-content:center; font-family:system-ui,sans-serif;
         background:#0b1a2b; color:#fff; }
  h1 { font-size:clamp(2rem,8vw,5rem); }
</style>
</head><body>
  <h1>XXX-Hello-XXX</h1>
</body></html>`);
}).listen(port, () => console.log('Listening on port ' + port));
APPEOF
cat > "$TMP_APP_DIR/package.json" <<'PKGEOF'
{"name":"hello-page","version":"1.0.0","main":"index.js","scripts":{"start":"node index.js"}}
PKGEOF
(cd "$TMP_APP_DIR" && zip -r app.zip . -x "*.zip" >/dev/null)
az webapp config set -g "$RG" -n "$API_APP" \
  --linux-fx-version "NODE|20-lts" -o none
# Enable Oryx build during zip deploy (installs deps / runs start script for Linux)
az webapp config appsettings set -g "$RG" -n "$API_APP" \
  --settings SCM_DO_BUILD_DURING_DEPLOYMENT=true -o none
# Re-runs have an SCM allow rule for the AGW subnet plus an implicit final Deny.
# Temporarily allow unmatched SCM clients so this machine can reach Kudu. The
# EXIT trap restores Deny even if zip deployment fails.
SCM_DEFAULT_ACTION_RELAXED=false
trap cleanup_webapp_deployment EXIT
az webapp config access-restriction set -g "$RG" -n "$API_APP" \
  --scm-default-action Allow -o none
SCM_DEFAULT_ACTION_RELAXED=true
made "Temporarily set SCM default action to Allow for deployment"
sleep 20
# --track-status false avoids the 404 from the deploymentStatus polling endpoint,
# which is a known Azure CLI issue where tracking fails even though the zip deploy succeeds.
az webapp deploy -g "$RG" -n "$API_APP" \
  --src-path "$TMP_APP_DIR/app.zip" --type zip --track-status false -o none
cleanup_webapp_deployment
trap - EXIT
made "Storage-proxy app deployed to $API_APP"

say "Application Gateway public IP: $AGW_PUBLIC_IP"
if exists az network public-ip show -g "$RG" -n "$AGW_PUBLIC_IP"; then
  found "Public IP $AGW_PUBLIC_IP"
else
  az network public-ip create -g "$RG" -n "$AGW_PUBLIC_IP" -l "$LOCATION" \
    --sku Standard --allocation-method Static -o none
  made "Public IP $AGW_PUBLIC_IP created"
fi

say "Application Gateway (WAF_v2, private-only frontend): $AGW_NAME"
if exists az network application-gateway show -g "$RG" -n "$AGW_NAME"; then
  found "App Gateway $AGW_NAME"
else
  az network application-gateway create -g "$RG" -n "$AGW_NAME" -l "$LOCATION" \
    --sku WAF_v2 --capacity 2 \
    --vnet-name "$VNET" --subnet "$SUBNET_AGW" \
    --private-ip-address "$AGW_PRIVATE_IP" \
    --frontend-port 80 \
    --waf-policy "$WAF_POLICY" \
    --servers "$VM_PRIVATE_IP" \
    --priority 100 -o none
  made "App Gateway $AGW_NAME created"
fi
waitmsg "App Gateway $AGW_NAME to finish provisioning"
az network application-gateway wait -g "$RG" -n "$AGW_NAME" --created -o none

AGW_PUBLIC_FRONTEND_COUNT=$(az network application-gateway show -g "$RG" -n "$AGW_NAME" \
  --query "frontendIPConfigurations[?publicIPAddress != null] | length(@)" -o tsv)
if [ "$AGW_PUBLIC_FRONTEND_COUNT" != "0" ]; then
  printf >&2 "ERROR: Expected a private-only Application Gateway, but public frontend count is '%s'.\n" "$AGW_PUBLIC_FRONTEND_COUNT"
  exit 1
fi

AGW_FRONTEND_IP_CONFIG=$(az network application-gateway frontend-ip list \
  -g "$RG" --gateway-name "$AGW_NAME" \
  --query "[?privateIPAddress=='${AGW_PRIVATE_IP}'].name | [0]" -o tsv)
if [ -z "$AGW_FRONTEND_IP_CONFIG" ]; then
  printf >&2 "ERROR: No Application Gateway frontend IP configuration uses private IP '%s'.\n" \
    "$AGW_PRIVATE_IP"
  exit 1
fi
az network application-gateway http-listener update \
  -g "$RG" --gateway-name "$AGW_NAME" -n appGatewayHttpListener \
  --frontend-ip "$AGW_FRONTEND_IP_CONFIG" -o none
made "HTTP listener attached only to private frontend $AGW_PRIVATE_IP"

# Require the expected page, not just an HTTP response from IIS.
if exists az network application-gateway probe show -g "$RG" --gateway-name "$AGW_NAME" -n "$AGW_PROBE"; then
  found "Health probe $AGW_PROBE"
else
  az network application-gateway probe create \
    -g "$RG" --gateway-name "$AGW_NAME" -n "$AGW_PROBE" \
    --protocol Http --host "$VM_PRIVATE_IP" \
    --path "/" --interval 30 --timeout 30 --threshold 3 \
    --match-status-codes 200 --match-body "Ciao World" -o none
  made "Health probe $AGW_PROBE created"
fi

az network application-gateway http-settings update \
  -g "$RG" --gateway-name "$AGW_NAME" -n appGatewayBackendHttpSettings \
  --protocol Http --port 80 --host-name-from-backend-pool false \
  --probe "$AGW_PROBE" -o none
made "Backend HTTP settings updated (HTTP to IIS + content probe)"

say "Verify Ciao World through the private Application Gateway"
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
    Write-Warning "Gateway request $attempt did not return the expected Ciao World page."
    Start-Sleep -Seconds 10
}
throw 'The private Application Gateway did not serve Ciao World after 30 attempts.'
PSEOF
)
run_vm_powershell "$VERIFY_SCRIPT" CIAO_WORLD_GATEWAY_READY \
  --parameters "GatewayIp=$AGW_PRIVATE_IP"

echo ""
echo "=== Done ==="
echo "Resource group: $RG"
echo "Ciao World URL: http://${AGW_PRIVATE_IP}/"
echo "Open this URL from the VM, or a network connected to the VNet by VPN/ExpressRoute/peering."
echo "Application Gateway: private-only; no public IP. HTTP listener and HTTP backend on port 80."
echo "IIS VM: $VM_NAME ($VM_PRIVATE_IP), no public IP -- use Bastion or VPN to connect."
echo 'HTML file on the Windows VM: C:\inetpub\wwwroot\index.html'
echo "IIS and the gateway URL were verified to serve Ciao World."
