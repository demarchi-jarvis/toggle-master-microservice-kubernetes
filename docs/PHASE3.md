# Fase 3 — Automação e Segurança na Cloud

Documentação das decisões arquiteturais e checklist de entrega do Tech Challenge Fase 3.

---

## Decisões Arquiteturais

### Por que Azure (não AWS)?
O projeto já estava em Azure desde a Fase 2. A Fase 3 usa os equivalentes Azure para cada requisito AWS do Tech Challenge:

| Tech Challenge (AWS) | ToggleMaster (Azure) |
|---------------------|---------------------|
| VPC + Subnets + IGW | VNet + Subnets + NSGs |
| EKS | AKS (com Workload Identity + OIDC) |
| RDS PostgreSQL | Azure PostgreSQL Flexible Server |
| ElastiCache Redis | Azure Cache for Redis |
| DynamoDB | Cosmos DB Table API |
| SQS | Azure Service Bus (Standard) |
| ECR | Azure Container Registry (Standard) |
| S3 backend | Azure Storage Blob backend |
| IAM Roles | Managed Identities (User Assigned) |
| AWS Secrets Manager | Azure Key Vault |
| CloudWatch/X-Ray | Application Insights + Log Analytics |

---

## Arquitetura Fase 3

```
┌─────────────────────────────────────────────────────────────┐
│                   GitHub Actions CI/CD                       │
│  PR: lint → SAST/SCA → (bloqueio em CRITICAL)              │
│  Push main: Docker build → Trivy scan → ACR → GitOps update │
│  Terraform: fmt → validate → tfsec → plan/apply             │
└──────────────────────────┬──────────────────────────────────┘
                           │ git push (image tag atualizada)
                           ▼
┌─────────────────────────────────────────────────────────────┐
│              ArgoCD (namespace: argocd no AKS)              │
│  Monitora: gitops/manifests/ (poll a cada 3 minutos)        │
│  Auto-sync: prune=true, selfHeal=true                        │
│  5 Applications: auth, flag, targeting, evaluation, analytics│
└──────────────────────────┬──────────────────────────────────┘
                           │ kubectl apply (sync automático)
                           ▼
┌─────────────────────────────────────────────────────────────┐
│                    AKS (5 namespaces)                        │
│  Workload Identity + OIDC → Key Vault CSI Driver            │
│  NetworkPolicies (Calico) — Menor Privilégio por namespace   │
│  HPA: evaluation e analytics (min=2, max=10, CPU 70%)        │
│  Application Insights via OMS Agent                          │
└──────────────────────────┬──────────────────────────────────┘
                           │
         ┌─────────────────┼─────────────────────┐
         ▼                 ▼                     ▼
  Azure Key Vault   PostgreSQL Flexible    Service Bus Standard
  (todos secrets)   (3 instâncias)        + Cosmos DB
                    Networking: VNet      Redis (SSL obrigatório)
                    + NSGs (Menor        
                    Privilégio)           
```

---

## Módulos Terraform

```
terraform/
  backend.tf              ← Azure Storage (remote state)
  providers.tf            ← azurerm + helm + kubernetes
  main.tf                 ← orquestra os módulos
  variables.tf            ← todas as variáveis
  outputs.tf              ← todos os outputs
  modules/
    networking/           ← VNet, Subnets, NSGs
    security/             ← Key Vault + Managed Identities
    monitoring/           ← Log Analytics + Application Insights
    registry/             ← ACR (Standard, admin desabilitado)
    aks/                  ← AKS + Workload Identity + CSI Driver
    database/             ← 3x PostgreSQL + secrets no KV
    messaging/            ← Redis + Service Bus Standard + Cosmos DB
    gitops/               ← ArgoCD via Helm
```

---

## Pipeline DevSecOps (ci.yml)

```
Job 1: build-and-test    → go build / pip install
Job 2: lint              → golangci-lint (Go) / flake8+pylint (Python)
Job 3: security-scan     → gosec+trivy-fs (Go) / bandit+trivy-fs (Python)
                           CRITICAL → pipeline FALHA ✗
Job 4: docker-build-push → buildx + cache + trivy image + push ACR
                           CRITICAL → pipeline FALHA ✗
Job 5: update-gitops     → sed na tag + git commit + push
                           ArgoCD detecta → sync automático
```

---

## Fluxo GitOps

```
Developer faz commit
    ↓
CI Pipeline roda (Jobs 1-4)
    ↓
Job 5: atualiza gitops/manifests/<service>/deployment.yaml
    ↓
git push (tag nova: SHA do commit)
    ↓
ArgoCD detecta mudança (poll 3min)
    ↓
ArgoCD faz kubectl apply no namespace correspondente
    ↓
Deployment rollout automático no AKS
```

---

## Segurança — Melhorias da Fase 3

| Item | Fase 2 | Fase 3 |
|------|--------|--------|
| Secrets | GitHub Secrets → kubectl inline | Azure Key Vault via CSI Driver |
| Auth K8s→Azure | Connection strings em env vars | Workload Identity (passwordless) |
| ACR admin | Habilitado | Desabilitado — AcrPull via Managed Identity |
| Redis SSL | Non-SSL habilitado | SSL obrigatório (porta 6380) |
| Service Bus | SKU Basic (sem dead-letter) | SKU Standard (dead-letter, lock 1min) |
| NSGs | Nenhum | VNet com NSGs por subnet |
| NetworkPolicies | Nenhuma | Calico por namespace (menor privilégio) |
| SAST | Nenhum | gosec (Go) + bandit (Python) |
| SCA | Nenhum | trivy fs + govulncheck |
| Container scan | Nenhum | trivy image (bloqueia em CRITICAL) |
| IaC scan | Nenhum | tfsec + trivy config |
| Observabilidade | Apenas logs | Application Insights + Log Analytics |

---

## Bugs Corrigidos na Fase 3

| ID | Arquivo | Fix |
|----|---------|-----|
| A | `evaluation-service/evaluator.go` | `ioutil.ReadAll` → `io.ReadAll` |
| B | `evaluation-service/evaluator.go` | Separador `\|` no `getDeterministicBucket` |
| C | `evaluation-service/evaluator.go` + `main.go` | `ServiceAPIKey` no App struct |
| D | `evaluation-service/servicebus.go` | Sender reutilizado (criado uma vez) |
| E | `analytics-service/app.py` | `complete_message` só após sucesso |

---

## Checklist de Entrega FIAP

### IaC (Terraform)
- [x] Backend remoto: Azure Storage Blob
- [x] Módulos: networking, security, monitoring, registry, aks, database, messaging, gitops
- [x] VNet + Subnets + NSGs (Menor Privilégio)
- [x] AKS com Workload Identity + OIDC + CSI Driver
- [x] 3x PostgreSQL Flexible Server
- [x] Azure Cache for Redis (SSL obrigatório)
- [x] Azure Service Bus Standard (dead-letter)
- [x] Cosmos DB Table API
- [x] Azure Key Vault com Managed Identities
- [x] Application Insights + Log Analytics

### CI/CD DevSecOps (GitHub Actions)
- [x] Build & Test (go build, pip install)
- [x] Linter (golangci-lint, flake8, pylint)
- [x] SAST (gosec para Go, bandit para Python)
- [x] SCA (Trivy filesystem scan)
- [x] Bloqueio em vulnerabilidade CRITICAL
- [x] Docker Build com cache de layers
- [x] Container Scan (Trivy image)
- [x] Push para ACR com tag SHA
- [x] Update automático dos manifestos GitOps
- [x] Terraform: fmt + validate + tfsec + plan/apply

### GitOps com ArgoCD
- [x] ArgoCD instalado via Helm (Terraform)
- [x] 5 Applications (um por microsserviço)
- [x] Auto-sync: prune=true, selfHeal=true
- [x] Manifestos em gitops/manifests/
- [x] CI atualiza tag da imagem → ArgoCD detecta → sincroniza

### Segurança Kubernetes
- [x] NetworkPolicy por namespace (5 arquivos)
- [x] SecretProviderClass por namespace (5 arquivos)
- [x] ServiceAccount com Workload Identity annotation

---

## Como Executar (Setup Inicial)

```bash
# 1. Criar Storage Account para o state (uma única vez)
az group create --name rg-tfstate-togglemaster --location eastus
az storage account create \
  --name satfstatetogglemaster \
  --resource-group rg-tfstate-togglemaster \
  --sku Standard_LRS
az storage container create \
  --name tfstate \
  --account-name satfstatetogglemaster

# 2. Inicializar Terraform
cd terraform
terraform init

# 3. Provisionar infraestrutura
terraform apply \
  -var="subscription_id=<SEU_SUBSCRIPTION_ID>" \
  -var="postgres_admin_password=<SENHA>" \
  -var="master_key=<MASTER_KEY>" \
  -var="service_api_key=<SERVICE_KEY>"

# 4. Configurar kubectl
az aks get-credentials \
  --resource-group rg-togglemaster-prod \
  --name aks-togglemaster-prod

# 5. Instalar NGINX Ingress (uma única vez)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.9.6/deploy/static/provider/cloud/deploy.yaml

# 6. Criar namespaces
kubectl apply -f k8s/base/namespaces.yaml

# 7. Aplicar NetworkPolicies e SecretProviderClass
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/$svc/network-policy.yaml
  kubectl apply -f k8s/$svc/secret-provider-class.yaml
done

# 8. Configurar ArgoCD Applications
kubectl apply -f gitops/apps/

# 9. Obter senha do ArgoCD admin
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d

# 10. Acessar UI ArgoCD
kubectl port-forward svc/argocd-server -n argocd 8080:443
# Abrir: https://localhost:8080
```

---

## GitHub Secrets Necessários (Fase 3)

| Secret | Uso |
|--------|-----|
| `AZURE_CREDENTIALS` | Login Azure no CI |
| `ARM_SUBSCRIPTION_ID` | Terraform apply |
| `ARM_CLIENT_ID` | Terraform auth |
| `ARM_CLIENT_SECRET` | Terraform auth |
| `ARM_TENANT_ID` | Terraform auth |
| `POSTGRES_ADMIN_PASSWORD` | Terraform var |
| `MASTER_KEY` | Terraform var |
| `SERVICE_API_KEY` | Terraform var |

> Nota: `DB_AUTH_URL`, `REDIS_URL`, `SERVICEBUS_CONNECTION_STRING`, `COSMOSDB_CONNECTION_STRING` foram **eliminados** — agora vêm do Azure Key Vault via CSI Driver.
