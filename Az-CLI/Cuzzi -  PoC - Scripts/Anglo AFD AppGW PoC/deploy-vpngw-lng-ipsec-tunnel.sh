#!/usr/bin/env bash
# Run: bash deploy-vpngw-lng-ipsec-tunnel.sh
# Requires az login and the intended subscription selected.
# Reuses existing tnet-appgw / tnet-vnet / GatewaySubnet (10.40.0.0/27).
# Creates only the VPN public IP, VPN gateway, LNG, and S2S IPsec connection.
# Does not deploy or modify the VM, Application Gateway, WAF, or other subnets.
# Configure the on-premises device with the Azure VPN public IP printed below.
# The PSK is the resource group name as requested; use a random PSK in production.
set +x
set -euo pipefail

RG="tnet-appgw"
LOCATION="southafricanorth"
VNET="tnet-vnet"
VNET_CIDR="10.40.0.0/24"
VPN_GW_NAME="vpn-gw-tnet-appgw"
VPN_GW_SKU="VpnGw1AZ"
VPN_PUBLIC_IP="pip-vpn-gw-tnet-appgw"
LNG_NAME="tnet-appgw-lng"
ONPREM_PUBLIC_IP="156.155.28.158"
ONPREM_CIDR="192.168.2.0/24"
VPN_CONNECTION="tnet-appgw-s2s"

say() { printf '\n>> %s\n' "$*"; }

resource_exists() {
  local count
  count=$(az resource list -g "$RG" --resource-type "$1" --name "$2" \
    --query "length(@)" -o tsv) || exit 1
  [ "$count" -gt 0 ]
}

say "Checking Azure context and existing network"
az account show --query '{subscription:name,id:id}' -o table
az group show -n "$RG" -o none
az network vnet show -g "$RG" -n "$VNET" -o none
GATEWAY_NSG=$(az network vnet subnet show -g "$RG" --vnet-name "$VNET" \
  -n GatewaySubnet --query networkSecurityGroup.id -o tsv)
if [ -n "$GATEWAY_NSG" ]; then
  printf 'ERROR: GatewaySubnet must not have an NSG attached. Remove it before deploying VPN Gateway.\n' >&2
  exit 1
fi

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

printf '\nVPN resources provisioned. Resource group: %s\n' "$RG"
printf 'Azure VPN gateway: %s; SKU: %s; public IP: %s\n' "$VPN_GW_NAME" "$VPN_GW_SKU" "$VPN_IP_ADDRESS"
printf 'Local network gateway: %s; on-premises peer: %s; LAN prefix: %s\n' "$LNG_NAME" "$ONPREM_PUBLIC_IP" "$ONPREM_CIDR"
printf 'On the on-premises VPN device, use Azure peer %s and remote prefix %s, with the same PSK.\n' "$VPN_IP_ADDRESS" "$VNET_CIDR"
printf 'VPN connection: %s; current tunnel status: %s\n' "$VPN_CONNECTION" "$VPN_STATUS"
