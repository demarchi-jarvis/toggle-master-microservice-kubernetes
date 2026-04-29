# Guia de Implantação — ToggleMaster Fase 3
## Automação e Segurança na Cloud (FIAP Tech Challenge)

**Autores:** Antonio Eduardo Silveira Demarchi · Leonardo Alves Freitas  
**Curso:** DevOps e Arquitetura Cloud  
**Repositório:** https://github.com/freitasleoalves/fiap-tech-challenge-2-v1

---

## Índice

1. [Pré-requisitos](#1-pré-requisitos)
2. [Visão Geral da Arquitetura Fase 3](#2-visão-geral-da-arquitetura-fase-3)
3. [Fase 0 — Configuração Inicial (Uma Única Vez)](#3-fase-0--configuração-inicial-uma-única-vez)
4. [Fase 1 — Backend Remoto do Terraform (tfstate)](#4-fase-1--backend-remoto-do-terraform-tfstate)
5. [Fase 2 — Provisionamento da Infraestrutura (Terraform)](#5-fase-2--provisionamento-da-infraestrutura-terraform)
6. [Fase 3 — Pós-Provisionamento: Atualizar Placeholders](#6-fase-3--pós-provisionamento-atualizar-placeholders)
7. [Fase 4 — Configurar GitHub Actions Secrets](#7-fase-4--configurar-github-actions-secrets)
8. [Fase 5 — Configurar kubectl e Base do Cluster](#8-fase-5--configurar-kubectl-e-base-do-cluster)
9. [Fase 6 — Aplicar Manifestos Kubernetes de Segurança](#9-fase-6--aplicar-manifestos-kubernetes-de-segurança)
10. [Fase 7 — Primeiro Deploy: Build + Push + ArgoCD](#10-fase-7--primeiro-deploy-build--push--argocd)
11. [Fase 8 — Inicialização dos Bancos de Dados](#11-fase-8--inicialização-dos-bancos-de-dados)
12. [Fase 9 — Validação End-to-End](#12-fase-9--validação-end-to-end)
13. [Ambiente Local (Docker Compose)](#13-ambiente-local-docker-compose)
14. [Checklist FIAP Fase 3](#14-checklist-fiap-fase-3)
15. [Troubleshooting](#15-troubleshooting)
16. [Estimativa de Custos](#16-estimativa-de-custos)

---

## 1. Pré-requisitos

### Ferramentas obrigatórias

| Ferramenta | Versão mínima | Instalação |
|---|---|---|
| **Terraform** | 1.7.0+ | https://developer.hashicorp.com/terraform/install |
| **Azure CLI** | 2.50+ | `brew install azure-cli` / https://aka.ms/installazurecliwindows |
| **kubectl** | 1.28+ | `brew install kubectl` / https://kubernetes.io/docs/tasks/tools/ |
| **Docker Desktop** | 24.x | https://www.docker.com/products/docker-desktop/ |
| **Git** | qualquer | https://git-scm.com/downloads |
| **k6** | 0.50+ | `brew install k6` / https://k6.io/docs/get-started/installation/ |

### Contas necessárias

- **Conta Azure** com Subscription ativa (Owner ou Contributor no nível da subscription)
- **Conta GitHub** com acesso ao repositório

### Verificar instalação

```bash
terraform version      # >= 1.7.0
az version             # >= 2.50
kubectl version --client
docker version
```

---

## 2. Visão Geral da Arquitetura Fase 3

```
┌─────────────────────────────────────────────────────────────┐
│                   GitHub Actions CI/CD                       │
│  PR: lint → SAST (gosec/bandit) → SCA (trivy) → BLOCK       │
│  Push main: docker build → trivy image → push ACR → gitops  │
│  Terraform: fmt → validate → tfsec → plan → apply           │
└──────────────────────────┬──────────────────────────────────┘
                           │ atualiza gitops/manifests/ (tag SHA)
                           ▼
┌─────────────────────────────────────────────────────────────┐
│              ArgoCD (namespace: argocd)                      │
│  Monitor: gitops/manifests/ a cada 3 minutos                 │
│  Auto-sync: prune=true, selfHeal=true                        │
└──────────────────────────┬──────────────────────────────────┘
                           │ kubectl apply
                           ▼
┌─────────────────────────────────────────────────────────────┐
│                    AKS (5 namespaces)                        │
│  Workload Identity → Key Vault CSI Driver                    │
│  NetworkPolicies (Calico) — Menor Privilégio                 │
│  HPA: evaluation + analytics (min=2, max=10, CPU 70%)        │
└──────────────────────────┬──────────────────────────────────┘
                           │
       ┌───────────────────┼──────────────────────┐
       ▼                   ▼                      ▼
Azure Key Vault    3x PostgreSQL Flexible   Service Bus Standard
(todos secrets)   + Redis SSL              + Cosmos DB Table API
```

### Mapeamento AWS → Azure (requisitos FIAP)

| Requisito FIAP (AWS) | ToggleMaster (Azure) |
|---|---|
| VPC + Subnets + Internet Gateway | VNet + Subnets + NSGs |
| EKS | AKS (Workload Identity + OIDC) |
| 3x RDS PostgreSQL | 3x Azure PostgreSQL Flexible Server |
| ElastiCache Redis | Azure Cache for Redis (SSL) |
| DynamoDB (analytics) | Cosmos DB Table API |
| SQS | Azure Service Bus Standard |
| ECR (5 repositórios) | Azure Container Registry Standard |
| S3 backend + DynamoDB lock | Azure Storage Blob backend |
| IAM Roles (passwordless) | Managed Identities (User Assigned) |
| AWS Secrets Manager | Azure Key Vault |
| CloudWatch/X-Ray | Application Insights + Log Analytics |

---

## 3. Fase 0 — Configuração Inicial (Uma Única Vez)

### 3.1 Login na Azure

```bash
az login
az account list --output table
az account set --subscription "<SEU_SUBSCRIPTION_ID>"

# Confirmar subscription ativa
az account show --query "{Name:name, ID:id, State:state}"
```

### 3.2 Registrar Resource Providers necessários

```bash
az provider register --namespace Microsoft.ContainerService   # AKS
az provider register --namespace Microsoft.DBforPostgreSQL    # PostgreSQL Flexible
az provider register --namespace Microsoft.Cache              # Redis
az provider register --namespace Microsoft.ServiceBus         # Service Bus
az provider register --namespace Microsoft.DocumentDB         # Cosmos DB
az provider register --namespace Microsoft.ContainerRegistry  # ACR
az provider register --namespace Microsoft.KeyVault           # Key Vault
az provider register --namespace Microsoft.OperationalInsights # Log Analytics
az provider register --namespace Microsoft.Insights           # Application Insights

# Verificar (aguardar "Registered" em todos)
az provider list --query "[?registrationState=='Registered'].namespace" --output table
```

### 3.3 Criar Service Principal para GitHub Actions

O Service Principal é usado pelo GitHub Actions para fazer login na Azure e executar os pipelines CI/CD e Terraform.

```bash
SUBSCRIPTION_ID=$(az account show --query id -o tsv)

az ad sp create-for-rbac \
  --name "sp-github-togglemaster" \
  --role contributor \
  --scopes /subscriptions/${SUBSCRIPTION_ID} \
  --sdk-auth
```

**Saída esperada (copie e salve como secret `AZURE_CREDENTIALS` no GitHub):**
```json
{
  "clientId": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "clientSecret": "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
  "subscriptionId": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "tenantId": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "activeDirectoryEndpointUrl": "https://login.microsoftonline.com",
  "resourceManagerEndpointUrl": "https://management.azure.com/",
  "activeDirectoryGraphResourceId": "https://graph.windows.net/",
  "sqlManagementEndpointUrl": "https://management.core.windows.net:8443/",
  "galleryEndpointUrl": "https://gallery.azure.com/",
  "managementEndpointUrl": "https://management.core.windows.net/"
}
```

> **IMPORTANTE:** Guarde este JSON completo. Ele será usado como secret `AZURE_CREDENTIALS` no GitHub Actions.

### 3.4 Extrair credenciais do Service Principal

```bash
# Guardar em variáveis para uso nos próximos passos
SP_JSON=$(az ad sp list --display-name "sp-github-togglemaster" --query "[0]" -o json)
CLIENT_ID=$(echo $SP_JSON | jq -r '.appId')
TENANT_ID=$(az account show --query tenantId -o tsv)

echo "CLIENT_ID:       $CLIENT_ID"
echo "TENANT_ID:       $TENANT_ID"
echo "SUBSCRIPTION_ID: $SUBSCRIPTION_ID"
```

---

## 4. Fase 1 — Backend Remoto do Terraform (tfstate)

O `terraform.tfstate` não pode ficar local. Usamos Azure Storage Blob como backend remoto (equivalente ao S3 + DynamoDB lock da AWS).

### 4.1 Criar Storage Account para o estado

```bash
# Resource Group exclusivo para o estado do Terraform
az group create \
  --name rg-tfstate-togglemaster \
  --location eastus

# Storage Account (nome deve ser globalmente único, sem hífens, 3-24 chars)
az storage account create \
  --name satfstatetogglemaster \
  --resource-group rg-tfstate-togglemaster \
  --sku Standard_LRS \
  --encryption-services blob \
  --allow-blob-public-access false

# Container para o tfstate
az storage container create \
  --name tfstate \
  --account-name satfstatetogglemaster

# Verificar
az storage container list \
  --account-name satfstatetogglemaster \
  --output table
```

### 4.2 Verificar backend.tf

O arquivo `terraform/backend.tf` já está configurado:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-tfstate-togglemaster"
    storage_account_name = "satfstatetogglemaster"
    container_name       = "tfstate"
    key                  = "togglemaster-prod.tfstate"
  }
}
```

> **Nota:** Se preferir um nome diferente para o Storage Account, atualize `storage_account_name` em `terraform/backend.tf` para corresponder ao nome criado.

---

## 5. Fase 2 — Provisionamento da Infraestrutura (Terraform)

### 5.1 Definir variáveis sensíveis

Crie o arquivo `terraform/terraform.tfvars` (nunca commitado — já está no `.gitignore`):

```bash
cat > terraform/terraform.tfvars << 'EOF'
subscription_id         = "<SEU_SUBSCRIPTION_ID>"
postgres_admin_password = "<SENHA_FORTE_MINIMO_8_CHARS>"
master_key              = "<MASTER_KEY_SEGURA>"
service_api_key         = "tm_key_service_internal_dev"
github_repo_url         = "https://github.com/freitasleoalves/fiap-tech-challenge-2-v1"
EOF
```

**Requisitos de senha do PostgreSQL:**
- Mínimo 8 caracteres
- Deve conter letras maiúsculas, minúsculas, números e um símbolo especial

### 5.2 Inicializar o Terraform

```bash
cd terraform

# Inicializa o backend remoto e baixa os providers
terraform init

# Saída esperada:
# Terraform has been successfully initialized!
# Backend "azurerm" initialized.
```

### 5.3 Validar formatação e configuração

```bash
# Formatar todos os arquivos
terraform fmt -recursive

# Validar sintaxe
terraform validate
# Output: Success! The configuration is valid.
```

### 5.4 Revisar o plano de execução

```bash
terraform plan -out=tfplan

# O plan deve mostrar ~40-50 recursos a criar
# Revise os recursos principais:
# + azurerm_resource_group.main
# + module.networking.azurerm_virtual_network.main
# + module.security.azurerm_key_vault.main
# + module.aks.azurerm_kubernetes_cluster.main
# + module.database.azurerm_postgresql_flexible_server.instances["auth"]
# + module.database.azurerm_postgresql_flexible_server.instances["flags"]
# + module.database.azurerm_postgresql_flexible_server.instances["targeting"]
# + module.messaging.azurerm_redis_cache.main
# + module.messaging.azurerm_servicebus_namespace.main
# + module.messaging.azurerm_cosmosdb_account.main
# + module.registry.azurerm_container_registry.main
# + module.monitoring.azurerm_log_analytics_workspace.main
# + module.gitops.helm_release.argocd
```

### 5.5 Aplicar a infraestrutura

> **Tempo estimado:** 25-40 minutos (AKS ~15min, PostgreSQL ~10min, Cosmos DB ~5min)

```bash
terraform apply tfplan
```

Ou diretamente com variáveis (sem tfvars):
```bash
terraform apply \
  -var="subscription_id=$(az account show --query id -o tsv)" \
  -var="postgres_admin_password=<SENHA>" \
  -var="master_key=<MASTER_KEY>" \
  -var="service_api_key=tm_key_service_internal_dev" \
  -var="github_repo_url=https://github.com/freitasleoalves/fiap-tech-challenge-2-v1"
```

### 5.6 Salvar outputs do Terraform

```bash
# Exibir todos os outputs (incluindo sensitive)
terraform output -json > /tmp/tf_outputs.json

# Extrair valores individuais
KEY_VAULT_NAME=$(terraform output -raw key_vault_uri | cut -d'/' -f3 | cut -d'.' -f1)
ACR_LOGIN_SERVER=$(terraform output -raw acr_login_server)
CLUSTER_NAME=$(terraform output -raw aks_kube_config_command | awk '{print $NF}')

echo "Key Vault:  $KEY_VAULT_NAME"
echo "ACR:        $ACR_LOGIN_SERVER"
echo "AKS:        $CLUSTER_NAME"

# Connection strings (sensitive)
terraform output -raw postgres_auth_connection_string
terraform output -raw postgres_flags_connection_string
terraform output -raw postgres_targeting_connection_string
terraform output -raw redis_connection_string
terraform output -raw servicebus_connection_string
terraform output -raw cosmosdb_connection_string
terraform output -raw application_insights_connection_string
```

### 5.7 Verificar recursos criados no portal Azure

```bash
# Resource Group principal
az group show --name rg-togglemaster-prod

# Todos os recursos do projeto
az resource list \
  --resource-group rg-togglemaster-prod \
  --output table
```

---

## 6. Fase 3 — Pós-Provisionamento: Atualizar Placeholders

Os manifestos Kubernetes têm placeholders (`REPLACE_WITH_*`) que precisam ser preenchidos com os valores reais do Terraform.

### 6.1 Obter valores necessários

```bash
cd terraform

# Tenant ID
TENANT_ID=$(az account show --query tenantId -o tsv)

# Key Vault Name (extraído da URI)
KV_URI=$(terraform output -raw key_vault_uri)
KV_NAME=$(echo $KV_URI | sed 's|https://||' | cut -d'.' -f1)

# Client IDs das Managed Identities (uma por namespace)
MI_AUTH=$(terraform output -json | jq -r '.["module.security.identity_client_ids"].value.auth // empty' 2>/dev/null || \
  az identity show --name "id-togglemaster-prod-auth" \
    --resource-group rg-togglemaster-prod \
    --query clientId -o tsv)

MI_FLAGS=$(az identity show --name "id-togglemaster-prod-flags" \
  --resource-group rg-togglemaster-prod \
  --query clientId -o tsv)

MI_TARGETING=$(az identity show --name "id-togglemaster-prod-targeting" \
  --resource-group rg-togglemaster-prod \
  --query clientId -o tsv)

MI_EVALUATION=$(az identity show --name "id-togglemaster-prod-evaluation" \
  --resource-group rg-togglemaster-prod \
  --query clientId -o tsv)

MI_ANALYTICS=$(az identity show --name "id-togglemaster-prod-analytics" \
  --resource-group rg-togglemaster-prod \
  --query clientId -o tsv)

echo "=== Valores para os placeholders ==="
echo "TENANT_ID:         $TENANT_ID"
echo "KV_NAME:           $KV_NAME"
echo "MI_AUTH:           $MI_AUTH"
echo "MI_FLAGS:          $MI_FLAGS"
echo "MI_TARGETING:      $MI_TARGETING"
echo "MI_EVALUATION:     $MI_EVALUATION"
echo "MI_ANALYTICS:      $MI_ANALYTICS"
```

### 6.2 Substituir placeholders automaticamente

Execute este script a partir da raiz do projeto:

```bash
cd /caminho/para/toggle-master-microservice-kubernetes

# Substituir em todos os SecretProviderClass
for SVC in auth flag targeting evaluation analytics; do
  # Determinar namespace e arquivo
  case $SVC in
    auth)       NS="auth"; MI=$MI_AUTH ;;
    flag)       NS="flags"; MI=$MI_FLAGS ;;
    targeting)  NS="targeting"; MI=$MI_TARGETING ;;
    evaluation) NS="evaluation"; MI=$MI_EVALUATION ;;
    analytics)  NS="analytics"; MI=$MI_ANALYTICS ;;
  esac

  FILE="k8s/${SVC}-service/secret-provider-class.yaml"

  sed -i "s|REPLACE_WITH_${SVC^^}_IDENTITY_CLIENT_ID|${MI}|g" "$FILE"
  sed -i "s|clientID: \"REPLACE_WITH_.*_IDENTITY_CLIENT_ID\"|clientID: \"${MI}\"|g" "$FILE"
  sed -i "s|REPLACE_WITH_KEY_VAULT_NAME|${KV_NAME}|g" "$FILE"
  sed -i "s|REPLACE_WITH_TENANT_ID|${TENANT_ID}|g" "$FILE"

  echo "✓ Atualizado: $FILE"
done

# Substituir nos manifestos GitOps
for SVC in auth flag targeting evaluation analytics; do
  case $SVC in
    auth)       MI=$MI_AUTH ;;
    flag)       MI=$MI_FLAGS ;;
    targeting)  MI=$MI_TARGETING ;;
    evaluation) MI=$MI_EVALUATION ;;
    analytics)  MI=$MI_ANALYTICS ;;
  esac

  FILE="gitops/manifests/${SVC}-service/deployment.yaml"
  sed -i "s|REPLACE_WITH_MANAGED_IDENTITY_CLIENT_ID|${MI}|g" "$FILE"
  echo "✓ Atualizado GitOps: $FILE"
done

# Substituir Application Insights Connection String nos manifestos GitOps
APPINSIGHTS_CONN=$(cd terraform && terraform output -raw application_insights_connection_string)

for FILE in gitops/manifests/*/deployment.yaml; do
  # Apenas se o arquivo referenciar AppInsights
  grep -q "appinsights-connection-string" "$FILE" && echo "Nota: $FILE usa AppInsights via K8s Secret (ok)"
done

echo ""
echo "=== Verificar substituições ==="
grep -r "REPLACE_WITH" k8s/ gitops/ && echo "ATENÇÃO: ainda existem placeholders!" || echo "✓ Todos os placeholders substituídos"
```

### 6.3 Criar Secret de monitoramento (Application Insights)

O Application Insights connection string é fornecido como K8s Secret em cada namespace:

```bash
# Configurar kubectl (ver Fase 5 se ainda não fez)
$(cd terraform && terraform output -raw aks_kube_config_command)

APPINSIGHTS_CONN=$(cd terraform && terraform output -raw application_insights_connection_string)

# Criar Secret em cada namespace (após criar os namespaces na Fase 5)
for NS in togglemaster-auth togglemaster-flags togglemaster-targeting togglemaster-evaluation togglemaster-analytics; do
  kubectl create secret generic monitoring-secrets \
    --namespace=$NS \
    --from-literal=appinsights-connection-string="$APPINSIGHTS_CONN" \
    --dry-run=client -o yaml | kubectl apply -f -
done
```

---

## 7. Fase 4 — Configurar GitHub Actions Secrets

No repositório GitHub, acesse **Settings → Secrets and variables → Actions** e crie:

### Secrets obrigatórios

```bash
# Execute na raiz do repositório para gerar os valores corretos
cd terraform

echo ""
echo "=== Copie cada valor abaixo para o GitHub Secrets ==="
echo ""
echo "AZURE_CREDENTIALS:"
echo "  (JSON do Service Principal criado na Fase 0)"
echo ""
echo "ARM_SUBSCRIPTION_ID:"
az account show --query id -o tsv
echo ""
echo "ARM_CLIENT_ID:"
az ad sp list --display-name "sp-github-togglemaster" --query "[0].appId" -o tsv
echo ""
echo "ARM_TENANT_ID:"
az account show --query tenantId -o tsv
echo ""
echo "ARM_CLIENT_SECRET:"
echo "  (clientSecret do JSON do Service Principal)"
echo ""
echo "POSTGRES_ADMIN_PASSWORD:"
echo "  (a mesma senha usada no terraform.tfvars)"
echo ""
echo "MASTER_KEY:"
echo "  (a mesma master_key usada no terraform.tfvars)"
echo ""
echo "SERVICE_API_KEY:"
echo "  tm_key_service_internal_dev"
```

| Secret | Valor | Descrição |
|---|---|---|
| `AZURE_CREDENTIALS` | JSON completo do SP | Login Azure no CI |
| `ARM_SUBSCRIPTION_ID` | `az account show --query id -o tsv` | Terraform auth |
| `ARM_CLIENT_ID` | clientId do SP JSON | Terraform auth |
| `ARM_CLIENT_SECRET` | clientSecret do SP JSON | Terraform auth |
| `ARM_TENANT_ID` | `az account show --query tenantId -o tsv` | Terraform auth |
| `POSTGRES_ADMIN_PASSWORD` | senha do postgres | Terraform var |
| `MASTER_KEY` | master key do auth-service | Terraform var |
| `SERVICE_API_KEY` | `tm_key_service_internal_dev` | Terraform var |

### Configurar Environment "production" para aprovação manual

1. Acesse **Settings → Environments**
2. Clique em **New environment** → Nome: `production`
3. Em **Protection rules**, marque **Required reviewers**
4. Adicione seu usuário como reviewer
5. Salve

> Isso garante que `terraform apply` na branch `main` só execute após aprovação manual.

---

## 8. Fase 5 — Configurar kubectl e Base do Cluster

### 8.1 Conectar ao AKS

```bash
# Usar o comando gerado pelo Terraform
$(cd terraform && terraform output -raw aks_kube_config_command)

# Verificar conexão
kubectl cluster-info
kubectl get nodes

# Saída esperada:
# NAME                                STATUS   ROLES    AGE   VERSION
# aks-default-XXXXX-vmss000000       Ready    <none>   5m    v1.28.x
# aks-default-XXXXX-vmss000001       Ready    <none>   5m    v1.28.x
```

### 8.2 Instalar NGINX Ingress Controller

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.9.6/deploy/static/provider/cloud/deploy.yaml

# Aguardar o controller ficar pronto (~3 minutos)
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s

# Verificar
kubectl get svc -n ingress-nginx
# EXTERNAL-IP deve aparecer (IP público do Load Balancer Azure)
```

### 8.3 Instalar Metrics Server (necessário para HPA)

```bash
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# Aguardar
kubectl wait --namespace kube-system \
  --for=condition=ready pod \
  --selector=k8s-app=metrics-server \
  --timeout=90s
```

### 8.4 Criar namespaces

```bash
kubectl apply -f k8s/base/namespaces.yaml

# Verificar
kubectl get namespaces | grep togglemaster
# togglemaster-analytics     Active   5s
# togglemaster-auth          Active   5s
# togglemaster-evaluation    Active   5s
# togglemaster-flags         Active   5s
# togglemaster-targeting     Active   5s
```

### 8.5 Federar as Managed Identities com o AKS (Workload Identity)

Este passo vincula cada Managed Identity ao ServiceAccount do seu namespace, permitindo acesso passwordless ao Key Vault:

```bash
cd terraform

CLUSTER_NAME=$(terraform output -raw aks_kube_config_command | awk '{print $NF}')
OIDC_ISSUER=$(az aks show \
  --name $CLUSTER_NAME \
  --resource-group rg-togglemaster-prod \
  --query oidcIssuerProfile.issuerUrl -o tsv)

echo "OIDC Issuer: $OIDC_ISSUER"

# Criar federação para cada serviço
for PAIR in "auth:togglemaster-auth:auth-service-sa" \
            "flags:togglemaster-flags:flag-service-sa" \
            "targeting:togglemaster-targeting:targeting-service-sa" \
            "evaluation:togglemaster-evaluation:evaluation-service-sa" \
            "analytics:togglemaster-analytics:analytics-service-sa"; do

  NS_KEY=$(echo $PAIR | cut -d: -f1)
  NAMESPACE=$(echo $PAIR | cut -d: -f2)
  SA_NAME=$(echo $PAIR | cut -d: -f3)
  MI_NAME="id-togglemaster-prod-${NS_KEY}"

  az identity federated-credential create \
    --name "federated-${NS_KEY}" \
    --identity-name "$MI_NAME" \
    --resource-group rg-togglemaster-prod \
    --issuer "$OIDC_ISSUER" \
    --subject "system:serviceaccount:${NAMESPACE}:${SA_NAME}" \
    --audience "api://AzureADTokenExchange"

  echo "✓ Federação criada: $MI_NAME → $NAMESPACE/$SA_NAME"
done
```

---

## 9. Fase 6 — Aplicar Manifestos Kubernetes de Segurança

### 9.1 Aplicar NetworkPolicies

```bash
for SVC in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/${SVC}/network-policy.yaml
  echo "✓ NetworkPolicy: $SVC"
done

# Verificar
kubectl get networkpolicies -A | grep togglemaster
```

### 9.2 Aplicar SecretProviderClasses

```bash
for SVC in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/${SVC}/secret-provider-class.yaml
  echo "✓ SecretProviderClass: $SVC"
done

# Verificar
kubectl get secretproviderclass -A | grep togglemaster
```

### 9.3 Criar Secrets de monitoramento (Application Insights)

```bash
APPINSIGHTS_CONN=$(cd terraform && terraform output -raw application_insights_connection_string)

for NS in togglemaster-auth togglemaster-flags togglemaster-targeting togglemaster-evaluation togglemaster-analytics; do
  kubectl create secret generic monitoring-secrets \
    --namespace=$NS \
    --from-literal=appinsights-connection-string="$APPINSIGHTS_CONN" \
    --dry-run=client -o yaml | kubectl apply -f -
  echo "✓ monitoring-secrets: $NS"
done
```

### 9.4 Instalar ArgoCD Applications

```bash
kubectl apply -f gitops/apps/

# Verificar Applications (pode demorar 1-2 min para sincronizar)
kubectl get applications -n argocd

# Acompanhar sincronização
kubectl -n argocd get app --watch
```

---

## 10. Fase 7 — Primeiro Deploy: Build + Push + ArgoCD

### 10.1 Login no ACR e push inicial das imagens

```bash
ACR=$(cd terraform && terraform output -raw acr_login_server)
echo "ACR: $ACR"

# Login no ACR via Managed Identity (sem senha)
az acr login --name $(echo $ACR | cut -d'.' -f1)

# Build e push de cada serviço
for SVC in auth-service flag-service targeting-service evaluation-service analytics-service; do
  echo "Building $SVC..."
  docker buildx build \
    --platform linux/amd64 \
    -t $ACR/$SVC:latest \
    -t $ACR/$SVC:initial \
    ./$SVC \
    --push

  echo "✓ Push: $ACR/$SVC:latest"
done
```

### 10.2 Atualizar tags nos manifestos GitOps

```bash
ACR=$(cd terraform && terraform output -raw acr_login_server)
TAG="initial"

for SVC in auth-service flag-service targeting-service evaluation-service analytics-service; do
  FILE="gitops/manifests/${SVC}/deployment.yaml"
  sed -i "s|image: .*${SVC}:.*|image: ${ACR}/${SVC}:${TAG}|g" "$FILE"
  echo "✓ Atualizado: $FILE → $TAG"
done

# Commitar e fazer push para o repositório
git add gitops/manifests/
git commit -m "gitops: initial deploy tag → initial"
git push
```

### 10.3 Forçar sincronização do ArgoCD

```bash
# Acompanhar o sync
kubectl -n argocd get app -w

# Se quiser forçar sync imediato (sem aguardar os 3 minutos)
kubectl -n argocd patch app auth-service \
  -p '{"operation":{"sync":{"syncStrategy":{"hook":{"force":true}}}}}' \
  --type merge
```

### 10.4 Acessar UI do ArgoCD

```bash
# Obter IP do ArgoCD
ARGOCD_IP=$(kubectl get svc -n argocd argocd-server \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

echo "ArgoCD UI: https://${ARGOCD_IP}"

# Obter senha inicial do admin
ARGOCD_PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d)

echo "Usuário: admin"
echo "Senha:   $ARGOCD_PASS"
```

Acesse `https://<ARGOCD_IP>` no browser. Você deve ver os 5 Applications sincronizando.

---

## 11. Fase 8 — Inicialização dos Bancos de Dados

Os bancos PostgreSQL precisam ter as tabelas criadas. Os K8s Jobs fazem isso automaticamente.

### 11.1 Aplicar manifestos completos de cada serviço

```bash
for SVC in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/${SVC}/
  echo "✓ Aplicado: k8s/${SVC}/"
done
```

### 11.2 Aguardar Jobs de init completarem

```bash
# Monitorar jobs de inicialização de banco
for NS in togglemaster-auth togglemaster-flags togglemaster-targeting; do
  echo "=== Jobs em $NS ==="
  kubectl get jobs -n $NS -w &
done

# Aguardar todos completarem (timeout 5 minutos)
for NS in togglemaster-auth togglemaster-flags togglemaster-targeting; do
  kubectl wait job \
    --all \
    --namespace=$NS \
    --for=condition=complete \
    --timeout=300s
done

echo "✓ Todos os Jobs de init concluídos"
```

### 11.3 Verificar pods em execução

```bash
for NS in togglemaster-auth togglemaster-flags togglemaster-targeting togglemaster-evaluation togglemaster-analytics; do
  echo "=== $NS ==="
  kubectl get pods -n $NS
done

# Saída esperada: 2 pods Running (1/1 Ready) por namespace
```

---

## 12. Fase 9 — Validação End-to-End

### 12.1 Obter IP do Ingress

```bash
INGRESS_IP=$(kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

echo "IP do Ingress: $INGRESS_IP"
BASE="http://${INGRESS_IP}"
```

### 12.2 Health checks de todos os serviços

```bash
for SVC in auth flags targeting evaluate analytics; do
  RESULT=$(curl -s --max-time 5 "${BASE}/${SVC}/health")
  STATUS=$(echo $RESULT | jq -r '.status' 2>/dev/null)
  if [ "$STATUS" = "ok" ]; then
    echo "✓ ${SVC}: $RESULT"
  else
    echo "✗ ${SVC}: $RESULT"
  fi
done

# Saída esperada:
# ✓ auth:      {"status":"ok"}
# ✓ flags:     {"status":"ok"}
# ✓ targeting: {"status":"ok"}
# ✓ evaluate:  {"status":"ok"}
# ✓ analytics: {"status":"ok"}
```

### 12.3 Teste E2E completo

```bash
API_KEY="tm_key_service_internal_dev"

# 1. Criar feature flag
echo "=== 1. Criando flag ==="
curl -s -X POST "${BASE}/flags/flags" \
  -H "Content-Type: application/json" \
  -H "Authorization: ${API_KEY}" \
  -d '{"name":"fase3-validation","description":"Validação Fase 3 FIAP","is_enabled":true}' \
  | jq .

# 2. Criar regra de targeting (100% dos usuários)
echo "=== 2. Criando regra de targeting ==="
curl -s -X POST "${BASE}/targeting/rules" \
  -H "Content-Type: application/json" \
  -H "Authorization: ${API_KEY}" \
  -d '{"flag_name":"fase3-validation","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}' \
  | jq .

# 3. Avaliar a flag
echo "=== 3. Avaliando flag ==="
RESULT=$(curl -s "${BASE}/evaluate/evaluate?user_id=antonio-demarchi&flag_name=fase3-validation")
echo $RESULT | jq .
# Esperado: {"flag_name":"fase3-validation","user_id":"antonio-demarchi","result":true}

# 4. Verificar pipeline assíncrona (aguardar ~5s)
sleep 5
echo "=== 4. Verificando analytics (logs) ==="
kubectl logs -n togglemaster-analytics \
  deployment/analytics-service \
  --tail=5 | grep -E "salvo|Evento"

# 5. Limpar
echo "=== 5. Limpando recursos de teste ==="
curl -s -X DELETE "${BASE}/targeting/rules/fase3-validation" \
  -H "Authorization: ${API_KEY}"
curl -s -X DELETE "${BASE}/flags/flags/fase3-validation" \
  -H "Authorization: ${API_KEY}"
echo "✓ Teste E2E concluído com sucesso"
```

### 12.4 Verificar HPA

```bash
kubectl get hpa -n togglemaster-evaluation
kubectl get hpa -n togglemaster-analytics

# Saída esperada:
# NAME                     TARGETS    MINPODS  MAXPODS  REPLICAS
# evaluation-service-hpa   <cpu>/70%  2        10       2
# analytics-service-hpa    <cpu>/70%  2        10       2
```

### 12.5 Verificar Key Vault Secrets

```bash
KV_NAME=$(cd terraform && terraform output -raw key_vault_uri | sed 's|https://||' | cut -d'.' -f1)

az keyvault secret list --vault-name $KV_NAME --output table
# Deve listar: auth-database-url, flags-database-url, targeting-database-url,
#              redis-url, servicebus-connection-string, cosmosdb-connection-string,
#              master-key, service-api-key, postgres-admin-password
```

### 12.6 Demonstrar DevSecOps — pipeline falhando em vulnerabilidade

Para demonstração do Tech Challenge, insira uma dependência vulnerável temporária:

```bash
# Inserir dependência com CVE conhecida (apenas para demo — reverter depois)
echo "boto3==1.9.0  # versão antiga com vulnerabilidades conhecidas" >> analytics-service/requirements.txt

# Criar branch de demo
git checkout -b demo/security-scan-fail
git add analytics-service/requirements.txt
git commit -m "demo: dependência vulnerável para teste do pipeline"
git push origin demo/security-scan-fail

# Criar PR → pipeline deve FALHAR no job security-scan (Trivy SCA)
# Reverter depois:
git revert HEAD
git push
```

---

## 13. Ambiente Local (Docker Compose)

Para desenvolvimento local **sem precisar de conta Azure**:

### 13.1 Subir todos os containers

```bash
cd toggle-master-microservice-kubernetes
docker compose up -d --build

# Aguardar todos ficarem healthy (~2-3 minutos)
docker compose ps
```

### 13.2 Verificar saúde

```bash
for PORT in 8001 8002 8003 8004 8005; do
  echo "Porta $PORT: $(curl -s http://localhost:$PORT/health)"
done
```

### 13.3 Teste E2E local

```bash
API_KEY="tm_key_service_internal_dev"

# Criar flag
curl -s -X POST http://localhost:8002/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d '{"name":"test-local","description":"Teste local","is_enabled":true}'

# Criar regra
curl -s -X POST http://localhost:8003/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d '{"flag_name":"test-local","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}'

# Avaliar
curl -s "http://localhost:8004/evaluate?user_id=usuario-123&flag_name=test-local"
# Esperado: {"flag_name":"test-local","user_id":"usuario-123","result":true}

# Verificar DynamoDB local (após ~3s)
docker exec toggle-master-microservice-kubernetes-localstack-1 \
  awslocal dynamodb scan \
  --table-name EvaluationEvents \
  --region us-east-1 | jq '.Items'
```

### 13.4 Parar ambiente local

```bash
docker compose down -v   # Remove containers e volumes
```

---

## 14. Checklist FIAP Fase 3

### IaC (Terraform) ✅

- [x] **Backend Remoto:** Azure Storage Blob (`satfstatetogglemaster/tfstate/togglemaster-prod.tfstate`)
- [x] **Módulos organizados:** networking, security, monitoring, registry, aks, database, messaging, gitops
- [x] **Networking:** VNet `vnet-togglemaster-prod`, Subnet AKS (`10.0.1.0/24`), Subnet Private Endpoints (`10.0.2.0/24`), NSG AKS, NSG Private Endpoints
- [x] **Cluster AKS:** `aks-togglemaster-prod` (Standard_B2s, autoscale 1-4 nodes, Azure CNI + Calico)
- [x] **Workload Identity + OIDC** habilitados no AKS
- [x] **Key Vault CSI Driver** habilitado no AKS
- [x] **3x PostgreSQL Flexible Server** (B_Standard_B1ms, v15, eastus2)
- [x] **Redis Cache** (SSL obrigatório, porta 6380, TLS 1.2+)
- [x] **Azure Service Bus Standard** (dead-letter, lock 1min, max_delivery=5)
- [x] **Cosmos DB Table API** (autoscale 400-4000 RU, Session consistency)
- [x] **ACR Standard** (admin desabilitado, AcrPull via Managed Identity)
- [x] **Azure Key Vault** (Standard, 5 Managed Identities com permissão Get/List)
- [x] **Application Insights + Log Analytics** (OMS Agent no AKS)
- [x] **ArgoCD via Helm** (namespace argocd, service LoadBalancer)

### CI/CD DevSecOps (GitHub Actions) ✅

- [x] **Job 1 — Build & Test:** `go build ./...` + `pip install` (matrix 5 serviços)
- [x] **Job 2 — Lint:** `golangci-lint` (Go) + `flake8` + `pylint` (Python)
- [x] **Job 3 — SAST:** `gosec` (Go) + `bandit` (Python) — bloqueia em HIGH/CRITICAL
- [x] **Job 3 — SCA:** `trivy fs` — bloqueia em CRITICAL
- [x] **Regra de bloqueio:** vulnerabilidade CRITICAL → pipeline falha, não prossegue
- [x] **Job 4 — Docker Build:** `docker/build-push-action` com cache de layers
- [x] **Job 4 — Container Scan:** `trivy image` — bloqueia em CRITICAL antes do push
- [x] **Job 4 — Push ACR:** tag `<sha>` + `latest`
- [x] **Job 5 — Update GitOps:** `sed` na tag da imagem → `git commit` → `git push`
- [x] **Pipeline Terraform:** `terraform fmt` → `validate` → `tfsec` → `plan` (PR) → `apply` (main)

### GitOps com ArgoCD ✅

- [x] **Pasta GitOps:** `gitops/manifests/` (5 serviços) + `gitops/apps/` (5 Applications)
- [x] **ArgoCD instalado** via módulo Terraform (Helm)
- [x] **5 Applications:** uma por microsserviço, apontando para `gitops/manifests/<service>/`
- [x] **Auto-sync:** `prune: true` + `selfHeal: true`
- [x] **Retry policy:** limit=3, backoff exponencial até 3min
- [x] **CI → GitOps:** job `update-gitops` atualiza tag + commit + push → ArgoCD detecta

### Segurança Kubernetes ✅

- [x] **NetworkPolicy** por namespace (5 arquivos) — Calico, menor privilégio
- [x] **SecretProviderClass** por namespace (5 arquivos) — Key Vault CSI Driver
- [x] **ServiceAccount** com anotação `azure.workload.identity/client-id`
- [x] **Workload Identity** federado via OIDC
- [x] **Secrets** nunca em texto plano nos manifestos commitados

### Correções de Bugs (Fase 2 → 3) ✅

- [x] **[A]** `io.ReadAll` substitui `ioutil.ReadAll` (depreciado)
- [x] **[B]** Separador `|` no `getDeterministicBucket` (hash collision fix)
- [x] **[C]** `ServiceAPIKey` no App struct (lido uma vez no startup)
- [x] **[D]** ServiceBus sender reutilizado (sem overhead AMQP por evento)
- [x] **[E]** `complete_message` apenas após sucesso no Cosmos DB

---

## 15. Troubleshooting

### Problema: `terraform apply` falha com "quota exceeded"

```bash
# PostgreSQL Flexible em eastus pode ter restrição de quota
# A variável postgres_location já está configurada para eastus2
# Se ainda falhar, tente outra região:
terraform apply -var="postgres_location=westus2"
```

### Problema: Pod em `CreateContainerConfigError`

```bash
kubectl describe pod <pod-name> -n <namespace>
# Verificar se o SecretProviderClass está correto
# Verificar se a Managed Identity está federada
kubectl get secretproviderclass -n <namespace>
```

### Problema: ArgoCD Application em `OutOfSync`

```bash
# Forçar sync
kubectl -n argocd patch app <app-name> \
  --type merge \
  -p '{"operation":{"sync":{}}}'

# Verificar logs do ArgoCD
kubectl logs -n argocd deployment/argocd-application-controller --tail=50
```

### Problema: HPA sem métricas (`<unknown>/70%`)

```bash
# Verificar se o Metrics Server está rodando
kubectl get pods -n kube-system | grep metrics-server

# Reinstalar se necessário
kubectl delete -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
```

### Problema: `az acr login` falha no CI

```bash
# Verificar se o Service Principal tem permissão AcrPush no ACR
az role assignment list \
  --assignee <CLIENT_ID> \
  --scope /subscriptions/<SUB_ID>/resourceGroups/rg-togglemaster-prod/providers/Microsoft.ContainerRegistry/registries/acrtogglemasterprod

# Adicionar permissão se necessário
az role assignment create \
  --assignee <CLIENT_ID> \
  --role AcrPush \
  --scope /subscriptions/<SUB_ID>/resourceGroups/rg-togglemaster-prod/providers/Microsoft.ContainerRegistry/registries/acrtogglemasterprod
```

### Problema: Key Vault — Pod não consegue ler secrets

```bash
# Verificar se a federação OIDC foi criada
az identity federated-credential list \
  --identity-name "id-togglemaster-prod-auth" \
  --resource-group rg-togglemaster-prod

# Verificar se a Managed Identity tem acesso ao Key Vault
KV_NAME=<nome-do-keyvault>
az keyvault show --name $KV_NAME --query properties.accessPolicies -o json | jq .
```

### Destruir toda a infraestrutura (cuidado!)

```bash
cd terraform
terraform destroy \
  -var="subscription_id=$(az account show --query id -o tsv)" \
  -var="postgres_admin_password=QUALQUER" \
  -var="master_key=QUALQUER"

# Remover também o Resource Group do tfstate (opcional)
az group delete --name rg-tfstate-togglemaster --yes
```

---

## 16. Estimativa de Custos

| Recurso | SKU | Custo mensal estimado (USD) |
|---|---|---|
| AKS (2 nodes Standard_B2s) | Standard_B2s × 2 | ~$70 |
| ACR | Standard | ~$10 |
| PostgreSQL auth | B_Standard_B1ms | ~$13 |
| PostgreSQL flags | B_Standard_B1ms | ~$13 |
| PostgreSQL targeting | B_Standard_B1ms | ~$13 |
| Redis Cache | Basic C0 | ~$16 |
| Service Bus | Standard | ~$9.81/mês base |
| Cosmos DB | autoscale 400-4000 RU | ~$24 |
| Key Vault | Standard | ~$0 (10k ops gratuitas/mês) |
| Log Analytics | PerGB2018, 5GB/mês | ~$2.30 |
| Application Insights | workspace-based | ~$0 (incluído no LA) |
| Storage (tfstate) | Standard_LRS | ~$0.02 |
| Bandwidth / Load Balancer | — | ~$5–10 |
| **Total estimado** | | **~$176–186/mês** |

> Valores baseados nos preços Azure (eastus/eastus2, abril/maio 2026).
> Para reduzir custos em ambiente de desenvolvimento, use `terraform destroy` ao finalizar os testes.

---

## Resumo dos Comandos Principais

```bash
# === TERRAFORM ===
cd terraform
terraform init
terraform plan -out=tfplan
terraform apply tfplan
terraform output -json > /tmp/tf_outputs.json
terraform destroy

# === KUBECTL ===
kubectl get pods -A | grep togglemaster
kubectl get hpa -A
kubectl get networkpolicies -A
kubectl get secretproviderclass -A
kubectl get applications -n argocd

# === ARGOCD ===
kubectl get svc -n argocd argocd-server -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d

# === DOCKER COMPOSE (local) ===
docker compose up -d --build
docker compose ps
docker compose down -v

# === VALIDAÇÃO ===
INGRESS_IP=$(kubectl get svc -n ingress-nginx ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
for SVC in auth flags targeting evaluate analytics; do
  echo "$SVC: $(curl -s http://$INGRESS_IP/$SVC/health)"
done
```
