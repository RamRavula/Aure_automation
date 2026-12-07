# Azure SQL (East US) with Terraform and GitHub Actions

Deploys **2 Azure SQL logical servers** (`sql01` and `sql02`), each with a database, in **East US**. Every dependency is created from scratch. The pipeline signs in to Azure with GitHub OIDC, so no client secrets are stored anywhere.

## Architecture

```
GitHub Actions ──OIDC──► Entra ID app (federated credential, no secret)
      │
      ▼
Terraform remote state: rg-tfstate-eus / sttfstateXXXX / tfstate   (versioned, soft-delete, AAD auth only)
      │
      ▼
rg-sqldemo-dev-eus  (East US)
├── vnet-sqldemo-dev-eus (10.20.0.0/16)
│   └── snet-private-endpoints (10.20.1.0/24) + NSG (1433 from VNet only)
├── privatelink.database.windows.net (Private DNS zone, linked to VNet)
├── kv-sqldemo-dev-xxxxx            Key Vault (RBAC) - generated SQL admin passwords
├── log-sqldemo-dev-xxxxx           Log Analytics - SQL audit + diagnostics
├── sql-sqldemo-sql01-dev-xxxxx     SQL server (public access OFF, TLS 1.2, Defender alerts, auditing)
│   ├── appdb (S0)
│   └── pe-… private endpoint ─► private DNS A record
└── sql-sqldemo-sql02-dev-xxxxx     SQL server (same hardening)
    ├── reportdb (S0)
    └── pe-… private endpoint ─► private DNS A record
```

## Repository layout

```
.github/workflows/terraform-azure-sql.yml   CI/CD pipeline
Azure_GitHub_Actions/
├── bootstrap/bootstrap.sh                  Step 1: one-time state + identity setup
└── terraform/
    ├── versions.tf      Terraform/provider versions, azurerm backend
    ├── variables.tf     Inputs with validation
    ├── main.tf          Resource group, naming, Log Analytics
    ├── network.tf       VNet, subnet, NSG, Private DNS zone
    ├── keyvault.tf      Key Vault, RBAC, generated passwords
    ├── sql.tf           SQL servers, databases, private endpoints, auditing, Defender
    ├── outputs.tf
    └── env/dev.tfvars   Environment values (2 servers defined here)
```

---

## Step-by-step

### Step 0: Prerequisites
- An Azure subscription where you are **Owner**. The bootstrap script creates role assignments, which needs Owner.
- Permission to create Entra ID app registrations.
- Azure CLI 2.60 or later, and a GitHub repository for this code.

### Step 1: Bootstrap (one time)
From Git Bash, WSL or Azure Cloud Shell:

```bash
az login
az account set --subscription "<subscription-id>"
cd Azure_GitHub_Actions/bootstrap
GITHUB_ORG=<your-github-user-or-org> GITHUB_REPO=<your-repo> bash bootstrap.sh
```

The script creates:

| # | Resource | Why |
|---|----------|-----|
| 1 | `rg-tfstate-eus` + storage account + `tfstate` container | Remote state, so CI runs share one state file and it is locked during runs |
| 2 | Entra app registration + service principal | The identity the pipeline runs as |
| 3 | 3 federated credentials (`main` branch, `pull_request`, `environment:dev`) | OIDC sign-in with no secret |
| 4 | Contributor, RBAC Administrator, Storage Blob Data Contributor | Deploy resources, grant Key Vault access, read and write state |

### Step 2: Configure GitHub
At the end, the script prints the values to copy into **Settings → Secrets and variables → Actions**:

- **Secrets:** `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`
- **Variables:** `TFSTATE_RG`, `TFSTATE_SA`, `TFSTATE_CONTAINER`

Then go to **Settings → Environments → New environment → `dev`** and add **Required reviewers**. Every apply will then wait for an approval.

### Step 3: Customize
Edit `terraform/env/dev.tfvars` to set the project name, address ranges, SKUs, and the optional Entra admin group. To add a third server or another database, add an entry to `sql_servers`. You don't need to change any code.

### Step 4: Push and the pipeline runs

| Trigger | What happens |
|---------|--------------|
| Pull request to `main` | fmt → validate → plan, then the plan is posted as a PR comment |
| Merge or push to `main` | validate → plan → **approval** → apply (the saved plan) |
| Actions → Run workflow → `plan` / `apply` / `destroy` | Runs on demand. `destroy` plans the teardown and waits for approval. |

### Step 5: Verify
```bash
az sql server list -g rg-sqldemo-dev-eus -o table
az sql db list -g rg-sqldemo-dev-eus -s <server-name> -o table
az network private-endpoint list -g rg-sqldemo-dev-eus -o table
az keyvault secret show --vault-name <kv-name> -n sql01-admin-password --query value -o tsv
```
Public access is disabled, so you can only connect from inside the VNet. Use a jump VM, Azure Bastion, a VPN or ExpressRoute, or peer this VNet to your hub. Connect with `<server>.database.windows.net`; private DNS resolves it to the private IP.

---

## Running locally (optional)
```bash
cd Azure_GitHub_Actions/terraform
az login
export ARM_SUBSCRIPTION_ID=<sub-id>
terraform init -backend-config="resource_group_name=rg-tfstate-eus" \
  -backend-config="storage_account_name=<sa>" -backend-config="container_name=tfstate" \
  -backend-config="key=azure-sql-dev.tfstate" -backend-config="use_oidc=false"
terraform plan -var-file=env/dev.tfvars
```
Your user needs **Storage Blob Data Contributor** on the state storage account.

## Production hardening checklist
- [ ] Set `entra_admin` to an Entra group, then switch to `azuread_authentication_only = true`.
- [ ] Use a `prod.tfvars` with a separate state key, GitHub Environment and federated credential.
- [ ] Set `prevent_destroy = true` on databases, and turn on zone redundancy and longer backup retention.
- [ ] Peer the VNet to the hub, and move the Private DNS zone to the hub if one exists.
- [ ] Give Key Vault a private endpoint with `default_action = "Deny"`, which requires self-hosted runners in the VNet.
- [ ] Add an ABAC condition to the pipeline's RBAC Administrator role so it can assign only `Key Vault Secrets Officer`.
- [ ] Add `tflint` and `checkov` steps.

> `terraform/.terraform.lock.hcl` is committed with checksums for Linux, Windows and macOS (azurerm 4.81.0). It keeps local runs and CI on the same provider versions.
