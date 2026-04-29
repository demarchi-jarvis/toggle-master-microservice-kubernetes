# Infraestrutura — ToggleMaster

Documentação completa de Docker Compose (local), Terraform (Azure) e Kubernetes (AKS).

---

## Docker Compose — Ambiente Local

### Visão geral dos containers

| Container | Imagem | Porta externa | Função |
|-----------|--------|--------------|--------|
| `postgres-auth` | `postgres:15-alpine` | 5433 | Banco exclusivo do auth-service (`auth_db`) |
| `postgres-apps` | `postgres:15-alpine` | 5434 | Banco compartilhado flag + targeting (`flags_db`, `targeting_db`) |
| `redis` | `redis:7-alpine` | 6379 | Cache de avaliação do evaluation-service |
| `localstack` | `localstack/localstack:latest` | 4566 | Emulação de AWS SQS + DynamoDB |
| `auth-service` | build local | 8001 | Autenticação |
| `flag-service` | build local | 8002 | CRUD de flags |
| `targeting-service` | build local | 8003 | CRUD de regras |
| `evaluation-service` | build local | 8004 | Avaliação de flags |
| `analytics-service` | build local | 8005 | Consumo de eventos |

### Ordem de inicialização (via `depends_on` + `condition: service_healthy`)

```
postgres-auth (healthy)
    └── auth-service (healthy)
            └── flag-service (healthy)
            └── targeting-service (healthy)

postgres-apps (healthy)
    └── flag-service
    └── targeting-service

redis (healthy)
    └── evaluation-service (healthy)

localstack (healthy)
    └── evaluation-service
    └── analytics-service
```

### Volumes persistentes

| Volume | Container | Dados |
|--------|-----------|-------|
| `postgres-auth-data` | postgres-auth | Schema e dados de auth_db |
| `postgres-apps-data` | postgres-apps | Schema e dados de flags_db e targeting_db |
| `redis-data` | redis | Dados do cache (optional persistence) |
| `localstack-data` | localstack | Filas e tabelas LocalStack |

### Inicialização dos bancos

**postgres-auth** — monta `auth-service/db/init.sql` em `/docker-entrypoint-initdb.d/init.sql`:
- Cria tabela `api_keys`
- Insere a chave interna pré-seedada

**postgres-apps** — monta dois scripts em `/docker-entrypoint-initdb.d/`:
1. `scripts/init-postgres-apps.sql` → cria tabela `flags` + trigger em `flags_db` (banco default)
2. `scripts/init-targeting-db.sh` → cria banco `targeting_db`, tabela `targeting_rules` + trigger

**LocalStack** — monta `localstack/init-resources.sh` em `/etc/localstack/init/ready.d/`:
- Cria SQS queue `evaluation-events`
- Cria DynamoDB table `EvaluationEvents` com `event_id` como partition key

### Variáveis de ambiente por serviço (local)

**auth-service:**
```
PORT=8001
DATABASE_URL=postgres://auth_user:auth_pass@postgres-auth:5432/auth_db?sslmode=disable
MASTER_KEY=master-key-local-dev
```

**flag-service:**
```
PORT=8002
DATABASE_URL=postgres://apps_user:apps_pass@postgres-apps:5432/flags_db
AUTH_SERVICE_URL=http://auth-service:8001
```

**targeting-service:**
```
PORT=8003
DATABASE_URL=postgres://apps_user:apps_pass@postgres-apps:5432/targeting_db
AUTH_SERVICE_URL=http://auth-service:8001
```

**evaluation-service:**
```
PORT=8004
REDIS_URL=redis://redis:6379
FLAG_SERVICE_URL=http://flag-service:8002
TARGETING_SERVICE_URL=http://targeting-service:8003
SERVICE_API_KEY=tm_key_service_internal_dev
AWS_REGION=us-east-1
AWS_SQS_URL=http://localstack:4566/000000000000/evaluation-events
AWS_ENDPOINT_URL=http://localstack:4566
AWS_ACCESS_KEY_ID=test
AWS_SECRET_ACCESS_KEY=test
```

**analytics-service:**
```
PORT=8005
AWS_REGION=us-east-1
AWS_SQS_URL=http://localstack:4566/000000000000/evaluation-events
AWS_DYNAMODB_TABLE=EvaluationEvents
AWS_ENDPOINT_URL=http://localstack:4566
AWS_ACCESS_KEY_ID=test
AWS_SECRET_ACCESS_KEY=test
```

### Healthchecks

| Container | Comando | Interval | Timeout | Retries |
|-----------|---------|----------|---------|---------|
| postgres-auth/apps | `pg_isready -U <user> -d <db>` | 5s | 5s | 5 |
| redis | `redis-cli ping` | 5s | 5s | 5 |
| localstack | `curl -f http://localhost:4566/_localstack/health` | 10s | 5s | 5 |
| auth-service | `wget -qO- http://localhost:8001/health` | 10s | 5s | 5 |
| flag/targeting-service | `python -c "urllib.request.urlopen(...)"` | 10s | 5s | 5 |
| evaluation-service | `wget -qO- http://localhost:8004/health` | 10s | 5s | 5 |
| analytics-service | `python -c "urllib.request.urlopen(...)"` | 10s | 5s | 5 |

### Comandos úteis

```bash
# Subir tudo
docker compose up -d --build

# Ver status
docker compose ps

# Logs de um serviço
docker compose logs -f evaluation-service

# Verificar saúde
for p in 8001 8002 8003 8004 8005; do
  echo "Porta $p: $(curl -s http://localhost:$p/health)"
done

# Inspecionar DynamoDB local
docker exec toggle-master-microservice-kubernetes-localstack-1 \
  awslocal dynamodb scan --table-name EvaluationEvents --region us-east-1

# Limpar tudo (inclusive volumes)
docker compose down -v
```

---

## Terraform — Infraestrutura Azure

### Arquivo por recurso

| Arquivo | Recurso |
|---------|---------|
| `providers.tf` | Provider `azurerm ~> 3.100` |
| `variables.tf` | Declaração de todas as variáveis |
| `main.tf` | `locals` (prefix, tags) + Resource Group |
| `aks.tf` | ACR + AKS Cluster + Role Assignment |
| `postgresql.tf` | 3x PostgreSQL Flexible Server + databases + firewall rules |
| `redis.tf` | Azure Cache for Redis |
| `servicebus.tf` | Service Bus Namespace + Queue |
| `cosmosdb.tf` | Cosmos DB Account (Table API) + Table |
| `outputs.tf` | Connection strings e endpoints |

### Recursos e configurações

**Resource Group:** `rg-togglemaster-prod` (eastus)

**ACR:** `acrtogglemasterprod`
- SKU: Basic
- Admin habilitado (necessário para o AKS pull via role assignment)
- Nome sem hífens (limitação do Azure)

**AKS:** `aks-togglemaster-prod`
- VM: Standard_B2s
- Autoscaling: min=1, max=4 nodes
- Network: Azure CNI + Calico (network policy)
- Identity: SystemAssigned
- Permissão AcrPull concedida automaticamente ao kubelet identity

**PostgreSQL (3 instâncias — eastus2):**

| Instância | Nome | Zone | Banco |
|-----------|------|------|-------|
| auth | `pg-auth-togglemaster-prod` | 3 | `auth_db` |
| flags | `pg-flags-togglemaster-prod` | 1 | `flags_db` |
| targeting | `pg-targeting-togglemaster-prod` | 1 | `targeting_db` |

Configuração comum: v15, B_Standard_B1ms, 32GB, backup 7 dias, sem geo-redundância, acesso público com firewall `0.0.0.0/0.0.0.0` (Azure Services).

**Por que eastus2?** `eastus` tem restrição de quota para PostgreSQL Flexible Server.

**Redis:** `redis-togglemaster-prod`
- SKU: Basic C0 (mínimo)
- Porta não-SSL habilitada (6379)
- TLS mínimo: 1.2
- Eastus

**Service Bus:** `sb-togglemaster-prod`
- SKU: Basic (sem topics, apenas queues)
- Queue `evaluation-events`: max_delivery=10, lock_duration=30s, max_size=1024MB
- Eastus

**Cosmos DB:** `cosmos-togglemaster-prod`
- Kind: GlobalDocumentDB + capability `EnableTable`
- Consistency: Session
- Geo-location: eastus (failover priority 0)
- Table `EvaluationEvents`: 400 RU provisionados

### Executar Terraform

```bash
cd terraform

# Login Azure
az login
az account set --subscription "<SUBSCRIPTION_ID>"

# Inicializar
terraform init

# Ver o que será criado
terraform plan

# Aplicar
terraform apply

# Ver outputs (conexão strings ficam em sensitive outputs)
terraform output aks_kube_config_command
terraform output -json  # inclui outputs sensitive
```

### Variáveis obrigatórias (sem default)

| Variável | Tipo | Descrição |
|----------|------|-----------|
| `subscription_id` | string | Azure Subscription ID |
| `postgres_admin_password` | string (sensitive) | Senha do PostgreSQL |

### Outputs importantes

| Output | Descrição |
|--------|-----------|
| `aks_kube_config_command` | Comando para configurar kubectl |
| `acr_login_server` | URL do registry (ex: `acrtogglemasterprod.azurecr.io`) |
| `postgres_auth_connection_string` | Connection string completa (sensitive) |
| `postgres_flags_connection_string` | Connection string completa (sensitive) |
| `postgres_targeting_connection_string` | Connection string completa (sensitive) |
| `redis_connection_string` | Connection string Redis (sensitive) |
| `servicebus_connection_string` | Connection string Service Bus (sensitive) |
| `cosmosdb_connection_string` | Connection string Cosmos DB Table API (sensitive) |

---

## Kubernetes — AKS

### Estrutura de namespaces

```
togglemaster-auth        → auth-service
togglemaster-flags       → flag-service
togglemaster-targeting   → targeting-service
togglemaster-evaluation  → evaluation-service
togglemaster-analytics   → analytics-service
togglemaster-loadtest    → k6 load test job
```

### Padrão de manifests por serviço

```
k8s/<service>/
  secrets.yaml      — credenciais (valores REPLACE_WITH_* em dev, sobrescritos pelo CI)
  configmap.yaml    — config não-sensível; auth/flag/targeting embute SQL de init
  db-init-job.yaml  — Job psql que inicializa o banco (backoffLimit: 3)
  deployment.yaml   — Deployment 2 replicas + Service ClusterIP
  ingress.yaml      — NGINX Ingress com rewrite
  hpa.yaml          — (só evaluation + analytics) min=2 max=10 CPU 70%
```

### Deployment — configuração padrão

```yaml
replicas: 2
resources:
  requests: { cpu: 100m, memory: 64Mi }
  limits:
    auth/flag/targeting:  { cpu: 250m, memory: 128Mi }
    evaluation/analytics: { cpu: 500m, memory: 256Mi }
readinessProbe:
  httpGet: { path: /health, port: <service-port> }
  initialDelaySeconds: 5
  periodSeconds: 10
livenessProbe:
  httpGet: { path: /health, port: <service-port> }
  initialDelaySeconds: 10
  periodSeconds: 15
```

### Ingress — padrão de roteamento

```yaml
annotations:
  nginx.ingress.kubernetes.io/rewrite-target: /$2
rules:
  - http:
      paths:
        - path: /auth(/|$)(.*)       # → auth-service:8001
        - path: /flags(/|$)(.*)      # → flag-service:8002
        - path: /targeting(/|$)(.*)  # → targeting-service:8003
        - path: /evaluate(/|$)(.*)   # → evaluation-service:8004
        - path: /analytics(/|$)(.*)  # → analytics-service:8005
```

O `rewrite-target: /$2` remove o prefixo do path. Ex: `/flags/flags` → `/flags` dentro do container.

### HPA — Horizontal Pod Autoscaler

Aplicado em evaluation-service e analytics-service:

```yaml
minReplicas: 2
maxReplicas: 10
metrics:
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 70
```

Requer Metrics Server instalado no cluster.

### ConfigMaps por serviço

**auth-service** (`db-init-auth`):
```yaml
data:
  init.sql: |   # SQL de criação de tabela + seed da service key
```

**evaluation-service** (`app-config`):
```yaml
data:
  cloud-provider: "azure"
  servicebus-queue-name: "evaluation-events"
```

**analytics-service** (`app-config`):
```yaml
data:
  cloud-provider: "azure"
  servicebus-queue-name: "evaluation-events"
  cosmosdb-table-name: "EvaluationEvents"
```

### Secrets por namespace

| Namespace | Secret name | Chaves |
|-----------|-------------|--------|
| togglemaster-auth | `db-secrets` | `auth-database-url` |
| togglemaster-auth | `app-secrets` | `master-key` |
| togglemaster-flags | `db-secrets` | `flags-database-url` |
| togglemaster-targeting | `db-secrets` | `targeting-database-url` |
| togglemaster-evaluation | `redis-secrets` | `redis-url` |
| togglemaster-evaluation | `azure-secrets` | `servicebus-connection-string` |
| togglemaster-evaluation | `app-secrets` | `service-api-key` |
| togglemaster-analytics | `azure-secrets` | `servicebus-connection-string`, `cosmosdb-connection-string` |

### Inicialização dos bancos (K8s Jobs)

Os Jobs de init de banco são `batch/v1` com `restartPolicy: Never`:

```yaml
command: ["/bin/sh", "-c", "psql \"$DATABASE_URL\" -f /sql/init.sql"]
image: postgres:15-alpine
```

O SQL vem de um ConfigMap montado como volume. Após o Job completar (`Completed`), o Deployment pode subir normalmente.

```bash
# Verificar conclusão dos jobs
kubectl get jobs -n togglemaster-auth
kubectl get jobs -n togglemaster-flags
kubectl get jobs -n togglemaster-targeting
```

### Deploy manual (sem CI/CD)

```bash
# 1. Build e push para ACR
az acr login --name acrtogglemasterprod
ACR=acrtogglemasterprod.azurecr.io
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  docker buildx build --platform linux/amd64 -t $ACR/$svc:latest ./$svc --push
done

# 2. Configurar kubectl
az aks get-credentials --resource-group rg-togglemaster-prod --name aks-togglemaster-prod

# 3. Instalar Ingress Controller (uma única vez)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.9.6/deploy/static/provider/cloud/deploy.yaml

# 4. Instalar Metrics Server (uma única vez, necessário para HPA)
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# 5. Criar namespaces
kubectl apply -f k8s/base/namespaces.yaml

# 6. Deploy de cada serviço
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/$svc/
done

# 7. Aguardar Jobs de init
kubectl get jobs -n togglemaster-auth -w

# 8. Verificar pods
kubectl get pods -A | grep togglemaster

# 9. Obter IP externo
kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

---

## Load Test — k6

### Script local (`load-test/k6-load-test.js`)

3 cenários encadeados:

| Cenário | VUs | Duração | Início |
|---------|-----|---------|--------|
| smoke | 5 constante | 30s | 0s |
| ramp_up | 0→50→100→200→0 | 6min | 30s |
| stress | 0→300→300→0 | 3min | 7min |

**Thresholds (critérios de aprovação):**
- `http_req_duration` p95 < 2000ms
- `http_req_failed` < 5%
- `evaluate_errors` < 10%
- `evaluate_latency` p99 < 3000ms

**Setup:** cria flag `load-test-flag` + regra 100%
**Default VU:** health checks + listar flags + avaliar flag para `user-{VU}-{ITER}`
**Teardown:** remove flag e regra criadas

### Executar localmente

```bash
# Instalar k6
brew install k6  # macOS

# Executar contra AKS
k6 run \
  -e BASE_URL=http://<INGRESS_IP> \
  -e API_KEY=tm_key_service_internal_dev \
  load-test/k6-load-test.js
```

### K8s Job (`k8s/load-test/`)

```bash
# Aplicar o job
kubectl apply -f k8s/load-test/

# Acompanhar
kubectl logs -f job/k6-load-test -n togglemaster-loadtest

# Observar HPA durante o teste
kubectl get hpa -n togglemaster-evaluation -w

# Limpar após o teste
kubectl delete -f k8s/load-test/
```

O Job usa `grafana/k6:latest` com o script montado de um ConfigMap. O BASE_URL aponta para o Ingress interno: `http://ingress-nginx-controller.ingress-nginx.svc.cluster.local`.
