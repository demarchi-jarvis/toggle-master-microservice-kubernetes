# Arquitetura — ToggleMaster

## Visão geral

ToggleMaster é um sistema de Feature Flags composto por **5 microsserviços** com responsabilidades bem delimitadas. O sistema opera em dois ambientes:

- **Local (Docker Compose):** 9 containers, fila e NoSQL emulados via LocalStack
- **Produção (AKS/Azure):** Azure Service Bus + Cosmos DB, PostgreSQL Flexible, Redis Cache, AKS com autoscaling

---

## Diagrama de arquitetura

```
┌────────────────────────────────────────────────────────────────┐
│                         CLIENTE HTTP                           │
└───────────────────────────┬────────────────────────────────────┘
                            │
                            ▼
┌────────────────────────────────────────────────────────────────┐
│              NGINX Ingress Controller (AKS)                    │
│   /auth/*  /flags/*  /targeting/*  /evaluate/*  /analytics/*  │
└──┬─────────┬──────────┬────────────┬────────────┬─────────────┘
   │         │          │            │            │
   ▼         ▼          ▼            ▼            ▼
┌──────┐ ┌──────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐
│ auth │ │ flag │ │targeting │ │evaluation│ │analytics │
│ :8001│ │ :8002│ │  :8003   │ │  :8004   │ │  :8005   │
│  Go  │ │ Py   │ │   Py     │ │    Go    │ │    Py    │
└──┬───┘ └──┬───┘ └────┬─────┘ └────┬─────┘ └────┬─────┘
   │        │          │            │            │
   ▼        ▼          ▼            │            │
 auth_db  flags_db  targeting_db   │            │
 (PG)     (PG)       (PG)          │            │
                                   │            │
                    ┌──────────────┘            │
                    │                           │
                    ├─▶ flag-service (GET)       │
                    ├─▶ targeting-service (GET)  │
                    ├─▶ Redis (cache 30s)        │
                    └─▶ Fila ──────────────────▶│
                         SQS / Service Bus       │
                                                 ▼
                                           NoSQL Store
                                      DynamoDB / Cosmos DB
```

---

## Responsabilidade de cada serviço

### auth-service (Go 1.21, porta 8001)

**Responsabilidade única:** gerenciar e validar API Keys.

- Armazena apenas o **hash SHA-256** das chaves — nunca o texto plano
- Expõe `/validate` que é chamado pelos demais serviços em cada request autenticado
- Endpoint `/admin/keys` protegido por `MASTER_KEY` — cria novas chaves
- Uma chave interna (`tm_key_service_internal_dev`) é pré-seedada no banco para comunicação entre serviços

**Não faz:** nenhuma lógica de negócio além de autenticação.

### flag-service (Python 3.11, porta 8002)

**Responsabilidade única:** CRUD de Feature Flags.

- Uma flag é definida por `name` (chave única de negócio) + `description` + `is_enabled`
- `is_enabled` é o **kill switch global**: se `false`, a flag está desativada para **todos** os usuários, independente de regras de targeting
- Todos os endpoints exigem autenticação via auth-service

**Não faz:** avaliação, caching, targeting. Apenas persiste e retorna definições.

### targeting-service (Python 3.11, porta 8003)

**Responsabilidade única:** CRUD de regras de segmentação.

- Cada flag pode ter **no máximo uma** regra de targeting (`flag_name UNIQUE`)
- Uma regra define **quem** vê a flag quando ela está habilitada
- O campo `rules` é um JSONB flexível que suporta diferentes tipos de regra
- Se não houver regra, o evaluation-service entende que a flag vale para **100% dos usuários**

**Tipos de regra suportados (campo `rules`):**
```json
{ "type": "PERCENTAGE", "value": 50 }
```
Outros tipos previstos (não implementados ainda):
```json
{ "type": "USER_LIST", "values": ["user-a", "user-b"] }
```

### evaluation-service (Go 1.21, porta 8004)

**Responsabilidade:** avaliar se uma flag está ativa para um usuário específico — é o **hot path** do sistema.

- Consulta flag-service e targeting-service **concorrentemente** (2 goroutines)
- Cacheia o resultado no Redis por 30 segundos (key: `flag_info:<flagName>`)
- Executa a lógica de avaliação localmente (ver `docs/BUSINESS_RULES.md`)
- Envia evento de avaliação para fila de forma **assíncrona** (não bloqueia a resposta)
- Abstrai o provider de fila via interface `MessageSender`

### analytics-service (Python 3.11, porta 8005)

**Responsabilidade:** consumir eventos da fila e persistir no banco NoSQL.

- Roda um **worker em thread daemon** (separado do servidor Flask)
- Faz long-polling na fila (20 segundos de espera por lote)
- Persiste cada evento com um `event_id` UUID gerado no momento do consumo
- Expõe apenas `/health` via HTTP — não possui endpoints de consulta

---

## Fluxo principal (E2E)

```
1. Administrador cria API Key
   POST /auth/admin/keys  {Authorization: Bearer <MASTER_KEY>}
   → Retorna chave em texto plano (única vez)

2. Desenvolvedor cria Feature Flag
   POST /flags/flags  {Authorization: <api-key>}
   → Flag salva com is_enabled=false por padrão

3. Desenvolvedor cria Regra de Targeting
   POST /targeting/rules  {Authorization: <api-key>}
   → Regra JSONB associada à flag

4. Desenvolvedor habilita a Flag
   PUT /flags/flags/<name>  {"is_enabled": true}

5. Aplicação cliente avalia a Flag
   GET /evaluate/evaluate?user_id=X&flag_name=Y
   → evaluation-service consulta Redis (cache)
   → MISS: busca flag + regra concorrentemente
   → Aplica lógica de avaliação
   → Responde imediatamente
   → (assíncrono) Envia evento para fila

6. Analytics processa o evento
   analytics-service consome da fila
   → Persiste no DynamoDB/Cosmos DB
```

---

## Comunicação entre serviços

### Síncrona (HTTP)

| Chamador | Destino | Endpoint | Quando |
|----------|---------|----------|--------|
| flag-service | auth-service | `GET /validate` | Todo request autenticado |
| targeting-service | auth-service | `GET /validate` | Todo request autenticado |
| evaluation-service | flag-service | `GET /flags/<name>` | Cache MISS |
| evaluation-service | targeting-service | `GET /rules/<flag_name>` | Cache MISS |

**Autenticação inter-serviços:** header `Authorization: Bearer tm_key_service_internal_dev` (chave pré-seedada no auth-service).

### Assíncrona (Fila de mensagens)

| Producer | Fila | Consumer |
|----------|------|----------|
| evaluation-service | SQS `evaluation-events` (local) / Service Bus `evaluation-events` (Azure) | analytics-service |

### DNS interno (Kubernetes)

```
auth-service      → http://auth-service.togglemaster-auth.svc.cluster.local:8001
flag-service      → http://flag-service.togglemaster-flags.svc.cluster.local:8002
targeting-service → http://targeting-service.togglemaster-targeting.svc.cluster.local:8003
```

---

## Abstração de Cloud Provider

A variável `CLOUD_PROVIDER` controla qual implementação de fila/NoSQL é usada:

| `CLOUD_PROVIDER` | Fila | NoSQL | Ambiente |
|-----------------|------|-------|----------|
| `aws` (default) | AWS SQS via LocalStack | AWS DynamoDB via LocalStack | Desenvolvimento local |
| `azure` | Azure Service Bus | Cosmos DB (Table API) | Produção (AKS) |

**Go (evaluation-service):** interface `MessageSender` em `queue.go`. Implementações: `SQSSender` (sqs.go) e `ServiceBusSender` (servicebus.go). Seleção via `switch` no `main()`.

**Python (analytics-service):** funções `init_aws()` e `init_azure()`, selecionadas no `start_worker()` baseado em `CLOUD_PROVIDER`.

---

## Decisões de design

| Decisão | Justificativa |
|---------|---------------|
| Serviços Go para auth e evaluation | Performance no hot path (evaluation) e segurança (auth com criptografia) |
| Serviços Python para flag, targeting, analytics | CRUD simples com Flask; analytics não é latency-sensitive |
| Redis com TTL de 30s | Tradeoff entre consistência e performance — mudanças em flags propagam em até 30s |
| JSONB para regras de targeting | Flexibilidade para adicionar novos tipos de regra sem migrations |
| `flag_name UNIQUE` na tabela targeting_rules | Simplifica busca e garante 1:1 entre flag e regra |
| Evento assíncrono (goroutine) | Analytics não pode bloquear o response do evaluate |
| Hash SHA-1 para bucket de usuário | Rápido e determinístico — mesmo usuário sempre cai no mesmo bucket |
| Namespaces K8s por serviço | Isolamento de Secrets, RBAC granular e blast radius reduzido |
