locals {
  prefix = "${var.project_name}-${var.environment}"
  tags = {
    project     = var.project_name
    environment = var.environment
    managed_by  = "terraform"
    phase       = "3"
  }
}

# ============================================================
# Resource Group
# ============================================================

resource "azurerm_resource_group" "main" {
  name     = "rg-${local.prefix}"
  location = var.location
  tags     = local.tags
}

# ============================================================
# Data source: tenant e client ID correntes (para Key Vault)
# ============================================================

data "azurerm_client_config" "current" {}

# ============================================================
# Módulos — ordem de dependência:
#   networking → security, monitoring, registry
#   security + networking → aks
#   aks → database, messaging, gitops
# ============================================================

module "networking" {
  source              = "./modules/networking"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
}

module "security" {
  source              = "./modules/security"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
  tenant_id           = data.azurerm_client_config.current.tenant_id
  current_object_id   = data.azurerm_client_config.current.object_id

  # Secrets que serão armazenados no Key Vault
  secrets = {
    "postgres-admin-password"        = var.postgres_admin_password
    "master-key"                     = var.master_key
    "service-api-key"                = var.service_api_key
    # Os demais secrets (connection strings) são adicionados pelos módulos abaixo
  }
}

module "monitoring" {
  source              = "./modules/monitoring"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
  log_retention_days  = var.log_retention_days
}

module "registry" {
  source              = "./modules/registry"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
}

module "aks" {
  source              = "./modules/aks"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
  vm_size             = var.aks_vm_size
  min_count           = var.aks_min_count
  max_count           = var.aks_max_count
  aks_subnet_id       = module.networking.aks_subnet_id
  acr_id              = module.registry.acr_id
  log_analytics_workspace_id = module.monitoring.log_analytics_workspace_id
}

module "database" {
  source                  = "./modules/database"
  prefix                  = local.prefix
  location                = var.postgres_location
  resource_group_name     = azurerm_resource_group.main.name
  tags                    = local.tags
  admin_user              = var.postgres_admin_user
  admin_password          = var.postgres_admin_password
  sku                     = var.postgres_sku
  key_vault_id            = module.security.key_vault_id
}

module "messaging" {
  source              = "./modules/messaging"
  prefix              = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
  key_vault_id        = module.security.key_vault_id
  redis_sku           = var.redis_sku
  redis_capacity      = var.redis_capacity
}

module "gitops" {
  source           = "./modules/gitops"
  github_repo_url  = var.github_repo_url
  kube_config      = module.aks.kube_config

  depends_on = [module.aks]
}
