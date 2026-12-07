#!/usr/bin/env bash
# =============================================================================
# STEP 1 - ONE-TIME BOOTSTRAP (run manually, once per subscription)
#
# Creates the things Terraform itself cannot create for itself:
#   1. Resource group + Storage Account + container for Terraform remote state
#   2. Entra ID App Registration + Service Principal for GitHub Actions
#   3. OIDC federated credentials (no client secret is ever created)
#   4. RBAC role assignments for the pipeline identity
#
# Run from Git Bash, WSL, macOS/Linux or Azure Cloud Shell:
#   az login
#   az account set --subscription "<subscription-id>"
#   GITHUB_ORG=myorg GITHUB_REPO=myrepo ./bootstrap.sh
# =============================================================================
set -euo pipefail

# ---------- Inputs (override via environment variables) ----------------------
GITHUB_ORG="${GITHUB_ORG:?Set GITHUB_ORG (GitHub user or organization name)}"
GITHUB_REPO="${GITHUB_REPO:?Set GITHUB_REPO (repository name)}"
GITHUB_BRANCH="${GITHUB_BRANCH:-main}"
GITHUB_ENVIRONMENT="${GITHUB_ENVIRONMENT:-dev}"   # must match the GitHub Environment used by the apply job

LOCATION="${LOCATION:-eastus}"
TFSTATE_RG="${TFSTATE_RG:-rg-tfstate-eus}"
TFSTATE_SA="${TFSTATE_SA:-sttfstate$(openssl rand -hex 4)}"   # globally unique, 3-24 lowercase alphanumerics
TFSTATE_CONTAINER="${TFSTATE_CONTAINER:-tfstate}"
APP_NAME="${APP_NAME:-gh-${GITHUB_REPO}-terraform}"

SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"

echo "==> Subscription : ${SUBSCRIPTION_ID}"
echo "==> Tenant       : ${TENANT_ID}"
echo "==> Repository   : ${GITHUB_ORG}/${GITHUB_REPO}"

# ---------- 1. Terraform remote state ----------------------------------------
echo "==> [1/4] Creating Terraform state storage"
az group create --name "$TFSTATE_RG" --location "$LOCATION" \
  --tags purpose=terraform-state managedBy=bootstrap -o none

if ! az storage account show --name "$TFSTATE_SA" --resource-group "$TFSTATE_RG" -o none 2>/dev/null; then
  az storage account create \
    --name "$TFSTATE_SA" \
    --resource-group "$TFSTATE_RG" \
    --location "$LOCATION" \
    --sku Standard_ZRS \
    --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --allow-blob-public-access false \
    --allow-shared-key-access false \
    --https-only true \
    -o none
fi

# Versioning + soft delete let you recover a corrupted or deleted state file
az storage account blob-service-properties update \
  --account-name "$TFSTATE_SA" --resource-group "$TFSTATE_RG" \
  --enable-versioning true \
  --enable-delete-retention true --delete-retention-days 30 \
  --enable-container-delete-retention true --container-delete-retention-days 30 \
  -o none

# Control-plane create: works even though shared-key access is disabled
az storage container-rm create \
  --storage-account "$TFSTATE_SA" --resource-group "$TFSTATE_RG" \
  --name "$TFSTATE_CONTAINER" -o none

SA_ID="$(az storage account show --name "$TFSTATE_SA" --resource-group "$TFSTATE_RG" --query id -o tsv)"

# ---------- 2. App registration + service principal --------------------------
echo "==> [2/4] Creating Entra ID app registration: ${APP_NAME}"
APP_ID="$(az ad app list --display-name "$APP_NAME" --query '[0].appId' -o tsv)"
if [[ -z "$APP_ID" ]]; then
  APP_ID="$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)"
fi
SP_OBJECT_ID="$(az ad sp list --filter "appId eq '${APP_ID}'" --query '[0].id' -o tsv)"
if [[ -z "$SP_OBJECT_ID" ]]; then
  SP_OBJECT_ID="$(az ad sp create --id "$APP_ID" --query id -o tsv)"
fi

# ---------- 3. OIDC federated credentials ------------------------------------
# The GitHub token "subject" differs per trigger, so one credential per case:
#   push / workflow_dispatch on main -> repo:ORG/REPO:ref:refs/heads/main
#   pull_request                     -> repo:ORG/REPO:pull_request
#   job with `environment: dev`      -> repo:ORG/REPO:environment:dev
echo "==> [3/4] Creating OIDC federated credentials"
create_fic() {
  local name="$1" subject="$2"
  if az ad app federated-credential list --id "$APP_ID" --query "[?name=='${name}'].name" -o tsv | grep -q .; then
    echo "    - ${name} already exists"
    return
  fi
  az ad app federated-credential create --id "$APP_ID" --parameters "{
    \"name\": \"${name}\",
    \"issuer\": \"https://token.actions.githubusercontent.com\",
    \"subject\": \"${subject}\",
    \"audiences\": [\"api://AzureADTokenExchange\"]
  }" -o none
  echo "    + ${name} -> ${subject}"
}
create_fic "gh-branch-${GITHUB_BRANCH}"   "repo:${GITHUB_ORG}/${GITHUB_REPO}:ref:refs/heads/${GITHUB_BRANCH}"
create_fic "gh-pull-request"              "repo:${GITHUB_ORG}/${GITHUB_REPO}:pull_request"
create_fic "gh-env-${GITHUB_ENVIRONMENT}" "repo:${GITHUB_ORG}/${GITHUB_REPO}:environment:${GITHUB_ENVIRONMENT}"

# ---------- 4. RBAC ----------------------------------------------------------
echo "==> [4/4] Assigning roles to the pipeline identity"
assign() {
  az role assignment create --assignee-object-id "$SP_OBJECT_ID" \
    --assignee-principal-type ServicePrincipal \
    --role "$1" --scope "$2" -o none
  echo "    + $1 @ $2"
}
# Create / manage resources
assign "Contributor" "/subscriptions/${SUBSCRIPTION_ID}"
# Terraform grants itself "Key Vault Secrets Officer" on the vault it creates.
# Hardening: add an ABAC condition limiting which roles it may assign.
assign "Role Based Access Control Administrator" "/subscriptions/${SUBSCRIPTION_ID}"
# Read/write the state blob with Entra ID auth (shared keys are disabled)
assign "Storage Blob Data Contributor" "$SA_ID"

cat <<EOF

=============================================================================
 Bootstrap complete. Add these to GitHub:
   Repo -> Settings -> Secrets and variables -> Actions

 Secrets:
   AZURE_CLIENT_ID        = ${APP_ID}
   AZURE_TENANT_ID        = ${TENANT_ID}
   AZURE_SUBSCRIPTION_ID  = ${SUBSCRIPTION_ID}

 Variables:
   TFSTATE_RG             = ${TFSTATE_RG}
   TFSTATE_SA             = ${TFSTATE_SA}
   TFSTATE_CONTAINER      = ${TFSTATE_CONTAINER}

 Then create GitHub Environment "${GITHUB_ENVIRONMENT}"
   (Settings -> Environments) and add Required reviewers for apply approval.
=============================================================================
EOF
