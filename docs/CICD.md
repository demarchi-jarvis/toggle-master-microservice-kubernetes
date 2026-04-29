# CI/CD — ToggleMaster

Pipeline completo de build, push e deploy via GitHub Actions.

---

## Visão geral

```
Push na branch main
        │
        ▼
┌───────────────────┐
│  build-and-push   │  Paralelo para 5 serviços via matrix
│                   │  docker build --platform linux/amd64
│                   │  Push ACR: :sha + :latest
└────────┬──────────┘
         │ needs: build-and-push
         ▼
┌───────────────────┐
│     deploy        │  Sequencial
│                   │  1. AKS credentials
│                   │  2. Apply namespaces
│                   │  3. Apply secrets (do GitHub Secrets)
│                   │  4. kubectl apply k8s/<svc>/
│                   │  5. kubectl set image → SHA
│                   │  6. kubectl rollout status --timeout=120s
│                   │  7. Verificar pods/HPA/Ingress
└───────────────────┘
```

**Triggers:**
- `push` na branch `main`
- `workflow_dispatch` (execução manual pelo GitHub UI)

---

## Job 1: build-and-push

### Matrix strategy

O build roda em paralelo para os 5 serviços:
```yaml
matrix:
  service:
    - auth-service
    - flag-service
    - targeting-service
    - evaluation-service
    - analytics-service
```

Cada job de matrix executa independentemente em um runner `ubuntu-latest`.

### Steps

1. **Checkout** — `actions/checkout@v4`
2. **Login Azure** — `azure/login@v2` com `secrets.AZURE_CREDENTIALS`
3. **Login ACR** — `az acr login --name acrtogglemasterprod`
4. **Build & Push** — dois tags por imagem:
   - `acrtogglemasterprod.azurecr.io/<service>:<github.sha>` — identificador imutável do commit
   - `acrtogglemasterprod.azurecr.io/<service>:latest` — tag mutável para referência

```bash
docker build --platform linux/amd64 \
  -t $IMAGE_SHA \
  -t $IMAGE_LATEST \
  ./<service>
docker push $IMAGE_SHA
docker push $IMAGE_LATEST
```

**Por que `linux/amd64`?** Os nodes do AKS rodam em arquitetura x86_64. Sem essa flag, um build no Mac (ARM/M1/M2) geraria imagens incompatíveis.

---

## Job 2: deploy

### Mapeamento serviço → namespace

```
auth-service      → togglemaster-auth
flag-service      → togglemaster-flags
targeting-service → togglemaster-targeting
evaluation-service → togglemaster-evaluation
analytics-service → togglemaster-analytics
```

### Steps detalhados

#### 1. AKS credentials
```bash
az aks get-credentials \
  --resource-group rg-togglemaster-prod \
  --name aks-togglemaster-prod \
  --overwrite-existing
```

#### 2. Apply namespaces
```bash
kubectl apply -f k8s/base/namespaces.yaml
```
Cria os 5 namespaces se não existirem (idempotente).

#### 3. Apply Secrets (inline a partir do GitHub Secrets)

Os Secrets são criados via heredoc diretamente no step, nunca commitados com valores reais:

```yaml
kubectl apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: db-secrets
  namespace: togglemaster-auth
type: Opaque
stringData:
  auth-database-url: "${{ secrets.DB_AUTH_URL }}"
EOF
```

Repetido para cada namespace com seus respectivos secrets.

#### 4. Deploy de todos os serviços
```bash
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/$svc/
done
```
Aplica todos os manifests de cada diretório (secrets sobrescritos pelo step anterior, mas os de `k8s/*/secrets.yaml` têm `REPLACE_WITH_*` — a ordem garante que os reais já foram aplicados).

#### 5. Atualizar tags das imagens para o SHA do commit
```bash
kubectl set image deployment/auth-service \
  auth-service=acrtogglemasterprod.azurecr.io/auth-service:<sha> \
  -n togglemaster-auth
```
Garante que o deploy usa exatamente o commit que disparou o pipeline, não `:latest`.

#### 6. Aguardar rollout
```bash
kubectl rollout status deployment/<service> \
  -n <namespace> \
  --timeout=120s
```
Falha o pipeline se algum serviço não subir em 2 minutos.

#### 7. Verificar saúde
Exibe pods, HPA e Ingress de todos os namespaces. Apenas informativo — não falha o pipeline.

---

## GitHub Secrets necessários

Configurar em **Settings → Secrets and variables → Actions** do repositório:

| Secret | Descrição | Exemplo de valor |
|--------|-----------|-----------------|
| `AZURE_CREDENTIALS` | JSON do Service Principal | `{"clientId":"...","clientSecret":"...","subscriptionId":"...","tenantId":"..."}` |
| `DB_AUTH_URL` | Connection string PostgreSQL auth | `postgres://pgadmin:senha@pg-auth-....postgres.database.azure.com:5432/auth_db?sslmode=require` |
| `DB_FLAGS_URL` | Connection string PostgreSQL flags | `postgres://pgadmin:senha@pg-flags-....postgres.database.azure.com:5432/flags_db?sslmode=require` |
| `DB_TARGETING_URL` | Connection string PostgreSQL targeting | `postgres://pgadmin:senha@pg-targeting-....postgres.database.azure.com:5432/targeting_db?sslmode=require` |
| `REDIS_URL` | Connection string Redis | `redis://:chave@redis-togglemaster-prod.redis.cache.windows.net:6379` |
| `SERVICEBUS_CONNECTION_STRING` | Connection string Service Bus | `Endpoint=sb://sb-togglemaster-prod.servicebus.windows.net/;SharedAccessKeyName=...` |
| `COSMOSDB_CONNECTION_STRING` | Connection string Cosmos DB Table API | `DefaultEndpointsProtocol=https;AccountName=cosmos-...;AccountKey=...;TableEndpoint=...` |
| `MASTER_KEY` | Master key do auth-service | Qualquer string segura (min 32 chars recomendado) |
| `SERVICE_API_KEY` | API key para comunicação entre serviços | Deve ter hash SHA-256 correspondente no banco |

### Criar Service Principal

```bash
az ad sp create-for-rbac \
  --name "github-actions-togglemaster" \
  --role contributor \
  --scopes /subscriptions/<SUBSCRIPTION_ID>/resourceGroups/rg-togglemaster-prod \
  --sdk-auth
```

Copiar o JSON completo como valor do secret `AZURE_CREDENTIALS`.

---

## Variáveis de ambiente do workflow

```yaml
env:
  ACR_NAME: acrtogglemasterprod
  ACR_LOGIN_SERVER: acrtogglemasterprod.azurecr.io
  AKS_CLUSTER: aks-togglemaster-prod
  AKS_RESOURCE_GROUP: rg-togglemaster-prod
```

---

## Fluxo de atualização de um serviço

```
1. Developer faz commit e push na branch main
2. GitHub Actions dispara automaticamente
3. Build paralelo: ~3-5 min
4. Deploy sequencial: ~5-8 min
5. Total: ~8-13 min do push ao serviço rodando em produção
```

**Rollback:** para reverter, basta re-executar o pipeline com o SHA anterior via `workflow_dispatch`, ou usar:
```bash
kubectl rollout undo deployment/<service> -n <namespace>
```

---

## Troubleshooting do pipeline

| Problema | Causa provável | Solução |
|----------|---------------|---------|
| `az acr login` falha | Service Principal sem permissão no ACR | Verificar role assignment do SP |
| `kubectl apply` falha | Namespace não existe ou kubeconfig errado | Checar step de namespaces e credenciais AKS |
| `rollout status` timeout | Imagem com erro, probe falhando, secret errado | `kubectl describe pod -n <ns>` para ver eventos |
| Serviço crashlooping | Variável de ambiente faltando | `kubectl logs -n <ns> <pod>` para ver o erro |
| HPA não escala | Metrics Server não instalado | `kubectl apply -f https://...metrics-server...` |
