provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
  }
  subscription_id = var.subscription_id
}

# NOTA: providers Helm e Kubernetes dependem do AKS já existir.
# Por isso o terraform apply deve ser executado em DOIS estágios:
#
#   Estágio 1 (cria tudo exceto ArgoCD):
#     terraform apply -target=module.networking \
#                     -target=module.security   \
#                     -target=module.monitoring \
#                     -target=module.registry   \
#                     -target=module.aks        \
#                     -target=module.database   \
#                     -target=module.messaging
#
#   Estágio 2 (instala ArgoCD via Helm, agora que o AKS existe):
#     terraform apply
#
# try() garante que terraform plan não falhe antes do AKS existir.

provider "helm" {
  kubernetes {
    host                   = try(module.aks.kube_config.host, "")
    client_certificate     = try(base64decode(module.aks.kube_config.client_certificate), "")
    client_key             = try(base64decode(module.aks.kube_config.client_key), "")
    cluster_ca_certificate = try(base64decode(module.aks.kube_config.cluster_ca_certificate), "")
  }
}

provider "kubernetes" {
  host                   = try(module.aks.kube_config.host, "")
  client_certificate     = try(base64decode(module.aks.kube_config.client_certificate), "")
  client_key             = try(base64decode(module.aks.kube_config.client_key), "")
  cluster_ca_certificate = try(base64decode(module.aks.kube_config.cluster_ca_certificate), "")
}
