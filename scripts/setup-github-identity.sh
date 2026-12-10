#!/usr/bin/env bash
# Give ai-review-pr-gh's GitHub deploy identity (the ai-review-pr-gh-github app registration) the
# Azure roles its Terraform needs in one environment. Run it once per environment, as someone who
# can assign roles (Owner or User Access Administrator on the subscription). It is safe to re-run:
# existing assignments are left as they are.
#
# RUN IT AGAIN AFTER EVERY TEARDOWN of the resource group, whether it was deleted directly
# (portal, az group delete) or with ./scripts/tf.sh destroy. Deleting a resource group deletes the
# role assignments on it, and the identity can't grant itself new ones, so until this runs the
# next deploy fails with AuthorizationFailed (403). The script recreates the empty resource group
# if it's missing, imports it into the Terraform state if the state doesn't have it, and re-grants
# the roles. The next deploy then creates everything else.
#
#   ./scripts/setup-github-identity.sh              # dev
#   ENVIRONMENT=pre ./scripts/setup-github-identity.sh
#
# The identity signs in from GitHub Actions with a federated credential (no client secret). It
# can't grant these roles to itself, so they live here rather than in the Terraform. Everything
# this repo deploys is in its own resource group, so that is all it gets:
#
#   Subscription         EOB Resource Group Writer (custom, shared with the EOB repos): create the
#                        resource group
#   <env>-alp-uks-rg     Contributor: the VNet, subnet, NSG, storage account and container,
#                        private endpoint and DNS zone, Log Analytics and the diagnostic setting
#   State account        Reader, plus Storage Blob Data Contributor on the tfstates and tfplan
#                        containers (Entra ID auth; no account keys)
#
# Wait a few minutes after the first run before planning: storage role assignments take a while
# to apply, and until then the state can't be read (403 AuthorizationPermissionMismatch).
set -euo pipefail

ENVIRONMENT="$(echo "${ENVIRONMENT:-dev}" | tr '[:upper:]' '[:lower:]')"
case "$ENVIRONMENT" in
  dev) STATE_ENV="DEV" TF_ENV="dev" ;;
  pre) STATE_ENV="PREPROD" TF_ENV="PreProd" ;;
  prd) STATE_ENV="PRODUCTION" TF_ENV="Production" ;;
  *) echo "ENVIRONMENT must be dev, pre or prd, not $ENVIRONMENT" >&2; exit 1 ;;
esac
STATE_ENV_LOWER="$(echo "$STATE_ENV" | tr '[:upper:]' '[:lower:]')"
APP_NAME="${APP_NAME:-ai-review-pr-gh-github}"

SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
SUB="/subscriptions/$SUBSCRIPTION_ID"
RG_NAME="${ENVIRONMENT}-alp-uks-rg" # module.naming.convention["resource_group"]
RG="$SUB/resourceGroups/$RG_NAME"
STATE_ACCOUNT="$SUB/resourceGroups/TerraformState-${STATE_ENV}-UKS/providers/Microsoft.Storage/storageAccounts/tfstatest${STATE_ENV_LOWER}uks"

LOCATION="${LOCATION:-uksouth}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PRINCIPAL_ID="$(az ad sp list --display-name "$APP_NAME" --query "[0].id" --output tsv)"
if [ -z "$PRINCIPAL_ID" ]; then
  echo "No service principal named $APP_NAME. Create the app registration first (see README.md)." >&2
  exit 1
fi
echo "Environment: $ENVIRONMENT  Identity: $APP_NAME ($PRINCIPAL_ID)" >&2

# Custom role for creating resource groups, one per subscription and shared with the EOB repos.
# Created here too in case this runs first.
RG_WRITER_ROLE="EOB Resource Group Writer"
if [ -z "$(az role definition list --name "$RG_WRITER_ROLE" --scope "$SUB" --query "[0].id" --output tsv)" ]; then
  az role definition create --output none --role-definition "{
    \"Name\": \"$RG_WRITER_ROLE\",
    \"Description\": \"Create, read and update resource groups (not delete them or anything in them)\",
    \"Actions\": [\"Microsoft.Resources/subscriptions/resourceGroups/read\", \"Microsoft.Resources/subscriptions/resourceGroups/write\"],
    \"AssignableScopes\": [\"$SUB\"]
  }"
  echo "Created role: $RG_WRITER_ROLE" >&2
fi

assign() { # role, scope
  local role="$1" scope="$2" where="${2#"$SUB"}"
  where="${where:-the subscription}"
  if [ -n "$(az role assignment list --assignee "$PRINCIPAL_ID" --role "$role" --scope "$scope" --query "[0].id" --output tsv 2>/dev/null)" ]; then
    echo "exists  $role on $where" >&2
  else
    # A new principal or role definition can take a minute to replicate; retry until Azure accepts it
    for _ in 1 2 3 4 5 6; do
      if az role assignment create --assignee-object-id "$PRINCIPAL_ID" --assignee-principal-type ServicePrincipal \
           --role "$role" --scope "$scope" --output none 2>/dev/null; then
        echo "added   $role on $where" >&2
        return
      fi
      sleep 10
    done
    echo "FAILED  $role on $where" >&2
    exit 1
  fi
}

# The resource group must exist to hold role assignments. Terraform owns it (network.tf).
if [ "$(az group exists --name "$RG_NAME")" != "true" ]; then
  az group create --name "$RG_NAME" --location "$LOCATION" --output none
  echo "created resource group $RG_NAME (empty; the next deploy fills it)" >&2
fi

# If the state doesn't have the resource group (first deploy, or after tf.sh destroy), the deploy
# would try to create it and fail with "already exists". Import it. After a direct delete the
# state still has it with the same ID, and Terraform just finds it again.
# tf.sh doesn't switch backends by itself, so init first: otherwise this would read (and import
# into) whichever environment's state was initialised last.
ENVIRONMENT="$TF_ENV" "$REPO_ROOT/scripts/tf.sh" init >/dev/null
STATE_RESOURCES="$(ENVIRONMENT="$TF_ENV" "$REPO_ROOT/scripts/tf.sh" state list)" # Stops here if the state can't be read
if ! grep -qx "azurerm_resource_group.rg" <<< "$STATE_RESOURCES"; then
  ENVIRONMENT="$TF_ENV" "$REPO_ROOT/scripts/tf.sh" import -input=false azurerm_resource_group.rg "$RG" >&2
  echo "imported $RG_NAME into the Terraform state" >&2
fi

assign "$RG_WRITER_ROLE" "$SUB"
assign "Contributor" "$RG"
assign "Reader" "$STATE_ACCOUNT"
assign "Storage Blob Data Contributor" "$STATE_ACCOUNT/blobServices/default/containers/tfstates"
assign "Storage Blob Data Contributor" "$STATE_ACCOUNT/blobServices/default/containers/tfplan"
