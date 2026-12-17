#!/usr/bin/env bash
# Deploys named ExpressRoute Direct ports and their shared resource group with Terraform.
# New names add ports; previously deployed ports remain managed and are not deleted.
# Always use this script to retain existing names automatically. For direct Terraform
# commands, supply port_names with all previously deployed names.
#
# Location: my-code/Terraform/Claud generated from JSON files in Azure/Create ExpressRoute Direct
# (the script cd's to its own folder, so it can also be run from anywhere by full path)
#
# Usage:
#   cd "/Users/vinceresente/my-code/Terraform/Claud generated from JSON files in Azure/Create ExpressRoute Direct"
#   ./deploy.sh          # check, plan, ask, then apply
#   ./deploy.sh --plan     # stop after the plan
#   ./deploy.sh --destroy  # destroy ALL tracked ports and their shared resource group
set -euo pipefail

SUBSCRIPTION_ID="0cfd0d2a-2b38-4c93-ba14-cf79185bc683"
PLAN_FILE="tfplan"
MODE="${1:-apply}"

# Always run from the folder this script lives in, so the .tf files are found.
cd "$(dirname "$0")"

info() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }

confirm() {
  local reply
  read -r -p "$1 [y/N] " reply
  [[ "$reply" =~ ^[Yy]$ ]]
}

info "Checking tools"
command -v az >/dev/null        || die "Azure CLI (az) is not installed."
command -v terraform >/dev/null || die "Terraform is not installed."

info "Checking Azure sign-in"
if ! az account show >/dev/null 2>&1; then
  warn "Not signed in; starting az login."
  az login >/dev/null
fi
az account set --subscription "$SUBSCRIPTION_ID"
az account show --query "{subscription:name, id:id, tenant:tenantDisplayName}" -o table
export ARM_SUBSCRIPTION_ID="$SUBSCRIPTION_ID"

if [[ "$MODE" != "--destroy" ]]; then
  info "Checking ExpressRoute Direct feature (Microsoft.Network/AllowExpressRoutePorts)"
  state="$(az feature show --namespace Microsoft.Network --name AllowExpressRoutePorts \
            --query properties.state -o tsv 2>/dev/null || echo NotRegistered)"
  echo "Feature state: $state"
  if [[ "$state" != "Registered" ]]; then
    if [[ "$state" != "Registering" ]]; then
      warn "ExpressRoute Direct is not enabled on this subscription; creating the port will fail without it."
      confirm "Register AllowExpressRoutePorts on this subscription now?" \
        || die "Feature not registered. Register it and run this script again."
      az feature register --namespace Microsoft.Network --name AllowExpressRoutePorts -o none
    fi
    echo "Waiting for registration (checks every 30s, up to 20 minutes)..."
    for _ in $(seq 1 40); do
      state="$(az feature show --namespace Microsoft.Network --name AllowExpressRoutePorts \
                --query properties.state -o tsv)"
      [[ "$state" == "Registered" ]] && break
      echo "  still $state..."
      sleep 30
    done
    [[ "$state" == "Registered" ]] \
      || die "Feature is still '$state'. It may need Microsoft approval; run this script again once it shows Registered."
    az provider register --namespace Microsoft.Network --wait -o none
    echo "Feature registered."
  fi
fi

info "terraform init"
terraform init -input=false

info "terraform fmt + validate"
terraform fmt -check || warn "Some files are not formatted (run 'terraform fmt'); continuing."
terraform validate

if [[ "$MODE" != "--destroy" ]]; then
  info "ExpressRoute Direct port name"
  DEFAULT_NAME="$(sed -n 's/^name[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' terraform.tfvars)"
  read -r -p "Enter the ERD name [${DEFAULT_NAME}]: " ERD_NAME
  ERD_NAME="${ERD_NAME:-$DEFAULT_NAME}"
  # Azure: 1-80 chars; letters, digits, '.', '_', '-'; start with letter/digit; end with letter/digit/'_'.
  [[ "$ERD_NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9._-]{0,78}[A-Za-z0-9_])?$ ]] \
    || die "Invalid ERD name '$ERD_NAME' (1-80 chars: letters, digits, . _ -; start with a letter/digit)."

  echo "Using ERD name: $ERD_NAME"
fi

PORT_NAMES="["
if [[ -f terraform.tfstate ]]; then
  STATE_ADDRESSES="$(terraform state list)"
  if grep -Fxq 'azurerm_express_route_port.this' <<< "$STATE_ADDRESSES"; then
    CURRENT_PORT="$(terraform state show -no-color azurerm_express_route_port.this)"
    CURRENT_NAME="$(sed -n 's/^[[:space:]]*name[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' <<< "$CURRENT_PORT")"
    [[ "$CURRENT_NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9._-]{0,78}[A-Za-z0-9_])?$ ]] \
      || die "Cannot determine a valid name for the existing port; state was not migrated."
    info "Migrating existing port '$CURRENT_NAME' to name-keyed state (no Azure changes)"
    terraform state mv 'azurerm_express_route_port.this' \
      "azurerm_express_route_port.this[\"$CURRENT_NAME\"]"
    STATE_ADDRESSES="$(terraform state list)"
  fi
  while IFS= read -r address; do
    if [[ "$address" == 'azurerm_express_route_port.this["'* ]]; then
      port_name="${address#*'["'}"
      port_name="${port_name%'"]'}"
      [[ "$port_name" =~ ^[A-Za-z0-9]([A-Za-z0-9._-]{0,78}[A-Za-z0-9_])?$ ]] \
        || die "Invalid port name in state: $port_name"
      PORT_NAMES+="\"$port_name\","
    fi
  done <<< "$STATE_ADDRESSES"
fi
PORT_NAMES="${PORT_NAMES%,}]"

info "terraform plan"
if [[ "$MODE" == "--destroy" ]]; then
  terraform plan -destroy -input=false -var "port_names=$PORT_NAMES" -out "$PLAN_FILE"
else
  terraform plan -input=false -var "name=$ERD_NAME" -var "port_names=$PORT_NAMES" -out "$PLAN_FILE"
fi

if [[ "$MODE" == "--plan" ]]; then
  info "Plan saved to $PLAN_FILE. Not applying (--plan)."
  exit 0
fi

if [[ "$MODE" == "--destroy" ]]; then
  warn "This DESTROYS ALL tracked ExpressRoute Direct ports and their shared resource group."
else
  warn "Billing for the ExpressRoute Direct port starts as soon as it is created."
fi
if ! confirm "Apply this plan?"; then
  rm -f "$PLAN_FILE"
  info "Cancelled; nothing was changed."
  exit 0
fi

info "terraform apply"
terraform apply -input=false "$PLAN_FILE"
rm -f "$PLAN_FILE"

if [[ "$MODE" != "--destroy" ]]; then
  info "Outputs"
  terraform output
fi
info "Done."
