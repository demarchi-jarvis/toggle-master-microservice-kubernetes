# ============================================================
# Módulo: AKS
# Cluster com Workload Identity + OIDC + Key Vault CSI Driver
# Equivalente ao EKS da AWS
# ============================================================

resource "azurerm_kubernetes_cluster" "main" {
  name                = "aks-${var.prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  dns_prefix          = replace(var.prefix, "-", "")
  tags                = var.tags

  default_node_pool {
    name                = "default"
    vm_size             = var.vm_size
    enable_auto_scaling = true
    min_count           = var.min_count
    max_count           = var.max_count
    vnet_subnet_id      = var.aks_subnet_id

    node_labels = {
      "environment" = "production"
      "managed-by"  = "terraform"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin = "azure"
    network_policy = "calico" # Para NetworkPolicies entre pods
  }

  # ---- Fase 3: Workload Identity (passwordless para Key Vault) ----
  workload_identity_enabled = true
  oidc_issuer_enabled       = true

  # ---- Fase 3: Key Vault CSI Secret Store Driver ----
  key_vault_secrets_provider {
    secret_rotation_enabled  = true
    secret_rotation_interval = "2m"
  }

  # ---- Fase 3: Application Insights via OMS Agent ----
  oms_agent {
    log_analytics_workspace_id = var.log_analytics_workspace_id
  }

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }
}

# AKS puxa imagens do ACR via Managed Identity (sem admin credentials)
resource "azurerm_role_assignment" "aks_acr_pull" {
  principal_id                     = azurerm_kubernetes_cluster.main.kubelet_identity[0].object_id
  role_definition_name             = "AcrPull"
  scope                            = var.acr_id
  skip_service_principal_aad_check = true
}
