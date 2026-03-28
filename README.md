# ToggleMaster — FIAP Tech Challenge Fase 2

Sistema de **Feature Flags** composto por 5 microsserviços, com ambiente local via Docker Compose, infraestrutura na Azure provisionada com Terraform e deploy em Kubernetes (AKS).

---

## Índice

1. [Arquitetura](#arquitetura)
2. [Pré-requisitos e Ferramentas](#pré-requisitos-e-ferramentas)
3. [Estrutura do Projeto](#estrutura-do-projeto)
4. [O que foi Alterado](#o-que-foi-alterado)
5. [O que foi Criado](#o-que-foi-criado)
6. [Como Funciona](#como-funciona)
7. [Frente 1 — Docker Compose (Local)](#frente-1--docker-compose-local)
8. [Frente 2 — Terraform (Azure)](#frente-2--terraform-azure)
9. [Frente 3 — Kubernetes (AKS)](#frente-3--kubernetes-aks)
10. [CI/CD — GitHub Actions](#cicd--github-actions)
11. [Teste de Carga — k6](#teste-de-carga--k6)
12. [Validações e Testes](#validações-e-testes)

---

## Arquitetura

```
┌─────────────┐     ┌──────────────┐     ┌───────────────────┐
│   Cliente    │────▶│   Ingress    │────▶│  evaluation-svc   │──▶ Redis (cache)
│  (HTTP)      │     │   (NGINX)    │     │     :8004 (Go)    │
└─────────────┘     └──────┬───────┘     └────────┬──────────┘
                           │                      │
              ┌────────────┼────────────┐         │  Consulta flags e regras
              │            │            │         │
              ▼            ▼            ▼         ▼
        ┌──────────┐ ┌──────────┐ ┌──────────┐
        │ auth-svc │ │ flag-svc │ │target-svc│
        │:8001 (Go)│ │:8002 (Py)│ │:8003 (Py)│
        └────┬─────┘ └────┬─────┘ └────┬─────┘
             │             │             │
             ▼             ▼             ▼
        PostgreSQL    PostgreSQL    PostgreSQL
        (auth_db)     (flags_db)   (targeting_db)

        evaluation-service ──▶  Fila de Mensagens  ──▶  analytics-service ──▶ NoSQL Store
                             (SQS / Service Bus)        :8005 (Python)      (DynamoDB / Cosmos DB)
```

| Serviço | Linguagem | Porta | Função |
|---|---|---|---|
| **auth-service** | Go 1.21 | 8001 | Gerenciamento e validação de API Keys |
| **flag-service** | Python 3.11 | 8002 | CRUD de Feature Flags |
| **targeting-service** | Python 3.11 | 8003 | CRUD de regras de segmentação |
| **evaluation-service** | Go 1.21 | 8004 | Avaliação de flags (com cache Redis) |
| **analytics-service** | Python 3.11 | 8005 | Consumo de eventos e persistência |

---

## Pré-requisitos e Ferramentas

### Ambiente Local (Docker Compose)

| Ferramenta | Versão mínima | Finalidade |
|---|---|---|
| **Docker Desktop** | 24.x | Containers e build de imagens |
| **Docker Compose** | v2.x | Orquestração local dos 9 containers |
| **curl** | qualquer | Testes manuais dos endpoints |

### Infraestrutura Azure (Terraform)

| Ferramenta | Versão mínima | Finalidade |
|---|---|---|
| **Terraform** | 1.5+ | Provisionamento de infraestrutura |
| **Azure CLI** | 2.50+ | Autenticação e gestão da Azure |
| **Conta Azure** | — | Subscription ativa com permissões de Owner/Contributor |

### Deploy Kubernetes

| Ferramenta | Versão mínima | Finalidade |
|---|---|---|
| **kubectl** | 1.28+ | Gestão do cluster AKS |
| **Docker Buildx** | incluso no Docker Desktop | Build multi-platform (linux/amd64) |

### Teste de Carga

| Ferramenta | Versão mínima | Finalidade |
|---|---|---|
| **k6** (Grafana) | 0.50+ | Teste de carga e escalabilidade |

---

## Estrutura do Projeto

```
fiap-tech-challenge-2/
├── README.md                          # Este documento
├── docker-compose.yml                 # Orquestração local (9 containers)
│
├── auth-service/                      # Microsserviço de autenticação (Go)
│   ├── Dockerfile
│   ├── .dockerignore
│   ├── main.go / handlers.go / key.go
│   ├── go.mod
│   └── db/init.sql                    # Schema + seed da API Key interna
│
├── flag-service/                      # Microsserviço de flags (Python)
│   ├── Dockerfile
│   ├── .dockerignore
│   ├── app.py
│   ├── requirements.txt
│   └── db/init.sql                    # Schema da tabela flags
│
├── targeting-service/                 # Microsserviço de segmentação (Python)
│   ├── Dockerfile
│   ├── .dockerignore
│   ├── app.py
│   ├── requirements.txt
│   └── db/init.sql                    # Schema da tabela targeting_rules
│
├── evaluation-service/                # Microsserviço de avaliação (Go)
│   ├── Dockerfile
│   ├── .dockerignore
│   ├── main.go / handlers.go / evaluator.go
│   ├── queue.go                       # Interface MessageSender
│   ├── sqs.go                         # Implementação AWS SQS
│   ├── servicebus.go                  # Implementação Azure Service Bus
│   ├── types.go
│   └── go.mod
│
├── analytics-service/                 # Microsserviço de analytics (Python)
│   ├── Dockerfile
│   ├── .dockerignore
│   ├── app.py                         # Dual-provider (AWS / Azure)
│   └── requirements.txt
│
├── localstack/
│   └── init-resources.sh              # Cria fila SQS e tabela DynamoDB no LocalStack
│
├── scripts/
│   ├── init-postgres-apps.sql         # Init do banco flags_db
│   └── init-targeting-db.sh           # Init do banco targeting_db
│
├── .github/
│   └── workflows/
│       └── deploy.yml                 # CI/CD pipeline (GitHub Actions)
│
├── terraform/                         # IaC para Azure
│   ├── providers.tf                   # Provider azurerm ~> 3.100
│   ├── variables.tf                   # Variáveis de configuração
│   ├── terraform.tfvars               # Valores das variáveis
│   ├── main.tf                        # Resource Group + locals
│   ├── aks.tf                         # ACR + AKS Cluster
│   ├── postgresql.tf                  # 3x PostgreSQL Flexible Server
│   ├── redis.tf                       # Azure Cache for Redis
│   ├── servicebus.tf                  # Azure Service Bus + Queue
│   ├── cosmosdb.tf                    # Cosmos DB (Table API)
│   └── outputs.tf                     # Connection strings e endpoints
│
├── load-test/                         # Teste de carga
│   ├── k6-load-test.js                # Script k6 (smoke, ramp-up, stress)
│   └── README.md                      # Documentação do teste de carga
│
└── k8s/                               # Manifests Kubernetes (por serviço)
    ├── base/
    │   └── namespaces.yaml            # 5 Namespaces (1 por serviço)
    ├── auth-service/
    │   ├── secrets.yaml               # Secrets (DB + master-key)
    │   ├── configmap.yaml             # ConfigMap SQL init
    │   ├── db-init-job.yaml           # Job inicialização do banco
    │   ├── deployment.yaml            # Deployment + Service
    │   └── ingress.yaml               # Ingress /auth
    ├── flag-service/
    │   ├── secrets.yaml               # Secrets (DB)
    │   ├── configmap.yaml             # ConfigMap SQL init
    │   ├── db-init-job.yaml           # Job inicialização do banco
    │   ├── deployment.yaml            # Deployment + Service
    │   └── ingress.yaml               # Ingress /flags
    ├── targeting-service/
    │   ├── secrets.yaml               # Secrets (DB)
    │   ├── configmap.yaml             # ConfigMap SQL init
    │   ├── db-init-job.yaml           # Job inicialização do banco
    │   ├── deployment.yaml            # Deployment + Service
    │   └── ingress.yaml               # Ingress /targeting
    ├── evaluation-service/
    │   ├── secrets.yaml               # Secrets (Redis, Service Bus, API Key)
    │   ├── configmap.yaml             # ConfigMap app-config
    │   ├── deployment.yaml            # Deployment + Service
    │   ├── ingress.yaml               # Ingress /evaluate
    │   └── hpa.yaml                   # HPA (2-10 replicas, 70% CPU)
    ├── analytics-service/
    │   ├── secrets.yaml               # Secrets (Service Bus, Cosmos DB)
    │   ├── configmap.yaml             # ConfigMap app-config
    │   ├── deployment.yaml            # Deployment + Service
    │   ├── ingress.yaml               # Ingress /analytics
    │   └── hpa.yaml                   # HPA (2-10 replicas, 70% CPU)
    └── load-test/
        ├── namespace.yaml             # Namespace togglemaster-loadtest
        ├── configmap.yaml             # Script k6 embutido
        └── job.yaml                   # Job k6 para teste de carga
```

---

## O que foi Alterado

### Infraestrutura (Terraform)

| Arquivo | Alteração |
|---|---|
| `terraform/postgresql.tf` | Adicionado atributo `zone` em cada PostgreSQL Flexible Server para fixar a zona de disponibilidade atribuída pela Azure (auth=3, flags=1, targeting=1), evitando drift no `terraform apply` |

### Código dos Microsserviços

| Arquivo | Alteração |
|---|---|
| `auth-service/main.go` | Removido import `fmt` não utilizado; import `pgx/v4/stdlib` corrigido para blank import `_` |
| `auth-service/handlers.go` | Removidos imports não utilizados (`crypto/sha256`, `encoding/hex`) |
| `auth-service/key.go` | Removido import `fmt` não utilizado |
| `auth-service/go.mod` | Removida dependência inválida `pgx/v4/stdlib v4.18.3` |
| `auth-service/db/init.sql` | Adicionado `INSERT` com API Key pré-configurada para comunicação entre serviços |
| `flag-service/requirements.txt` | Adicionado pin `Werkzeug==2.2.3` (compatibilidade com Flask 2.2.2) |
| `targeting-service/requirements.txt` | Adicionado pin `Werkzeug==2.2.3` |
| `evaluation-service/main.go` | Refatorado: `App` struct usa `MessageSender` interface; lógica de inicialização com switch `CLOUD_PROVIDER` |
| `evaluation-service/handlers.go` | Refatorado: chamada de envio de evento usa `MsgSender.SendEvent()` |
| `evaluation-service/sqs.go` | Refatorado: extraída struct `SQSSender` implementando interface `MessageSender` |
| `evaluation-service/evaluator.go` | Corrigido import `context` → `os` |
| `evaluation-service/go.mod` | Adicionada dependência `azure-sdk-for-go/sdk/messaging/azservicebus` |
| `analytics-service/app.py` | Refatorado completamente: dual-provider com funções separadas para AWS (SQS + DynamoDB) e Azure (Service Bus + Cosmos DB Table); seleção via `CLOUD_PROVIDER` |
| `analytics-service/requirements.txt` | Adicionados `azure-servicebus==7.12.1` e `azure-data-tables==12.5.0` |

---

## O que foi Criado

### Dockerfiles e Build

| Arquivo | Descrição |
|---|---|
| `auth-service/Dockerfile` | Multi-stage build: `golang:1.21-alpine` → `alpine:3.19` |
| `flag-service/Dockerfile` | Multi-stage build: `python:3.11-slim` (build + runtime) |
| `targeting-service/Dockerfile` | Multi-stage build: `python:3.11-slim` (build + runtime) |
| `evaluation-service/Dockerfile` | Multi-stage build: `golang:1.21-alpine` → `alpine:3.19` |
| `analytics-service/Dockerfile` | Multi-stage build: `python:3.11-slim` (build + runtime) |
| `*/.dockerignore` | Ignora `.git`, `__pycache__`, `.env`, `README.md`, etc. |

### Docker Compose

| Arquivo | Descrição |
|---|---|
| `docker-compose.yml` | Orquestra 9 containers: 2 PostgreSQL, 1 Redis, 1 LocalStack, 5 serviços de aplicação |

### Infraestrutura Local

| Arquivo | Descrição |
|---|---|
| `localstack/init-resources.sh` | Script que cria fila SQS (`evaluation-events`) e tabela DynamoDB (`EvaluationEvents`) no LocalStack |
| `scripts/init-postgres-apps.sql` | Cria tabela `flags` + trigger no `flags_db` |
| `scripts/init-targeting-db.sh` | Cria banco `targeting_db` + tabela `targeting_rules` + trigger |

### Abstração de Cloud Provider

| Arquivo | Descrição |
|---|---|
| `evaluation-service/queue.go` | Interface `MessageSender` com método `SendEvent(userID, flagName, result)` |
| `evaluation-service/servicebus.go` | `ServiceBusSender` — implementação Azure Service Bus |

### Terraform (Azure)

| Arquivo | Recursos |
|---|---|
| `terraform/providers.tf` | Provider `azurerm ~> 3.100` |
| `terraform/variables.tf` | Variáveis: subscription, location, SKUs, credenciais |
| `terraform/terraform.tfvars` | Valores configurados |
| `terraform/main.tf` | Resource Group `rg-togglemaster-prod` |
| `terraform/aks.tf` | ACR (Basic) + AKS (Standard_B2s, autoscale 1-4 nodes) |
| `terraform/postgresql.tf` | 3x PostgreSQL Flexible Server (B_Standard_B1ms, 32GB) em `eastus2` |
| `terraform/redis.tf` | Azure Cache for Redis (Basic C0) |
| `terraform/servicebus.tf` | Service Bus namespace (Basic) + queue `evaluation-events` |
| `terraform/cosmosdb.tf` | Cosmos DB (Table API) + tabela `EvaluationEvents` (400 RU) |
| `terraform/outputs.tf` | Connection strings, hostnames e endpoints |

### CI/CD

| Arquivo | Descrição |
|---|---|
| `.github/workflows/deploy.yml` | Pipeline GitHub Actions: build matrix (5 serviços), push ACR, deploy AKS com rollout automático |

### Kubernetes Manifests (estrutura por serviço)

Cada serviço possui seu próprio diretório em `k8s/` contendo todos os manifests necessários:

| Diretório | Conteúdo |
|---|---|
| `k8s/base/` | `namespaces.yaml` — 5 Namespaces segregados (1 por serviço) |
| `k8s/auth-service/` | secrets, configmap (SQL init), db-init-job, deployment+service, ingress — namespace `togglemaster-auth` |
| `k8s/flag-service/` | secrets, configmap (SQL init), db-init-job, deployment+service, ingress — namespace `togglemaster-flags` |
| `k8s/targeting-service/` | secrets, configmap (SQL init), db-init-job, deployment+service, ingress — namespace `togglemaster-targeting` |
| `k8s/evaluation-service/` | secrets, configmap, deployment+service, ingress, hpa — namespace `togglemaster-evaluation` |
| `k8s/analytics-service/` | secrets, configmap, deployment+service, ingress, hpa — namespace `togglemaster-analytics` |
| `k8s/load-test/` | namespace, configmap (script k6), job — namespace `togglemaster-loadtest` |
| `load-test/k6-load-test.js` | Script k6 com cenários smoke, ramp-up e stress (execução local) |

---

## Como Funciona

### Fluxo Principal

1. **Criar API Key** — `POST /auth/keys` (protegido por `MASTER_KEY`)
2. **Criar Flag** — `POST /flags/flags` (autenticado via `Authorization: <api-key>`)
3. **Criar Regra de Targeting** — `POST /targeting/rules` (autenticado)
4. **Avaliar Flag** — `GET /evaluate/evaluate?user_id=X&flag_name=Y`
   - O `evaluation-service` consulta o `flag-service` e o `targeting-service`
   - Resultado é cacheado no Redis
   - Evento é enviado assincronamente para a fila de mensagens
5. **Analytics** — O `analytics-service` consome da fila e persiste no banco NoSQL

### Abstração de Cloud Provider

A variável de ambiente `CLOUD_PROVIDER` controla qual implementação é usada:

| `CLOUD_PROVIDER` | Fila | NoSQL | Uso |
|---|---|---|---|
| `aws` (default) | AWS SQS (LocalStack) | AWS DynamoDB (LocalStack) | Desenvolvimento local |
| `azure` | Azure Service Bus | Cosmos DB (Table API) | Produção (AKS) |

Essa abstração existe no `evaluation-service` (interface `MessageSender` em Go) e no `analytics-service` (funções `init_aws()`/`init_azure()` em Python).

### Comunicação entre Serviços

- **evaluation-service → flag-service / targeting-service**: HTTP com header `Authorization` usando a `SERVICE_API_KEY` pré-configurada
- **evaluation-service → fila**: Assíncrono (goroutine)
- **fila → analytics-service**: Long-polling (SQS) ou receiver loop (Service Bus)

---

## Frente 1 — Docker Compose (Local)

### Subir o ambiente

```bash
docker compose up -d --build
```

### Containers

| Container | Imagem | Porta externa |
|---|---|---|
| `postgres-auth` | `postgres:15-alpine` | 5433 |
| `postgres-apps` | `postgres:15-alpine` | 5434 |
| `redis` | `redis:7-alpine` | 6379 |
| `localstack` | `localstack/localstack:latest` | 4566 |
| `auth-service` | build local | 8001 |
| `flag-service` | build local | 8002 |
| `targeting-service` | build local | 8003 |
| `evaluation-service` | build local | 8004 |
| `analytics-service` | build local | 8005 |

### Variáveis de Ambiente Importantes (Local)

- `CLOUD_PROVIDER` não é definido → default `aws` → usa LocalStack
- `AWS_ENDPOINT_URL=http://localstack:4566` → redireciona SDK da AWS para LocalStack
- `MASTER_KEY=master-key-local-dev`
- `SERVICE_API_KEY=tm_key_service_internal_dev`

### Parar o ambiente

```bash
docker compose down -v
```

---

## Frente 2 — Terraform (Azure)

### Recursos Provisionados

| Recurso | Nome | Região |
|---|---|---|
| Resource Group | `rg-togglemaster-prod` | eastus |
| Container Registry | `acrtogglemasterprod` | eastus |
| AKS Cluster | `aks-togglemaster-prod` | eastus |
| PostgreSQL (auth) | `pg-auth-togglemaster-prod` | eastus2 |
| PostgreSQL (flags) | `pg-flags-togglemaster-prod` | eastus2 |
| PostgreSQL (targeting) | `pg-targeting-togglemaster-prod` | eastus2 |
| Redis Cache | `redis-togglemaster-prod` | eastus |
| Service Bus | `sb-togglemaster-prod` | eastus |
| Cosmos DB | `cosmos-togglemaster-prod` | eastus |

> **Nota:** PostgreSQL usa `eastus2` porque `eastus` está com restrição de quota para PostgreSQL Flexible Server.

### Executar

```bash
cd terraform

# Login na Azure
az login

# Inicializar e aplicar
terraform init
terraform plan
terraform apply
```

### Outputs Importantes

```bash
terraform output aks_kube_config_command   # Comando para configurar kubectl
terraform output acr_login_server          # URL do registry
terraform output -json                     # Todos os outputs (connection strings sensíveis)
```

---

## Frente 3 — Kubernetes (AKS)

### Segregação por Namespaces

Cada microsserviço reside em seu próprio namespace, garantindo isolamento de recursos e segurança:

| Serviço | Namespace | Recursos Isolados |
|---|---|---|
| auth-service | `togglemaster-auth` | Secrets (DB), ConfigMap (SQL init), Deployment, Service, Ingress |
| flag-service | `togglemaster-flags` | Secrets (DB), ConfigMap (SQL init), Deployment, Service, Ingress |
| targeting-service | `togglemaster-targeting` | Secrets (DB), ConfigMap (SQL init), Deployment, Service, Ingress |
| evaluation-service | `togglemaster-evaluation` | Secrets (Redis, Service Bus, API Key), ConfigMap, Deployment, Service, Ingress, HPA |
| analytics-service | `togglemaster-analytics` | Secrets (Service Bus, Cosmos DB), ConfigMap, Deployment, Service, Ingress, HPA |

A comunicação entre serviços usa **FQDN cross-namespace**:
```
http://auth-service.togglemaster-auth.svc.cluster.local:8001
http://flag-service.togglemaster-flags.svc.cluster.local:8002
http://targeting-service.togglemaster-targeting.svc.cluster.local:8003
```

### Pré-deploy: Build e Push das Imagens

As imagens devem ser compiladas para `linux/amd64` (arquitetura dos nodes AKS):

```bash
# Login no ACR
az acr login --name acrtogglemasterprod

# Build e push de cada serviço
ACR=acrtogglemasterprod.azurecr.io
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  docker buildx build --platform linux/amd64 -t $ACR/$svc:latest ./$svc --push
done
```

### Deploy dos Manifests

```bash
# Configurar kubectl
az aks get-credentials --resource-group rg-togglemaster-prod --name aks-togglemaster-prod

# Instalar NGINX Ingress Controller
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.9.6/deploy/static/provider/cloud/deploy.yaml

# Instalar Metrics Server (necessário para HPA)
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# 1. Criar namespaces
kubectl apply -f k8s/base/namespaces.yaml

# 2. Deploy de cada serviço (aplica todo o diretório de uma vez)
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  echo "Deploying $svc..."
  kubectl apply -f k8s/$svc/
done

# 3. Aguardar jobs de init completarem
kubectl get jobs -n togglemaster-auth -w
kubectl get jobs -n togglemaster-flags -w
kubectl get jobs -n togglemaster-targeting -w
```

### Características do Deploy

- **Namespaces**: 5 namespaces isolados (1 por serviço)
- **Replicas**: 2 por serviço (10 pods total)
- **HPA**: `evaluation-service` e `analytics-service` escalam de 2 a 10 replicas (70% CPU)
- **Probes**: Readiness (5s initial, 10s period) e Liveness (10s initial, 15s period) em `/health`
- **Resources**: requests 100m CPU / 64Mi RAM; limits 250-500m CPU / 128-256Mi RAM
- **Ingress**: 1 recurso Ingress NGINX por namespace (merge automático pelo controller)
- **Secrets**: segregados — cada namespace contém apenas os secrets necessários para seu serviço

### Obter o IP Externo

```bash
kubectl get svc -n ingress-nginx ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

---

## CI/CD — GitHub Actions

Pipeline automatizado que faz build das imagens, push para o ACR e deploy no AKS a cada push na branch `main`.

### Arquivo

`.github/workflows/deploy.yml`

### Jobs

| Job | Descrição |
|---|---|
| **build-and-push** | Build paralelo (matrix) dos 5 serviços com `docker build --platform linux/amd64`. Push para ACR com tags `latest` e SHA do commit. |
| **deploy** | Obtém credenciais AKS, aplica namespaces, Secrets (via GitHub Secrets), aplica cada diretório `k8s/<service>/`, atualiza tags das imagens para SHA atual por namespace, aguarda rollout e verifica health. |

### Triggers

- **Push na branch `main`** — execução automática
- **`workflow_dispatch`** — execução manual pelo GitHub UI

### GitHub Secrets Necessários

Configurar em **Settings → Secrets and variables → Actions** no repositório:

| Secret | Descrição | Exemplo |
|---|---|---|
| `AZURE_CREDENTIALS` | JSON do Service Principal Azure | Gerado via `az ad sp create-for-rbac` |
| `DB_AUTH_URL` | Connection string PostgreSQL (auth) | `postgres://user:pass@host:5432/auth_db?sslmode=require` |
| `DB_FLAGS_URL` | Connection string PostgreSQL (flags) | `postgres://user:pass@host:5432/flags_db?sslmode=require` |
| `DB_TARGETING_URL` | Connection string PostgreSQL (targeting) | `postgres://user:pass@host:5432/targeting_db?sslmode=require` |
| `REDIS_URL` | Connection string Redis | `rediss://:key@host:6380/0` |
| `SERVICEBUS_CONNECTION_STRING` | Connection string Azure Service Bus | `Endpoint=sb://...` |
| `COSMOSDB_CONNECTION_STRING` | Connection string Cosmos DB | `DefaultEndpointsProtocol=https;...` |
| `MASTER_KEY` | Chave mestre para auth-service | Qualquer string segura |
| `SERVICE_API_KEY` | API Key para comunicação entre serviços | Deve ter hash SHA256 no banco auth |

### Criar o Service Principal

```bash
az ad sp create-for-rbac \
  --name "github-actions-togglemaster" \
  --role contributor \
  --scopes /subscriptions/<SUBSCRIPTION_ID>/resourceGroups/rg-togglemaster-prod \
  --sdk-auth
```

Copie o JSON resultante e salve como secret `AZURE_CREDENTIALS` no GitHub.

---

## Validações e Testes

### Validação Local (Docker Compose)

#### 1. Subir e Verificar Containers

```bash
docker compose up -d --build
docker compose ps
```

Resultado esperado — todos os 9 containers `Up (healthy)`:
```
NAME                                         STATUS                   PORTS
fiap-tech-challenge-2-analytics-service-1    Up (healthy)             0.0.0.0:8005->8005/tcp
fiap-tech-challenge-2-auth-service-1         Up (healthy)             0.0.0.0:8001->8001/tcp
fiap-tech-challenge-2-evaluation-service-1   Up (healthy)             0.0.0.0:8004->8004/tcp
fiap-tech-challenge-2-flag-service-1         Up (healthy)             0.0.0.0:8002->8002/tcp
fiap-tech-challenge-2-localstack-1           Up (healthy)             0.0.0.0:4566->4566/tcp
fiap-tech-challenge-2-postgres-apps-1        Up (healthy)             0.0.0.0:5434->5432/tcp
fiap-tech-challenge-2-postgres-auth-1        Up (healthy)             0.0.0.0:5433->5432/tcp
fiap-tech-challenge-2-redis-1                Up (healthy)             0.0.0.0:6379->6379/tcp
fiap-tech-challenge-2-targeting-service-1    Up (healthy)             0.0.0.0:8003->8003/tcp
```

#### 2. Health Check

```bash
for svc in 8001 8002 8003 8004 8005; do
  echo "Port $svc: $(curl -s http://localhost:$svc/health)"
done
```

Resultado esperado:
```
Port 8001: {"status":"ok"}
Port 8002: {"status":"ok"}
Port 8003: {"status":"ok"}
Port 8004: {"status":"ok"}
Port 8005: {"status":"ok"}
```

#### 3. Teste E2E

> No Docker Compose o acesso é direto por porta, sem prefixo de rota.

```bash
# 1) Criar uma feature flag
curl -s -X POST http://localhost:8002/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"name":"test-checkout","description":"Teste do fluxo de checkout","is_enabled":true}'
```

Resultado esperado:
```json
{
    "id": 1,
    "name": "test-checkout",
    "description": "Teste do fluxo de checkout",
    "is_enabled": true,
    "created_at": "...",
    "updated_at": "..."
}
```

```bash
# 2) Criar regra de targeting (100% dos usuários)
curl -s -X POST http://localhost:8003/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"flag_name":"test-checkout","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}'
```

Resultado esperado:
```json
{
    "id": 1,
    "flag_name": "test-checkout",
    "is_enabled": true,
    "rules": {"type": "PERCENTAGE", "value": 100},
    "created_at": "...",
    "updated_at": "..."
}
```

```bash
# 3) Avaliar a flag para um usuário
curl -s "http://localhost:8004/evaluate?user_id=user-123&flag_name=test-checkout"
```

Resultado esperado:
```json
{"flag_name": "test-checkout", "user_id": "user-123", "result": true}
```

#### 4. Verificar Pipeline Assíncrona (SQS → DynamoDB via LocalStack)

```bash
# Aguardar ~3s após a avaliação e consultar o DynamoDB
docker exec fiap-tech-challenge-2-localstack-1 \
  awslocal dynamodb scan \
  --table-name EvaluationEvents \
  --region us-east-1
```

Resultado esperado:
```json
{
    "Items": [
        {
            "result": {"BOOL": true},
            "event_id": {"S": "<uuid>"},
            "user_id": {"S": "user-123"},
            "flag_name": {"S": "test-checkout"},
            "timestamp": {"S": "2026-03-12T00:17:54.167Z"}
        }
    ],
    "Count": 1,
    "ScannedCount": 1
}
```

Isso confirma que o fluxo completo funcionou:
1. `evaluation-service` avaliou a flag
2. Evento foi enviado assincronamente para fila SQS (LocalStack)
3. `analytics-service` consumiu da fila e persistiu no DynamoDB

---

### Validação Azure (Terraform + AKS)

#### 1. Verificar Terraform

```bash
cd terraform
terraform plan  # Deve mostrar "No changes"
```

Resultado esperado: `No changes. Your infrastructure matches the configuration.`

#### 2. Verificar Cluster e Pods

```bash
# Nodes do cluster
kubectl get nodes

# Pods de todos os namespaces da aplicação
for ns in togglemaster-auth togglemaster-flags togglemaster-targeting togglemaster-evaluation togglemaster-analytics; do
  echo "=== $ns ==="
  kubectl get pods -n $ns
done
```

Resultado esperado: 2 nodes `Ready` + 10 pods `Running` (2 por namespace, 1/1 Ready) + 3 jobs `Completed`.

#### 3. Health Check

```bash
INGRESS_IP=$(kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

for svc in auth flags targeting evaluate analytics; do
  echo "$svc: $(curl -s http://$INGRESS_IP/$svc/health)"
done
```

Resultado esperado — todos retornam `{"status":"ok"}`.

#### 4. Teste E2E

> No AKS os endpoints possuem prefixo de rota (`/auth/`, `/flags/`, `/targeting/`, `/evaluate/`, `/analytics/`) pois passam pelo Ingress NGINX com rewrite.

```bash
INGRESS_IP=$(kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
BASE=http://$INGRESS_IP

# 1) Criar flag
curl -s -X POST $BASE/flags/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"name":"test-checkout","description":"Teste do fluxo de checkout","is_enabled":true}'

# 2) Criar regra de targeting
curl -s -X POST $BASE/targeting/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"flag_name":"test-checkout","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}'

# 3) Avaliar flag
curl -s "$BASE/evaluate/evaluate?user_id=user-123&flag_name=test-checkout"
```

Resultado esperado (mesmos do Docker Compose).

#### 5. Verificar Pipeline Assíncrona (Service Bus → Cosmos DB)

```bash
kubectl logs -n togglemaster-analytics deployment/analytics-service | grep "salvo"
```

Saída esperada:
```
Evento <uuid> (Flag: test-checkout) salvo no Cosmos DB Table.
```

#### 6. Verificar HPA

```bash
kubectl get hpa -n togglemaster-evaluation
kubectl get hpa -n togglemaster-analytics
```

Resultado esperado:
```
NAME                     REFERENCE                       TARGETS         MINPODS   MAXPODS   REPLICAS
evaluation-service-hpa   Deployment/evaluation-service   <cpu>/70%       2         10        2
analytics-service-hpa    Deployment/analytics-service    <cpu>/70%       2         10        2
```

---

## Teste de Carga — k6

Utilizamos o [k6](https://k6.io/) (Grafana) para validar a escalabilidade da plataforma, especialmente o `evaluation-service` que possui HPA configurado.

### Cenários

| Cenário | Descrição | VUs Máx | Duração |
|---------|----------|---------|--------|
| **Smoke** | Validação básica com carga mínima | 5 | 30s |
| **Ramp-up** | Carga crescente para observar autoscaling (HPA) | 200 | 6min |
| **Stress** | Pico de 300 VUs simultâneos | 300 | 3min |

### Thresholds (critérios de sucesso)

- **p(95) latência < 2s** para todas as requests
- **< 5% de falhas** HTTP
- **p(99) latência do /evaluate < 3s**
- **< 10% de erros** no endpoint /evaluate

### Execução Local

```bash
# Instalar k6 (macOS)
brew install k6

# Executar contra o Ingress (substituir IP)
k6 run \
  -e BASE_URL=http://<INGRESS_EXTERNAL_IP> \
  -e API_KEY=tm_key_service_internal_dev \
  load-test/k6-load-test.js
```

### Execução no Cluster (K8s Job)

```bash
# Aplicar o Job do k6 no cluster
kubectl apply -f k8s/load-test/

# Acompanhar os logs do teste
kubectl logs -f job/k6-load-test -n togglemaster-loadtest

# Limpar após o teste
kubectl delete -f k8s/load-test/
```

### Observando o HPA durante o teste

```bash
# Em terminais separados:
kubectl get hpa -n togglemaster-evaluation -w
kubectl get pods -n togglemaster-evaluation -w
```

O HPA deve escalar o evaluation-service de 2 para até 10 réplicas conforme a CPU aumenta, e reduzir gradualmente após o fim do teste.
