# ============================================================
# Módulo: Security
# Azure Key Vault + Managed Identities por namespace
# Segurança por Design — nenhum secret em variável de ambiente clara
# ============================================================

# --------------------------------------------------------
# Key Vault
# --------------------------------------------------------

resource "azurerm_key_vault" "main" {
  name                       = "kv-${var.prefix}"
  location                   = var.location
  resource_group_name        = var.resource_group_name
  tenant_id                  = var.tenant_id
  sku_name                   = "standard"
  soft_delete_retention_days = 7
  #tfsec:ignore:azure-keyvault-no-purge -- desabilitado para permitir re-criação sem espera em ambiente de curso
  purge_protection_enabled  = false
  enable_rbac_authorization = false

  network_acls {
    #tfsec:ignore:azure-keyvault-specify-network-acl -- restringir à VNet em deploy avançado com Private Endpoints
    default_action = "Allow"
    bypass         = "AzureServices"
  }

  tags = var.tags
}

# Acesso do executor Terraform (para popular secrets)
resource "azurerm_key_vault_access_policy" "terraform_admin" {
  key_vault_id = azurerm_key_vault.main.id
  tenant_id    = var.tenant_id
  object_id    = var.current_object_id

  secret_permissions = [
    "Get", "List", "Set", "Delete", "Recover", "Backup", "Restore", "Purge"
  ]
}

# Popula secrets passados pelo módulo raiz
resource "azurerm_key_vault_secret" "secrets" {
  for_each     = var.secrets
  name         = each.key
  value        = each.value
  key_vault_id = azurerm_key_vault.main.id
  depends_on   = [azurerm_key_vault_access_policy.terraform_admin]
}

# --------------------------------------------------------
# User Assigned Managed Identities — uma por namespace
# --------------------------------------------------------

locals {
  namespaces = ["auth", "flags", "targeting", "evaluation", "analytics"]
}

resource "azurerm_user_assigned_identity" "services" {
  for_each            = toset(local.namespaces)
  name                = "id-${var.prefix}-${each.key}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

# Cada identidade recebe permissão de leitura de secrets no Key Vault
resource "azurerm_key_vault_access_policy" "services" {
  for_each     = azurerm_user_assigned_identity.services
  key_vault_id = azurerm_key_vault.main.id
  tenant_id    = var.tenant_id
  object_id    = each.value.principal_id

  secret_permissions = ["Get", "List"]
}
