#!/usr/bin/env bash
set -euo pipefail
umask 077

# macOS script supplies a real terminal without requiring expect.
if [[ "$(uname -s)" != "Darwin" ]]; then
  printf 'These interactive script tests require macOS.\n' >&2
  exit 1
fi

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/instructor-reset-tests.XXXXXX")"
trap 'rm -r -- "$TEST_DIR"' EXIT
mkdir "$TEST_DIR/bin"

cat > "$TEST_DIR/bin/az" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  "account list") printf 'test-sub\tTest subscription\ttest-tenant\n' ;;
  "group exists") printf 'true\n' ;;
esac
EOF

cat > "$TEST_DIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'lookup\n' >> "$TEST_LOOKUPS"
case "$TEST_MODE" in
  lookup-failure)
    printf 'Simulated IP lookup failure.\n' >&2
    exit 1
    ;;
  invalid-detected-source) printf '999.1.2.3\n' ;;
  invalid-ip-format) printf 'not-an-ip\n' ;;
  *) printf '203.0.113.2\n' ;;
esac
EOF

cat > "$TEST_DIR/bin/terraform" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  init|fmt|validate) ;;
  workspace) printf '%s\n' "${TEST_WORKSPACE:-default}" ;;
  plan)
    kind="deploy"
    input_enabled=true
    for argument in "$@"; do
      [[ "$argument" != "-destroy" ]] || kind="destroy"
      [[ "$argument" != "-input=false" ]] || input_enabled=false
    done
    printf 'plan:%s\n' "$kind" >> "$TEST_CALLS"
    if [[ "$input_enabled" != "false" ]]; then
      printf 'Unexpected interactive Terraform planning.\n' >&2
      exit 1
    fi
    if [[ "$TEST_MODE" == "source-from-file" ]]; then
      [[ "${TF_VAR_ssh_source_cidr:-}" == "203.0.113.2/32" ]]
      grep -q '^ssh_source_cidr = "203.0.113.1/32"$' terraform.tfvars
    elif [[ "$TEST_MODE" == "detected-source" || "$TEST_MODE" == "detected-destroy-source" ]]; then
      [[ "${TF_VAR_ssh_source_cidr:-}" == "203.0.113.2/32" ]]
    elif [[ -z "${TF_VAR_ssh_source_cidr:-}" ]]; then
      printf 'No value for required variable ssh_source_cidr.\n' >&2
      exit 1
    fi
    for argument in "$@"; do
      if [[ "$argument" == -out=* ]]; then
        printf '%s\n' "$kind" > "${argument#-out=}"
      fi
    done
    ;;
  apply)
    kind="$(cat "$3")"
    printf 'apply:%s\n' "$kind" >> "$TEST_CALLS"
    if [[ "$kind" == "destroy" ]]; then
      if [[ "$TEST_MODE" == "destroy-failure" ]]; then
        printf 'Simulated destroy failure.\n' >&2
        exit 1
      fi
      if [[ "$TEST_MODE" != "managed-remains" ]]; then
        printf '{"resources":[]}\n' > terraform.tfstate
      fi
    else
      [[ ! -f terraform.tfstate ]] || exit 1
      [[ ! -f terraform.tfstate.backup ]] || exit 1
      printf '{"resources":[{"mode":"managed","name":"new-lab"}]}\n' > terraform.tfstate
    fi
    ;;
  output) ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TEST_DIR/bin/az" "$TEST_DIR/bin/terraform" "$TEST_DIR/bin/curl"
export PATH="$TEST_DIR/bin:$PATH"
export TF_VAR_admin_password="mock-only"
export TF_VAR_vpn_shared_key="mock-only-vpn-key"
export TF_VAR_ssh_source_cidr="203.0.113.1/32"
unset TF_DATA_DIR TF_WORKSPACE

run_case() {
  local name="$1" flag="$2" confirmation="$3" expected_status="$4"
  local fixture="$TEST_DIR/$name"
  mkdir "$fixture"
  cp "$SOURCE_DIR/deploy.sh" "$fixture/deploy.sh"
  printf '{"resources":[{"mode":"managed","name":"old-lab"}]}\n' > "$fixture/terraform.tfstate"
  cp "$fixture/terraform.tfstate" "$fixture/terraform.tfstate.backup"
  export TEST_CALLS="$fixture/calls" TEST_MODE="$name"
  export TEST_LOOKUPS="$fixture/lookups"
  : > "$TEST_CALLS"
  : > "$TEST_LOOKUPS"
  export TEST_WORKSPACE="default"
  export TF_VAR_ssh_source_cidr="203.0.113.1/32"
  if [[ "$name" == "source-from-file" ]]; then
    unset TF_VAR_ssh_source_cidr
    printf 'ssh_source_cidr = "203.0.113.1/32"\n' > "$fixture/terraform.tfvars"
  elif [[ "$name" == "detected-source" || "$name" == "detected-destroy-source" ||
    "$name" == "lookup-failure" || "$name" == "invalid-detected-source" || "$name" == "invalid-ip-format" ]]; then
    unset TF_VAR_ssh_source_cidr
  fi
  if [[ "$name" == "remote-backend" ]]; then
    mkdir "$fixture/.terraform"
    printf '{"backend":{"type":"azurerm","config":{}}}\n' > "$fixture/.terraform/terraform.tfstate"
  elif [[ "$name" == "custom-path" ]]; then
    mkdir "$fixture/.terraform"
    printf '{"backend":{"type":"local","config":{"path":"other.tfstate"}}}\n' > "$fixture/.terraform/terraform.tfstate"
  elif [[ "$name" == "other-workspace" ]]; then
    export TEST_WORKSPACE="other"
  fi

  local status=0
  { sleep 1; printf '1\nrg-test\n%s\napply\n' "$confirmation"; sleep 1; } |
    RESET_TERRAFORM_STATE="$flag" script -q "$fixture/terminal.log" bash "$fixture/deploy.sh" > "$fixture/output" 2>&1 || status=$?
  if [[ "$status" != "$expected_status" ]]; then
    cat "$fixture/output" >&2
    printf '%s: expected exit %s, got %s\n' "$name" "$expected_status" "$status" >&2
    exit 1
  fi

  case "$name" in
    success)
      printf 'plan:destroy\napply:destroy\nplan:deploy\napply:deploy\n' > "$fixture/expected"
      cmp "$fixture/expected" "$TEST_CALLS"
      grep -q 'new-lab' "$fixture/terraform.tfstate"
      local backups=("$fixture"/.state-backup.*)
      [[ "${#backups[@]}" == 1 ]]
      grep -q 'old-lab' "${backups[0]}/before-destroy.tfstate"
      grep -q 'old-lab' "${backups[0]}/before-destroy.tfstate.backup"
      [[ -f "${backups[0]}/after-destroy.tfstate" ]]
      [[ -f "${backups[0]}/after-destroy.tfstate.backup" ]]
      ;;
    default|source-from-file|detected-source)
      printf 'plan:deploy\n' > "$fixture/expected"
      cmp "$fixture/expected" "$TEST_CALLS"
      ;;
    cancelled|detected-destroy-source)
      printf 'plan:destroy\n' > "$fixture/expected"
      cmp "$fixture/expected" "$TEST_CALLS"
      ;;
    destroy-failure|managed-remains)
      printf 'plan:destroy\napply:destroy\n' > "$fixture/expected"
      cmp "$fixture/expected" "$TEST_CALLS"
      ;;
    *) [[ ! -s "$TEST_CALLS" ]] ;;
  esac
  case "$name" in
    source-from-file|detected-source|detected-destroy-source)
      grep -q 'Default SSH source: 203.0.113.2/32' "$fixture/output"
      [[ "$(cat "$TEST_LOOKUPS")" == "lookup" ]]
      ;;
    lookup-failure)
      grep -q 'Could not detect the SSH source IP' "$fixture/output"
      [[ "$(cat "$TEST_LOOKUPS")" == "lookup" ]]
      ;;
    invalid-detected-source|invalid-ip-format)
      grep -q 'IP detection returned an invalid IPv4 address' "$fixture/output"
      [[ "$(cat "$TEST_LOOKUPS")" == "lookup" ]]
      ;;
    *) [[ ! -s "$TEST_LOOKUPS" ]] ;;
  esac
  ! grep -q 'Trusted SSH source IPv4 CIDR' "$fixture/output"
  if [[ "$name" != "success" ]]; then
    grep -q 'old-lab' "$fixture/terraform.tfstate"
    cmp "$fixture/terraform.tfstate" "$fixture/terraform.tfstate.backup"
    if [[ "$name" != "destroy-failure" && "$name" != "managed-remains" ]]; then
      ! compgen -G "$fixture/.state-backup.*" >/dev/null
    fi
  fi
  ! compgen -G "$fixture/.deploy-plan.*" >/dev/null
  printf 'PASS: %s\n' "$name"
}

run_case default false cancel 0
run_case cancelled true cancel 0
run_case success true destroy-and-redeploy 0
run_case destroy-failure true destroy-and-redeploy 1
run_case managed-remains true destroy-and-redeploy 1
run_case remote-backend true cancel 1
run_case custom-path true cancel 1
run_case other-workspace true cancel 1
run_case invalid-value yes cancel 1
run_case source-from-file false cancel 0
run_case detected-source false cancel 0
run_case detected-destroy-source true cancel 0
run_case lookup-failure false cancel 1
run_case invalid-detected-source false cancel 1
run_case invalid-ip-format false cancel 1
