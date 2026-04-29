# ============================================================
# Módulo: Registry
# Azure Container Registry (ACR) — equivalente ao ECR da AWS
# Upgrade para Standard SKU (suporte a geo-replication e webhooks)
# ============================================================

resource "azurerm_container_registry" "main" {
  name                = replace("acr${var.prefix}", "-", "")
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "Standard" # Standard: geo-replication, webhooks; Basic não tem
  admin_enabled       = false      # Desabilitado — AKS usa Managed Identity (AcrPull)
  tags                = var.tags
}
