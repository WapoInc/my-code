#!/usr/bin/env bash

set -euo pipefail
umask 077

if [[ $# -gt 0 ]]; then
  if [[ $# -eq 1 && "$1" == "--help" ]]; then
    printf 'Usage: %s\nConfigure terraform.tfvars, then run interactively to sign in and select an Azure subscription.\nSet RESET_TERRAFORM_STATE=true to review destruction of tracked resources, back up and reset local state, then redeploy.\n' "$0"
    exit 0
  fi
  printf 'Unknown arguments. Usage: %s [--help]\n' "$0" >&2
  exit 1
fi

RESET_TERRAFORM_STATE="${RESET_TERRAFORM_STATE:-false}"
case "$RESET_TERRAFORM_STATE" in
  true|false) ;;
  *)
    printf 'RESET_TERRAFORM_STATE must be true or false.\n' >&2
    exit 1
    ;;
esac

for command_name in terraform az jq; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Required command not found: %s. Install it before running this script.\n' "$command_name" >&2
    exit 1
  fi
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

PLAN_FILE=""
cleanup() {
  if [[ -n "$PLAN_FILE" ]]; then
    rm -f -- "$PLAN_FILE"
  fi
  unset TF_VAR_admin_password TF_VAR_vpn_shared_key PREVIOUS_SETTINGS
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ ! -t 0 ]]; then
  printf 'Run this script in an interactive terminal to review and approve the deployment.\n' >&2
  exit 1
fi

printf 'Signing in to Azure...\n'
az login --output none
SUBSCRIPTIONS="$(az account list --query "[?state=='Enabled'].[id, name, tenantId]" --output tsv)"
if [[ -z "$SUBSCRIPTIONS" ]]; then
  printf 'No enabled Azure subscriptions are available for this account.\n' >&2
  exit 1
fi

SUBSCRIPTION_IDS=()
SUBSCRIPTION_NAMES=()
SUBSCRIPTION_TENANTS=()
while IFS=$'\t' read -r subscription_id subscription_name tenant_id; do
  if [[ -z "$subscription_id" || -z "$subscription_name" || -z "$tenant_id" ]]; then
    printf 'Azure CLI returned an incomplete subscription entry.\n' >&2
    exit 1
  fi
  SUBSCRIPTION_IDS+=("$subscription_id")
  SUBSCRIPTION_NAMES+=("$subscription_name")
  SUBSCRIPTION_TENANTS+=("$tenant_id")
done <<< "$SUBSCRIPTIONS"

printf '\nAvailable subscriptions:\n'
for ((index = 0; index < ${#SUBSCRIPTION_IDS[@]}; index++)); do
  printf '  %d) %s (%s)\n' "$((index + 1))" "${SUBSCRIPTION_NAMES[index]}" "${SUBSCRIPTION_IDS[index]}"
done

SELECTED_SUBSCRIPTION_ID=""
while [[ -z "$SELECTED_SUBSCRIPTION_ID" ]]; do
  if ! read -r -p "Select a subscription number: " SELECTION; then
    printf '\nNo subscription selected. Deployment cancelled.\n' >&2
    exit 1
  fi
  for ((index = 0; index < ${#SUBSCRIPTION_IDS[@]}; index++)); do
    if [[ "$SELECTION" == "$((index + 1))" ]]; then
      SELECTED_SUBSCRIPTION_ID="${SUBSCRIPTION_IDS[index]}"
      SELECTED_TENANT_ID="${SUBSCRIPTION_TENANTS[index]}"
      SELECTED_SUBSCRIPTION_NAME="${SUBSCRIPTION_NAMES[index]}"
      break
    fi
  done
  if [[ -z "$SELECTED_SUBSCRIPTION_ID" ]]; then
    printf 'Enter a number from 1 to %d.\n' "${#SUBSCRIPTION_IDS[@]}" >&2
  fi
done

az account set --subscription "$SELECTED_SUBSCRIPTION_ID"
export ARM_SUBSCRIPTION_ID="$SELECTED_SUBSCRIPTION_ID"
export ARM_TENANT_ID="$SELECTED_TENANT_ID"
printf 'Selected subscription: %s (%s)\n' "$SELECTED_SUBSCRIPTION_NAME" "$SELECTED_SUBSCRIPTION_ID"

printf 'Validating the instructor lab configuration...\n'
terraform init -input=false
terraform fmt -check -recursive
terraform validate

if [[ "$RESET_TERRAFORM_STATE" == "true" ]]; then
  if [[ "$(terraform workspace show)" != "default" ]]; then
    printf 'State reset supports only the default Terraform workspace.\n' >&2
    exit 1
  fi
  BACKEND_STATE_FILE="${TF_DATA_DIR:-.terraform}/terraform.tfstate"
  if [[ -f "$BACKEND_STATE_FILE" ]] && ! jq -e '
    .backend.type == "local" and
    ((.backend.config.path // "") == "" or .backend.config.path == "terraform.tfstate")
  ' "$BACKEND_STATE_FILE" >/dev/null; then
    printf 'State reset supports only the local backend with the default terraform.tfstate path.\n' >&2
    exit 1
  fi
  if [[ ! -f terraform.tfstate ]]; then
    printf 'No local terraform.tfstate exists. Run without RESET_TERRAFORM_STATE to deploy a new lab.\n' >&2
    exit 1
  fi
fi

if ! PREVIOUS_SETTINGS="$(terraform show -json | jq -ce '
  def single_value($label):
    map(select(. != null and . != "")) | unique |
    if length == 0 then null
    elif length == 1 then .[0]
    else error("Previous state has conflicting " + $label + "; supply a consistent deployment state.")
    end;
  [.values.root_module.resources[]?] as $resources |
  [$resources[] | select(.type == "azurerm_linux_virtual_machine" and .name == "this") | .values] as $vms |
  [$resources[] | select(.type == "azurerm_resource_group" and .name == "this") | .values] as $groups |
  {
    has_vms: ($vms | length > 0),
    subscription_id: ([$groups[], $vms[] | .id | select(. != null) | split("/")[2]] | single_value("subscription IDs")),
    resource_group_name: ([$groups[].name, $vms[].resource_group_name] | single_value("resource groups")),
    location: ([$vms[].location] | single_value("VM regions")),
    admin_username: ([$vms[].admin_username] | single_value("VM administrator usernames")),
    admin_password: ([$vms[].admin_password] | single_value("VM administrator passwords")),
    vpn_shared_key: ([$resources[] | select(.type == "azurerm_virtual_network_gateway_connection") | .values.shared_key] | single_value("VPN shared keys"))
  }
')"; then
  printf 'Could not read consistent settings from the selected Terraform state. Deployment cancelled.\n' >&2
  exit 1
fi

REUSE_PREVIOUS_SETTINGS="$(jq -r '.has_vms' <<< "$PREVIOUS_SETTINGS")"
if [[ "$REUSE_PREVIOUS_SETTINGS" == "true" ]]; then
  PREVIOUS_SUBSCRIPTION_ID="$(jq -r '.subscription_id // empty' <<< "$PREVIOUS_SETTINGS")"
  if [[ "$PREVIOUS_SUBSCRIPTION_ID" != "$SELECTED_SUBSCRIPTION_ID" ]]; then
    printf 'The selected Terraform state belongs to a different subscription. Select its subscription or use a separate workspace. Deployment cancelled.\n' >&2
    exit 1
  fi
  export TF_VAR_location="${TF_VAR_location:-$(jq -r '.location // empty' <<< "$PREVIOUS_SETTINGS")}"
  export TF_VAR_admin_username="${TF_VAR_admin_username:-$(jq -r '.admin_username // empty' <<< "$PREVIOUS_SETTINGS")}"
  export TF_VAR_admin_password="${TF_VAR_admin_password:-$(jq -r '.admin_password // empty' <<< "$PREVIOUS_SETTINGS")}"
  export TF_VAR_vpn_shared_key="${TF_VAR_vpn_shared_key:-$(jq -r '.vpn_shared_key // empty' <<< "$PREVIOUS_SETTINGS")}"
  if [[ -z "$TF_VAR_location" || -z "$TF_VAR_admin_username" ||
    -z "$TF_VAR_admin_password" || -z "$TF_VAR_vpn_shared_key" ]]; then
    printf 'Previous state is missing region or credentials. Supply the missing TF_VAR_location, TF_VAR_admin_username, TF_VAR_admin_password or TF_VAR_vpn_shared_key securely. Deployment cancelled.\n' >&2
    exit 1
  fi
  printf 'Reusing the previous VM region, administrator credentials and VPN shared key from the selected state.\n'
fi

RESOURCE_GROUP_NAME="${TF_VAR_resource_group_name:-}"
if [[ "$REUSE_PREVIOUS_SETTINGS" == "true" && -z "$RESOURCE_GROUP_NAME" ]]; then
  RESOURCE_GROUP_NAME="$(jq -r '.resource_group_name // empty' <<< "$PREVIOUS_SETTINGS")"
  if [[ -z "$RESOURCE_GROUP_NAME" ]]; then
    printf 'Previous state is missing the resource group name. Set TF_VAR_resource_group_name. Deployment cancelled.\n' >&2
    exit 1
  fi
fi
while [[ -z "$RESOURCE_GROUP_NAME" ]]; do
  if ! read -r -p "Resource group name [${TF_VAR_resource_group_name:-}]: " RESOURCE_GROUP_NAME; then
    printf '\nNo resource group selected. Deployment cancelled.\n' >&2
    exit 1
  fi
  RESOURCE_GROUP_NAME="${RESOURCE_GROUP_NAME:-${TF_VAR_resource_group_name:-}}"
  if [[ -z "$RESOURCE_GROUP_NAME" ]]; then
    printf 'The resource group name cannot be empty.\n' >&2
  fi
done

GROUP_EXISTS="$(az group exists --name "$RESOURCE_GROUP_NAME" --subscription "$SELECTED_SUBSCRIPTION_ID" --output tsv)"
case "$GROUP_EXISTS" in
  true)
    printf 'Using existing resource group: %s\n' "$RESOURCE_GROUP_NAME"
    ;;
  false)
    printf 'Resource group %s does not exist in the selected subscription.\n' "$RESOURCE_GROUP_NAME"
    if ! read -r -p "Type 'create' to create it, or anything else to cancel: " CREATE_CONFIRMATION; then
      printf '\nNo creation confirmation received. Deployment cancelled.\n' >&2
      exit 1
    fi
    if [[ "$CREATE_CONFIRMATION" != "create" ]]; then
      printf 'Deployment cancelled. No resource group was created.\n'
      exit 0
    fi
    RESOURCE_GROUP_LOCATION="${TF_VAR_location:-}"
    while [[ -z "$RESOURCE_GROUP_LOCATION" ]]; do
      if ! read -r -p "Azure region for the new resource group (for example, westeurope): " RESOURCE_GROUP_LOCATION; then
        printf '\nNo Azure region supplied. Deployment cancelled.\n' >&2
        exit 1
      fi
      if [[ -z "$RESOURCE_GROUP_LOCATION" ]]; then
        printf 'The Azure region cannot be empty.\n' >&2
      fi
    done
    printf 'Creating resource group %s in %s...\n' "$RESOURCE_GROUP_NAME" "$RESOURCE_GROUP_LOCATION"
    az group create \
      --name "$RESOURCE_GROUP_NAME" \
      --location "$RESOURCE_GROUP_LOCATION" \
      --subscription "$SELECTED_SUBSCRIPTION_ID" \
      --output none
    printf 'Resource group created outside Terraform; it will remain if planning fails, deployment is cancelled, or terraform destroy is run.\n'
    ;;
  *)
    printf 'Unexpected response from Azure CLI when checking the resource group: %s\n' "$GROUP_EXISTS" >&2
    exit 1
    ;;
esac

RESOURCE_GROUP_PORTAL_NAME="$(jq -rn --arg name "$RESOURCE_GROUP_NAME" '$name | @uri')"
printf '\nWatch this resource group in Azure Portal:\n'
printf 'Resources: https://portal.azure.com/#resource/subscriptions/%s/resourceGroups/%s/overview\n' "$SELECTED_SUBSCRIPTION_ID" "$RESOURCE_GROUP_PORTAL_NAME"
printf 'Activity Log: https://portal.azure.com/#resource/subscriptions/%s/resourceGroups/%s/activitylog\n' "$SELECTED_SUBSCRIPTION_ID" "$RESOURCE_GROUP_PORTAL_NAME"
printf 'Terraform shows resource creation progress below; it does not create an ARM deployment-history record.\n'

if [[ -z "${TF_VAR_admin_password:-}" ]]; then
  if ! read -r -s -p "VM administrator password: " TF_VAR_admin_password; then
    printf '\nCould not read the VM administrator password.\n' >&2
    exit 1
  fi
  printf '\n'
fi
if [[ -z "$TF_VAR_admin_password" ]]; then
  printf 'The VM administrator password cannot be empty.\n' >&2
  exit 1
fi
export TF_VAR_admin_password

if [[ -z "${TF_VAR_vpn_shared_key:-}" ]]; then
  if ! read -r -s -p "VPN pre-shared key (used for both IPsec connections): " TF_VAR_vpn_shared_key; then
    printf '\nCould not read the VPN pre-shared key.\n' >&2
    exit 1
  fi
  printf '\n'
fi
if [[ -z "$TF_VAR_vpn_shared_key" ]]; then
  printf 'The VPN pre-shared key cannot be empty.\n' >&2
  exit 1
fi
export TF_VAR_vpn_shared_key

if [[ -z "${TF_VAR_ssh_source_cidr:-}" ]]; then
  if ! command -v curl >/dev/null 2>&1; then
    printf 'curl is required to detect the SSH source IP. Install it or set TF_VAR_ssh_source_cidr.\n' >&2
    exit 1
  fi
  printf 'Detecting this computer'\''s public IPv4 for SSH access...\n'
  if ! SSH_SOURCE_IP="$(curl --ipv4 --fail --silent --show-error --max-time 15 https://api.ipify.org)"; then
    printf 'Could not detect the SSH source IP. Set TF_VAR_ssh_source_cidr to a trusted IPv4 CIDR or retry.\n' >&2
    exit 1
  fi
  if [[ ! "$SSH_SOURCE_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    printf 'IP detection returned an invalid IPv4 address. Set TF_VAR_ssh_source_cidr or retry.\n' >&2
    exit 1
  fi
  IFS='.' read -r -a SSH_SOURCE_OCTETS <<< "$SSH_SOURCE_IP"
  for octet in "${SSH_SOURCE_OCTETS[@]}"; do
    if ((10#$octet > 255)); then
      printf 'IP detection returned an invalid IPv4 address. Set TF_VAR_ssh_source_cidr or retry.\n' >&2
      exit 1
    fi
  done
  export TF_VAR_ssh_source_cidr="$SSH_SOURCE_IP/32"
  printf 'Default SSH source: %s (variable files take precedence).\n' "$TF_VAR_ssh_source_cidr"
fi

PLAN_FILE="$(mktemp "$SCRIPT_DIR/.deploy-plan.XXXXXX")"
if [[ "$RESET_TERRAFORM_STATE" == "true" ]]; then
  printf '\nWARNING: All resources tracked in this state will be destroyed, including resources in other resource groups. VM data will be lost and connectivity interrupted.\n'
  printf 'Untracked Azure resources and the existing resource groups will NOT be deleted.\n'
  terraform plan -input=false -destroy \
    -var="subscription_id=$SELECTED_SUBSCRIPTION_ID" \
    -var="resource_group_name=$RESOURCE_GROUP_NAME" \
    -out="$PLAN_FILE"
  if ! read -r -p "Review the destroy plan above. Type 'destroy-and-redeploy' to proceed, or anything else to cancel: " RESET_CONFIRMATION; then
    printf '\nNo reset confirmation received. Deployment cancelled; state retained.\n' >&2
    exit 1
  fi
  if [[ "$RESET_CONFIRMATION" != "destroy-and-redeploy" ]]; then
    printf 'Deployment cancelled. No resources were destroyed and state was retained.\n'
    exit 0
  fi

  STATE_BACKUP_DIR="$(mktemp -d "$SCRIPT_DIR/.state-backup.XXXXXX")"
  cp terraform.tfstate "$STATE_BACKUP_DIR/before-destroy.tfstate"
  if [[ -f terraform.tfstate.backup ]]; then
    cp terraform.tfstate.backup "$STATE_BACKUP_DIR/before-destroy.tfstate.backup"
  fi
  printf 'Protected state backup: %s\n' "$STATE_BACKUP_DIR"
  if ! terraform apply -input=false "$PLAN_FILE"; then
    printf 'Destruction failed. Current state and backups were retained; state was not reset and redeployment was not attempted.\n' >&2
    exit 1
  fi
  if ! jq -e '(.resources | type == "array") and all(.resources[]; .mode == "data")' terraform.tfstate >/dev/null; then
    printf 'State still contains managed resources or could not be verified. State was not reset; redeployment cancelled.\n' >&2
    exit 1
  fi
  if [[ -f terraform.tfstate.backup ]]; then
    mv terraform.tfstate.backup "$STATE_BACKUP_DIR/after-destroy.tfstate.backup"
  fi
  mv terraform.tfstate "$STATE_BACKUP_DIR/after-destroy.tfstate"
  printf 'Destruction succeeded and local state was reset. Planning a fresh deployment...\n'
fi

printf 'Planning deployment into resource group %s...\n' "$RESOURCE_GROUP_NAME"
terraform plan -input=false \
  -var="subscription_id=$SELECTED_SUBSCRIPTION_ID" \
  -var="resource_group_name=$RESOURCE_GROUP_NAME" \
  -out="$PLAN_FILE"

printf '\nFirewall and VPN gateways incur ongoing charges. Gateways can take 30-60 minutes to provision.\n'
if ! read -r -p "Review the plan above. Type 'apply' to deploy, or anything else to cancel: " CONFIRMATION; then
  printf '\nNo confirmation received. Deployment cancelled.\n' >&2
  exit 1
fi
if [[ "$CONFIRMATION" != "apply" ]]; then
  printf 'Deployment cancelled. No resources were applied.\n'
  exit 0
fi

printf 'Applying with up to 10 concurrent operations. Both VPN gateways are independent; local network gateways need only their remote public IPs.\n'
terraform apply -input=false -parallelism=10 "$PLAN_FILE"
printf '\nDeployment complete. Outputs:\n'
terraform output
