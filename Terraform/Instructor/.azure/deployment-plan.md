# Deployment Plan: On-prem SSH NSG rule

Status: Deployed

## Scope

Add only the existing Terraform-defined `Allow-SSH-From-Trusted-Source` rule
to the deployed `onprem-vm-nsg`, using this computer's detected public IPv4 /32.
Use a targeted Azure CLI update; do not apply the entire Terraform lab.

## Target

- Subscription: `0cfd0d2a-2b38-4c93-ba14-cf79185bc683`
- Tenant: `5cba78fe-cc40-479a-9ee1-255423641bc9`
- Resource group: `TF-Instructure-rg1`
- Location: `southafricanorth`
- Recipe type: Azure CLI

## Changes

- Allow inbound TCP destination port 22 from one IPv4 /32, priority 1000.
- Retain both existing on-prem NIC associations.
- Preserve all other Azure resources and Terraform source and state.
- Detect IPv4 through api.ipify.org with user approval; reject invalid output.

## Approval

The user approved this targeted update and creating this deployment plan.
The user confirmed the subscription, resource group, existing location, and
detected single-IP source in the final confirmation.

## Validation

- [x] All validation checks pass
  - [x] Core validation: CLI and auth; ARM build, validate and what-if are not
    applicable to a service-specific CLI rule update without an ARM template.
  - [x] Docker build: not applicable (no containers).
  - [x] Azure Policy assignments checked at the resource-group scope.
  - [x] Azure CLI is installed and authenticated to the target subscription.
  - [x] Existing resource group, NSG, NIC associations, and rule priority checked.
  - [x] Detected SSH source is valid IPv4 /32.
  - [x] Terraform formatting, validation, and mocked tests pass.
  - [x] RBAC reviewed; no role assignments are created or changed.

This is an existing NSG rule update, not a new application or ARM deployment.
Application builds, Node.js runtime checks, templates, quota provisioning,
AZD environments, and container registry checks are not applicable.

## Validation Proof

Validated at `2026-11-29T08:08:55Z`.

- `az account show`: target subscription and tenant confirmed.
- `az group show`: existing group confirmed in `southafricanorth`.
- `az network nsg show`: both on-prem NICs attached; no custom rules,
  so priority 1000 is available.
- `az policy assignment list --disable-scope-strict-match`: no applicable
  assignments returned for the target resource-group scope.
- `terraform fmt -check variables.tf compute.tf tests/instructor.tftest.hcl`:
  passed.
- `terraform validate`: passed.
- `terraform test -filter=tests/instructor.tftest.hcl`: 9 passed, 0 failed.
- Python `ipaddress` validation: confirmed detected source is a single global
  IPv4 /32.
- Static RBAC review: no managed identities or role assignments in the Terraform
  configuration; none added by this rule update.
- Application/Node.js/container builds, ARM template validation and what-if:
  not applicable to this existing service-specific CLI rule update.

## Verification

Read back the rule and both NIC associations after applying.
SSH login itself requires the user's VM credentials and is not in scope.

## Deployment Proof

- `az network nsg rule create`: succeeded for the approved existing NSG.
- Live read-back verified exactly one custom rule:
  `Allow-SSH-From-Trusted-Source`, inbound Allow TCP 22, priority 1000,
  one approved IPv4 /32 source, wildcard source port and destination address.
- Live read-back verified both `onprem-vm1-nic` and `onprem-vm2-nic` remain
  associated with the NSG.
- Live permissions query confirmed management actions include NSG rule writes.
  No RBAC assignments were created or changed.
- No other Azure resources were changed. Terraform state was not rewritten;
  the next normal plan refreshes the NSG from Azure. The Terraform rule uses
  `ssh_source_cidr`; keep supplying the approved /32 or use script detection.
- SSH authentication and guest firewall behavior were not tested.
