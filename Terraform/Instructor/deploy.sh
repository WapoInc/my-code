#!/usr/bin/env bash

set -euo pipefail
umask 077

if [[ $# -gt 0 ]]; then
  if [[ $# -eq 1 && "$1" == "--help" ]]; then
    printf 'Usage: %s\nConfigure terraform.tfvars, then run interactively to sign in and select an Azure subscription.\n' "$0"
    exit 0
  fi
  printf 'Unknown arguments. Usage: %s [--help]\n' "$0" >&2
  exit 1
fi

for command_name in terraform az; do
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
  unset TF_VAR_admin_password TF_VAR_vpn_shared_key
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

RESOURCE_GROUP_NAME=""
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
    RESOURCE_GROUP_LOCATION=""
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

if [[ -z "${TF_VAR_admin_password:-}" ]]; then
  if ! read -r -s -p "VM administrator password: " TF_VAR_admin_password; then
    printf '\nCould not read the VM administrator password.\n' >&2
    exit 1
  fi
  printf '\n'
fi
if [[ -z "${TF_VAR_vpn_shared_key:-}" ]]; then
  if ! read -r -s -p "VPN pre-shared key: " TF_VAR_vpn_shared_key; then
    printf '\nCould not read the VPN pre-shared key.\n' >&2
    exit 1
  fi
  printf '\n'
fi
if [[ -z "$TF_VAR_admin_password" || -z "$TF_VAR_vpn_shared_key" ]]; then
  printf 'The VM administrator password and VPN pre-shared key cannot be empty.\n' >&2
  exit 1
fi
export TF_VAR_admin_password TF_VAR_vpn_shared_key

PLAN_FILE="$(mktemp "$SCRIPT_DIR/.deploy-plan.XXXXXX")"
printf 'Planning deployment into resource group %s...\n' "$RESOURCE_GROUP_NAME"
terraform plan \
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

terraform apply -input=false "$PLAN_FILE"
printf '\nDeployment complete. Outputs:\n'
terraform output
