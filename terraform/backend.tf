# ============================================================
# Backend Remoto — Azure Storage Blob
# Equivalente ao S3 backend do AWS para state locking.
#
# PRÉ-REQUISITO (executar uma única vez antes do terraform init):
#   az group create --name rg-tfstate-togglemaster --location eastus
#   az storage account create \
#     --name satfstatetogglemaster \
#     --resource-group rg-tfstate-togglemaster \
#     --sku Standard_LRS \
#     --encryption-services blob
#   az storage container create \
#     --name tfstate \
#     --account-name satfstatetogglemaster
# ============================================================

terraform {
  required_version = ">= 1.7.0"

  backend "azurerm" {
    resource_group_name  = "rg-tfstate-togglemaster"
    storage_account_name = "satfstatetogglemaster"
    container_name       = "tfstate"
    key                  = "togglemaster-prod.tfstate"
    # use_azuread_auth = true  # habilitar para autenticação via Workload Identity no CI
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.100"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.13"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.30"
    }
  }
}
