# TECH CHALLENGE II — Documento de Especificação Técnica

**Projeto:** ToggleMaster — Plataforma de Feature Flags (Microsserviços)  
**Fase:** 2 — Transição de Monólito para Microsserviços  
**Curso:** DevOps e Arquitetura Cloud  
**Ano:** 2026  
**Integrantes:** Antonio Eduardo Silveira Demarchi · Leonardo Alves Freitas  
**Vídeo:** https://youtu.be/P505KNzWTBA  
**GitHub:** https://github.com/freitasleoalves/fiap-tech-challenge-2-v1

---

## Sumário

1. [Contexto e Problema](#1-contexto-e-problema)
2. [Visão Geral](#2-visão-geral)
3. [Requisitos](#3-requisitos)
4. [Stack de Tecnologias](#4-stack-de-tecnologias)
5. [Modelo de Domínio](#5-modelo-de-domínio)
6. [Arquitetura](#6-arquitetura)
7. [Diagrama de Classes](#7-diagrama-de-classes)
8. [Diagrama de Sequência](#8-diagrama-de-sequência)
9. [Microsserviços — Especificação Detalhada](#9-microsserviços--especificação-detalhada)
10. [Data Stores — Comparativo e Justificativa](#10-data-stores--comparativo-e-justificativa)
11. [Modelo de Dados](#11-modelo-de-dados)
12. [API Reference](#12-api-reference)
13. [Regras de Negócio](#13-regras-de-negócio)
14. [Infraestrutura — Docker Compose (Local)](#14-infraestrutura--docker-compose-local)
15. [Infraestrutura — Terraform / Azure](#15-infraestrutura--terraform--azure)
16. [Infraestrutura — Kubernetes / AKS](#16-infraestrutura--kubernetes--aks)
17. [CI/CD — GitHub Actions](#17-cicd--github-actions)
18. [Testes e Validações](#18-testes-e-validações)
19. [Estrutura do Projeto](#19-estrutura-do-projeto)
20. [Estimativa de Custos](#20-estimativa-de-custos)
21. [Dificuldades e Lições Aprendidas](#21-dificuldades-e-lições-aprendidas)

---

## 1. Contexto e Problema

### Problema

> **Deploy Acoplado ao Lançamento** — cada nova funcionalidade exige um deploy completo da aplicação, criando três riscos críticos:

| Risco | Impacto |
|-------|---------|
| Inflexibilidade no Lançamento | Não é possível ativar uma feature para um subconjunto de usuários |
| Alto Tempo de Recuperação (MTTR) | Rollback requer novo deploy — janela de indisponibilidade |
| Gargalo Produto/Engenharia | PMs dependem de deploys técnicos para validar hipóteses de negócio |

### Solução

**Feature Flags (Feature Toggles):** implementar funcionalidades atrás de uma chave lógica. A funcionalidade existe no código mas só é visível para usuários autorizados. Lançamento e deploy tornam-se eventos independentes.

### Justificativa da Fase 2

A Fase 1 validou o conceito com um MVP monolítico. A Fase 2 reestrutura a plataforma para suportar:
- Alta demanda e baixa latência no hot path de avaliação
- Escalabilidade independente por domínio funcional
- Resiliência: falha no analytics não afeta a avaliação de flags
- Princípio do menor privilégio: cada serviço acessa apenas seus próprios dados

---

## 2. Visão Geral

### Público-Alvo

| Perfil | Necessidade |
|--------|-------------|
| Engenheiros de Software/DevOps | Deploys seguros com rollout gradual |
| Product Managers | Ativar features para segmentos específicos sem deploy |
| SRE/Operações | Kill switch imediato para desativar funções instáveis |

### Vantagens do Modelo de Microsserviços

- **Escala independente:** apenas o `evaluation-service` (hot path) é escalado durante picos
- **Self-healing:** Kubernetes reinicia containers com falha automaticamente
- **Isolamento de falhas:** falha no analytics não impede avaliação de flags
- **Tecnologia adequada por domínio:** Go onde performance importa, Python onde agilidade importa
- **Event-driven scaling:** analytics pode ter 0 pods em idle, escalando apenas sob demanda de fila

---

## 3. Requisitos

### Funcionais (RF)

| ID | Requisito |
|----|-----------|
| RF01 | Criar API Keys únicas com 256 bits de entropia para identificação de clientes |
| RF02 | Validar autenticidade de cada requisição via middleware centralizado |
| RF03 | Habilitar/desabilitar funcionalidades em tempo real sem novo deploy |
| RF04 | Definir regras de segmentação personalizadas por flag (ex: porcentagem de usuários) |
| RF05 | Registrar cada evento de avaliação para auditoria e analytics |
| RF06 | Expor endpoints `/health` para monitoramento do cluster AKS |

### Não Funcionais (RNF)

| ID | Categoria | Requisito |
|----|-----------|-----------|
| RNF01 | Segurança | API Keys armazenadas apenas como hash SHA-256 — nunca texto plano |
| RNF02 | Performance | Avaliação de flag com cache Redis — latência em milissegundos |
| RNF03 | Escalabilidade | evaluation e analytics escalam horizontalmente via HPA (CPU > 70%) |
| RNF04 | Resiliência | Falha no analytics não interrompe avaliação (desacoplamento via fila) |
| RNF05 | Observabilidade | Health checks em todos os serviços + logs estruturados |

---

## 4. Stack de Tecnologias

| Tecnologia | Versão | Uso |
|-----------|--------|-----|
| **Go (Golang)** | 1.21 | auth-service, evaluation-service — alta performance, concorrência nativa |
| **Python** | 3.11 | flag-service, targeting-service, analytics-service — agilidade, bibliotecas ricas |
| **Flask** | 2.2.2 | Framework HTTP para os serviços Python |
| **Gunicorn** | 20.1.0 | WSGI server para os serviços Flask em produção |
| **Docker** | 24.x | Conteinerização com multi-stage builds |
| **Docker Compose** | v2.x | Orquestração local de 9 containers |
| **Kubernetes / AKS** | 1.28+ | Orquestração em produção com autoscaling |
| **PostgreSQL** | 15 | Dados relacionais: auth, flags, regras de targeting |
| **Redis** | 7 | Cache em memória para o hot path de avaliação (TTL 30s) |
| **Azure Cosmos DB** | Table API | NoSQL para eventos de analytics em larga escala |
| **Azure Service Bus** | Basic | Mensageria assíncrona entre evaluation e analytics |
| **AWS SQS / DynamoDB** | — | Equivalentes locais via LocalStack para desenvolvimento |
| **Terraform** | 1.5+ | Infrastructure as Code para provisionamento Azure |
| **Azure CLI** | 2.50+ | Autenticação e gestão da Azure |
| **k6 (Grafana)** | 0.50+ | Teste de carga e validação de escalabilidade |
| **NGINX Ingress** | 1.9.6 | Ponto de entrada único no cluster, roteamento por path |
| **ACR** | — | Repositório privado de imagens Docker |

### Mapeamento AWS → Azure

| Recurso AWS | Recurso Azure | Finalidade |
|-------------|--------------|------------|
| EKS | AKS | Orquestrador de containers managed |
| ECR | ACR | Repositório privado de imagens |
| RDS (PostgreSQL) | Azure Database for PostgreSQL | Persistência relacional |
| ElastiCache (Redis) | Azure Cache for Redis | Cache de alta performance |
| DynamoDB | Azure Cosmos DB (Table API) | NoSQL para analytics |
| SQS | Azure Service Bus (Queues) | Mensageria assíncrona |

---

## 5. Modelo de Domínio

```
┌─────────────────────────────────────────────────────────────────────┐
│                         DOMÍNIO: IDENTIDADE                         │
│                                                                     │
│   ┌──────────┐                                                      │
│   │ APIKey   │  name, key_hash(SHA256), is_active, created_at      │
│   └──────────┘                                                      │
└─────────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────┐
│                      DOMÍNIO: FEATURE FLAGS                         │
│                                                                     │
│   ┌──────────────┐        1     0..1   ┌──────────────────┐        │
│   │FeatureFlag   │ ──────────────────▶ │TargetingRule     │        │
│   │              │                     │                  │        │
│   │ name (UK)    │                     │ flag_name (UK)   │        │
│   │ description  │                     │ is_enabled       │        │
│   │ is_enabled   │                     │ rules (JSONB)    │        │
│   │ created_at   │                     │ created_at       │        │
│   │ updated_at   │                     │ updated_at       │        │
│   └──────────────┘                     └──────────────────┘        │
│                                               │                    │
│                                    ┌──────────┴────────┐           │
│                                    │    Rule (JSONB)    │           │
│                                    │                    │           │
│                                    │ type: PERCENTAGE   │           │
│                                    │   value: 0-100     │           │
│                                    │ type: USER_LIST    │           │
│                                    │   values: [...]    │           │
│                                    └────────────────────┘           │
└─────────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────┐
│                      DOMÍNIO: AVALIAÇÃO                             │
│                                                                     │
│   ┌─────────────────────────────────────────────────────┐          │
│   │ EvaluationDecision (transiente — não persistido)    │          │
│   │                                                     │          │
│   │  user_id    flag_name    result (bool)              │          │
│   └───────────────────────┬─────────────────────────────┘          │
│                           │ gera                                    │
│                           ▼                                         │
│   ┌─────────────────────────────────────────────────────┐          │
│   │ EvaluationEvent (persistido no NoSQL)               │          │
│   │                                                     │          │
│   │  event_id (UUID)   user_id   flag_name              │          │
│   │  result (bool)     timestamp (UTC)                  │          │
│   └─────────────────────────────────────────────────────┘          │
└─────────────────────────────────────────────────────────────────────┘
```

---

## 6. Arquitetura

### Diagrama de Componentes

```
╔══════════════════════════════════════════════════════════════════════════╗
║                          CLIENTE HTTP                                    ║
╚══════════════════════════════════╦═══════════════════════════════════════╝
                                   ║
                                   ▼
╔══════════════════════════════════════════════════════════════════════════╗
║            NGINX Ingress Controller  (IP Público AKS)                   ║
║  /auth/*      /flags/*    /targeting/*    /evaluate/*    /analytics/*   ║
╚══════╦══════════╦══════════╦══════════════╦══════════════╦══════════════╝
       ║          ║          ║              ║              ║
       ▼          ▼          ▼              ▼              ▼
  ┌─────────┐ ┌────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐
  │  AUTH   │ │  FLAG  │ │TARGETING │ │EVALUATION│ │ANALYTICS │
  │ SERVICE │ │SERVICE │ │ SERVICE  │ │ SERVICE  │ │ SERVICE  │
  │  :8001  │ │  :8002 │ │  :8003   │ │  :8004   │ │  :8005   │
  │   Go    │ │  Py    │ │    Py    │ │    Go    │ │    Py    │
  └────┬────┘ └───┬────┘ └────┬─────┘ └────┬─────┘ └────┬─────┘
       │          │           │             │             │
       ▼          ▼           ▼             │             │
  ┌─────────┐ ┌────────┐ ┌──────────┐      │             │
  │auth_db  │ │flags_db│ │target_db │      │             │
  │  (PG)   │ │  (PG)  │ │  (PG)   │      │             │
  └─────────┘ └────────┘ └──────────┘      │             │
                                           │             │
                           ┌───────────────┘             │
                           │                             │
                   ┌───────┼───────┐                     │
                   │       │       │                     │
                   ▼       ▼       ▼                     │
              flag-svc  target-svc  Redis                │
              (GET)      (GET)     (cache                │
                                   30s)                  │
                                    │                    │
                           ┌────────▼──────┐             │
                           │ Fila Mensagens│─────────────▶
                           │ SQS (local)   │         NoSQL Store
                           │ ServiceBus    │    DynamoDB / Cosmos DB
                           │  (Azure)      │
                           └───────────────┘

══════════════════════  LEGENDA DE COMUNICAÇÃO  ══════════════════════
  ── HTTP Síncrono (dentro do cluster via ClusterIP)
  ──▶ Assíncrono (goroutine → fila → worker thread)
  ──  Redis Cache (miss → busca síncrona paralela, hit → resposta imediata)
```

### Fluxo Principal (E2E)

```
Passo  Ator                Ação                          Protocolo
  1    Admin         POST /auth/admin/keys               HTTP + MASTER_KEY
  2    Dev           POST /flags/flags                   HTTP + API Key
  3    Dev           POST /targeting/rules               HTTP + API Key
  4    Dev           PUT  /flags/flags/<name>            HTTP + API Key  → is_enabled=true
  5    App Cliente   GET  /evaluate?user_id&flag_name    HTTP (público)
                     └─ Cache MISS: busca flag + regra em paralelo (goroutines)
                     └─ Cache HIT: resposta direta do Redis
                     └─ Envia evento p/ fila (goroutine — não bloqueia)
  6    Worker        Consome fila → persiste NoSQL        thread daemon
```

### Abstração de Cloud Provider

| `CLOUD_PROVIDER` | Fila | NoSQL | Ambiente |
|-----------------|------|-------|----------|
| `aws` (default) | LocalStack SQS | LocalStack DynamoDB | Desenvolvimento local |
| `azure` | Azure Service Bus | Cosmos DB Table API | Produção (AKS) |

**Go (evaluation-service):** interface `MessageSender` → `SQSSender` ou `ServiceBusSender`  
**Python (analytics-service):** `init_aws()` ou `init_azure()` selecionado em `start_worker()`

---

## 7. Diagrama de Classes

### auth-service (Go)

```
┌─────────────────────────────────────┐
│              App                    │
├─────────────────────────────────────┤
│  DB:        *sql.DB                 │
│  MasterKey: string                  │
├─────────────────────────────────────┤
│  healthHandler(w, r)                │
│  validateKeyHandler(w, r)           │
│  createKeyHandler(w, r)             │
│  masterKeyAuthMiddleware(next) Handler│
└─────────────────────────────────────┘
           uses ▼
┌──────────────────────────────┐
│         key.go               │
├──────────────────────────────┤
│  generateAPIKey() string     │  → "tm_key_" + 64 hex chars
│  hashAPIKey(key) string      │  → SHA-256 hex (64 chars)
└──────────────────────────────┘
```

### evaluation-service (Go)

```
┌──────────────────────────────────────────────────────┐
│                       App                            │
├──────────────────────────────────────────────────────┤
│  RedisClient:         *redis.Client                  │
│  MsgSender:           MessageSender  ◄── interface   │
│  HttpClient:          *http.Client                   │
│  FlagServiceURL:      string                         │
│  TargetingServiceURL: string                         │
├──────────────────────────────────────────────────────┤
│  healthHandler(w, r)                                 │
│  evaluationHandler(w, r)                             │
│  getDecision(userID, flagName) (bool, error)         │
│  getCombinedFlagInfo(flagName) (*CombinedFlagInfo,e) │
│  fetchFromServices(flagName) (*CombinedFlagInfo, e)  │
│  fetchFlag(flagName) (*Flag, error)                  │
│  fetchRule(flagName) (*TargetingRule, error)          │
│  runEvaluationLogic(info, userID) bool               │
└──────────────────────────────────────────────────────┘

«interface»                    «implements»          «implements»
MessageSender            ┌─────────────────┐  ┌─────────────────────┐
─────────────            │   SQSSender     │  │  ServiceBusSender   │
SendEvent(               ├─────────────────┤  ├─────────────────────┤
  userID,                │ SqsSvc *sqs.SQS │  │ client  *azSBClient │
  flagName,              │ QueueURL string │  │ queueName string    │
  result bool            ├─────────────────┤  ├─────────────────────┤
) error                  │ SendEvent(...)  │  │ SendEvent(...)      │
                         └─────────────────┘  └─────────────────────┘

┌──────────────┐  ┌──────────────────┐  ┌──────────────────────┐
│     Flag     │  │  TargetingRule   │  │   CombinedFlagInfo   │
├──────────────┤  ├──────────────────┤  ├──────────────────────┤
│ ID int       │  │ ID int           │  │ Flag  *Flag          │
│ Name string  │  │ FlagName string  │  │ Rule  *TargetingRule  │
│ Description  │  │ IsEnabled bool   │  └──────────────────────┘
│ IsEnabled    │  │ Rules Rule       │
└──────────────┘  └──────────────────┘  ┌──────────────────────┐
                                        │       Rule           │
                  ┌─────────────────┐   ├──────────────────────┤
                  │  EvaluationEvent│   │ Type  string         │
                  ├─────────────────┤   │ Value interface{}    │
                  │ UserID string   │   └──────────────────────┘
                  │ FlagName string │
                  │ Result bool     │
                  │ Timestamp time  │
                  └─────────────────┘
```

### flag-service / targeting-service (Python — estrutura equivalente)

```
Flask App
    │
    ├── pool: SimpleConnectionPool(min=1, max=5)
    │
    ├── @require_auth (decorator)
    │       └── GET {AUTH_SERVICE_URL}/validate → 200 ou 401
    │
    └── Routes
            POST   /flags            create_flag()
            GET    /flags            get_flags()
            GET    /flags/<name>     get_flag(name)
            PUT    /flags/<name>     update_flag(name)
            DELETE /flags/<name>     delete_flag(name)
```

---

## 8. Diagrama de Sequência

### Avaliação de Flag — Cache HIT

```
Cliente          EvalService        Redis
   │                  │               │
   │ GET /evaluate    │               │
   │ ?user_id=X       │               │
   │ &flag_name=Y     │               │
   ├─────────────────▶│               │
   │                  │ GET flag_info:Y
   │                  ├──────────────▶│
   │                  │   value (JSON)│
   │                  │◀──────────────┤
   │                  │               │
   │                  │ runEvalLogic()│
   │                  │ (local — sem  │
   │                  │  rede)        │
   │                  │               │
   │                  │──[goroutine]──▶ SendEvent (fila) — não bloqueia
   │                  │               │
   │  {result: true}  │               │
   │◀─────────────────┤               │
```

### Avaliação de Flag — Cache MISS

```
Cliente   EvalService   Redis   FlagService   TargetService   Fila   Analytics
   │           │           │         │              │           │        │
   │ GET /eval │           │         │              │           │        │
   ├──────────▶│           │         │              │           │        │
   │           │ GET cache │         │              │           │        │
   │           ├──────────▶│         │              │           │        │
   │           │  nil/miss │         │              │           │        │
   │           │◀──────────┤         │              │           │        │
   │           │           │         │              │           │        │
   │           │──[goroutine A]──────▶ GET /flags/Y │           │        │
   │           │──[goroutine B]──────────────────── ▶GET /rules/Y        │
   │           │           │         │              │           │        │
   │           │     (wg.Wait — aguarda ambas)      │           │        │
   │           │           │         │              │           │        │
   │           │◀──flag────┤         │              │           │        │
   │           │◀──rule────┤                        │           │        │
   │           │           │                                    │        │
   │           │ SET cache (TTL 30s)                            │        │
   │           ├──────────▶│                                    │        │
   │           │           │                                    │        │
   │           │ runEvalLogic()                                 │        │
   │           │                                               │        │
   │           │──[goroutine]──────────────────────────────────▶SendEvent│
   │           │                                               │        │
   │           │                                               │ receive │
   │           │                                               │────────▶│
   │           │                                               │        │ put_item/
   │           │                                               │        │ create_entity
   │ {result}  │                                               │        │
   │◀──────────┤                                               │        │
```

### Criação de API Key

```
Admin         AuthService     PostgreSQL
  │                │               │
  │ POST /admin/keys               │
  │ Authorization: Bearer MASTER_KEY
  ├──────────────▶│               │
  │               │ verifica MASTER_KEY (memória)
  │               │               │
  │               │ generateAPIKey() → "tm_key_<hex>"
  │               │ hashAPIKey()   → SHA-256 hex
  │               │               │
  │               │ INSERT api_keys(name, key_hash)
  │               ├──────────────▶│
  │               │     id        │
  │               │◀──────────────┤
  │               │               │
  │ {key: "tm_key_...", message: "Guarde!"}
  │◀──────────────┤               │
  │               │               │
  │ [chave não é mais recuperável após este ponto]
```

---

## 9. Microsserviços — Especificação Detalhada

### Visão geral

| Serviço | Linguagem | Porta | Banco | Função |
|---------|-----------|-------|-------|--------|
| auth-service | Go 1.21 | 8001 | PostgreSQL `auth_db` | Gestão e validação de API Keys |
| flag-service | Python 3.11 | 8002 | PostgreSQL `flags_db` | CRUD de Feature Flags |
| targeting-service | Python 3.11 | 8003 | PostgreSQL `targeting_db` | CRUD de regras de segmentação |
| evaluation-service | Go 1.21 | 8004 | Redis (cache) | Hot path de avaliação |
| analytics-service | Python 3.11 | 8005 | DynamoDB / Cosmos DB | Consumo de eventos e persistência |

---

### auth-service

**Arquivos:** `main.go` · `handlers.go` · `key.go` · `go.mod` · `db/init.sql` · `Dockerfile`

**Responsabilidade:** única fonte de verdade para autenticação. Nenhum outro serviço valida chaves localmente — todos delegam ao `/validate`.

**Endpoints:**

| Método | Path | Auth | Descrição |
|--------|------|------|-----------|
| GET | `/health` | — | Health check |
| GET | `/validate` | Bearer API Key | Valida chave por hash SHA-256 |
| POST | `/admin/keys` | Bearer MASTER_KEY | Cria nova API Key |

**Geração de chave:**
```
32 bytes aleatórios (crypto/rand) → hex encode → prefixo "tm_key_" → 71 chars total
```

**Armazenamento:**
```
SHA-256(chave_texto_plano) → 64 chars hex → salvo em api_keys.key_hash
```

**Chave pré-seedada (comunicação inter-serviços):**
```
Texto:  tm_key_service_internal_dev
Hash:   89fdbf4f02459989b93fb00449bd55d7b066727a94743b40e2d94c06b80175bb
```

**Docker:** `golang:1.21-alpine` → `alpine:3.19` · binário estático `CGO_ENABLED=0`

---

### flag-service

**Arquivos:** `app.py` · `requirements.txt` · `db/init.sql` · `Dockerfile`

**Responsabilidade:** CRUD completo das definições de feature flags. Kill switch global via `is_enabled`.

**Endpoints:**

| Método | Path | Descrição |
|--------|------|-----------|
| GET | `/health` | Health check |
| POST | `/flags` | Criar flag (`name` obrigatório, `is_enabled` default `false`) |
| GET | `/flags` | Listar todas (ordenadas por nome) |
| GET | `/flags/<name>` | Buscar por nome |
| PUT | `/flags/<name>` | Atualizar `description` e/ou `is_enabled` |
| DELETE | `/flags/<name>` | Remover (retorna 204) |

**Middleware `@require_auth`:** chama `GET {AUTH_SERVICE_URL}/validate` com o mesmo header recebido.

**Pool de conexões:** `SimpleConnectionPool(min=1, max=5)` — gerenciado manualmente com `getconn()`/`putconn()` em `finally`.

**`updated_at`:** atualizado automaticamente por trigger PostgreSQL `trigger_set_timestamp` — não pela aplicação.

---

### targeting-service

**Arquivos:** `app.py` · `requirements.txt` · `db/init.sql` · `Dockerfile`

**Responsabilidade:** CRUD de regras de segmentação. Relação **1 flag → 0 ou 1 regra** (`flag_name UNIQUE`).

**Endpoints:**

| Método | Path | Descrição |
|--------|------|-----------|
| GET | `/health` | Health check |
| POST | `/rules` | Criar regra (`flag_name` + `rules` obrigatórios) |
| GET | `/rules/<flag_name>` | Buscar regra por nome de flag |
| PUT | `/rules/<flag_name>` | Atualizar `rules` e/ou `is_enabled` |
| DELETE | `/rules/<flag_name>` | Remover (retorna 204) |

**Campo `rules` (JSONB):**
```json
{ "type": "PERCENTAGE", "value": 50 }
{ "type": "USER_LIST",  "values": ["u1", "u2"] }
```

**Serialização JSONB:** usa `psycopg2.extras.Json()` para write; `RealDictCursor` desserializa automaticamente em read.

---

### evaluation-service

**Arquivos:** `main.go` · `handlers.go` · `evaluator.go` · `queue.go` · `sqs.go` · `servicebus.go` · `types.go` · `go.mod` · `Dockerfile`

**Responsabilidade:** hot path de avaliação — deve responder em milissegundos.

**Endpoint principal:**

```
GET /evaluate?user_id=<id>&flag_name=<nome>
→ {"flag_name": "...", "user_id": "...", "result": true|false}
```

**Algoritmo de avaliação:**
```
1. getCombinedFlagInfo(flagName)
   a. Redis GET "flag_info:<flagName>"  → HIT: deserializar e usar
   b. MISS: goroutines paralelas
      ├── goroutine A: GET flag-service/flags/<name>  (timeout 5s)
      └── goroutine B: GET targeting-service/rules/<name> (timeout 5s)
      └── wg.Wait()
   c. Redis SET "flag_info:<flagName>" TTL=30s

2. runEvaluationLogic(info, userID)
   ├── flag == nil ou flag.IsEnabled == false → false
   ├── rule == nil ou rule.IsEnabled == false → true (100% dos usuários)
   └── rule.Type == "PERCENTAGE":
         bucket = SHA1(userID + flagName) → uint32(bytes[0:4]) mod 100
         return bucket < value

3. go SendEvent(userID, flagName, result)  ← goroutine — não bloqueia
```

**Interface de fila:**
```go
type MessageSender interface {
    SendEvent(userID, flagName string, result bool) error
}
// Implementações: SQSSender (AWS) e ServiceBusSender (Azure)
// Seleção via CLOUD_PROVIDER no main()
```

**Evento enviado à fila:**
```json
{
  "user_id":   "user-123",
  "flag_name": "my-feature",
  "result":    true,
  "timestamp": "2026-04-29T15:30:00.123Z"
}
```

---

### analytics-service

**Arquivos:** `app.py` · `requirements.txt` · `Dockerfile`

**Responsabilidade:** consumir eventos da fila e persistir no banco NoSQL. Não é o critical path — falha aqui não afeta avaliação de flags.

**Arquitetura interna:**
```
start_worker()
    ├── CLOUD_PROVIDER=aws  → init_aws()  → aws_worker_loop(sqs, dynamo, ...)
    └── CLOUD_PROVIDER=azure → init_azure() → azure_worker_loop(sb_client, ...)
    └── threading.Thread(daemon=True).start()

Flask app.run() → serve /health na thread principal
```

**Loop AWS (LocalStack):**
```python
sqs.receive_message(WaitTimeSeconds=20, MaxNumberOfMessages=10)
dynamo.put_item(TableName=table_name, Item={...})
sqs.delete_message(ReceiptHandle=msg['ReceiptHandle'])  # só após put_item
```

**Loop Azure:**
```python
with sb_client.get_queue_receiver(max_wait_time=20) as receiver:
    for message in receiver:
        table_client.create_entity(entity={...})
        receiver.complete_message(message)
```

---

## 10. Data Stores — Comparativo e Justificativa

| Store | Tipo | Serviço | Justificativa |
|-------|------|---------|---------------|
| **PostgreSQL** | Relacional | auth, flag, targeting | Consistência ACID obrigatória; relações entre flags e regras; schema rígido garante integridade dos dados de negócio |
| **Redis** | In-Memory Key-Value | evaluation | Latência de microsegundos; dados de flags mudam raramente (TTL 30s é aceitável); se expirar, recalcula dos bancos |
| **DynamoDB / Cosmos DB** | NoSQL Documento | analytics | Volume massivo de eventos de analytics; esquema flexível (eventos podem ganhar campos novos sem migrations); escala horizontal automática |
| **SQS / Service Bus** | Fila de Mensagens | evaluation → analytics | Desacoplamento temporal: evaluation responde sem esperar analytics; resiliência em picos; retry automático |

**Princípio:** cada serviço usa o banco mais adequado para seu padrão de acesso. Sem banco compartilhado — isolamento de falhas e escalabilidade independente.

---

## 11. Modelo de Dados

### PostgreSQL — auth_db

```sql
CREATE TABLE api_keys (
    id         SERIAL PRIMARY KEY,
    name       VARCHAR(100) NOT NULL,
    key_hash   VARCHAR(64)  NOT NULL UNIQUE,  -- SHA-256 hex
    is_active  BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- Seed da service key interna
INSERT INTO api_keys (name, key_hash) VALUES
('internal-service-key',
 '89fdbf4f02459989b93fb00449bd55d7b066727a94743b40e2d94c06b80175bb')
ON CONFLICT (key_hash) DO NOTHING;
```

### PostgreSQL — flags_db

```sql
CREATE TABLE flags (
    id          SERIAL PRIMARY KEY,
    name        VARCHAR(100) UNIQUE NOT NULL,  -- chave de negócio
    description TEXT,
    is_enabled  BOOLEAN NOT NULL DEFAULT false, -- kill switch global
    created_at  TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE OR REPLACE FUNCTION trigger_set_timestamp()
RETURNS TRIGGER AS $$ BEGIN NEW.updated_at = NOW(); RETURN NEW; END; $$ LANGUAGE plpgsql;

CREATE TRIGGER set_timestamp BEFORE UPDATE ON flags
FOR EACH ROW EXECUTE PROCEDURE trigger_set_timestamp();
```

### PostgreSQL — targeting_db

```sql
CREATE TABLE targeting_rules (
    id         SERIAL PRIMARY KEY,
    flag_name  VARCHAR(100) UNIQUE NOT NULL,  -- 1:1 com flag
    is_enabled BOOLEAN NOT NULL DEFAULT true,
    rules      JSONB NOT NULL,               -- {"type":"PERCENTAGE","value":50}
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);
-- mesmo trigger trigger_set_timestamp
```

### Redis — Cache de avaliação

```
Chave:  flag_info:<flag_name>
TTL:    30 segundos
Valor:  JSON { "Flag": {...}, "Rule": {...} }
```

### DynamoDB (local) — EvaluationEvents

```
Partition Key: event_id (S)
Atributos:     user_id (S), flag_name (S), result (BOOL), timestamp (S)
Billing:       PAY_PER_REQUEST
```

### Cosmos DB Table API (Azure) — EvaluationEvents

```
PartitionKey: flag_name   (agrupa eventos por flag — facilita queries)
RowKey:       event_id    (UUID gerado no analytics-service)
Atributos:    user_id, flag_name, result, timestamp
Throughput:   400 RU provisionados
```

---

## 12. API Reference

### Convenções

- **Local:** `http://localhost:<porta>/<path>`
- **AKS:** `http://<INGRESS_IP>/<prefixo>/<path>` (Ingress rewrite remove o prefixo)
- **Auth header:** `Authorization: <api-key>` (serviços Python) · `Authorization: Bearer <key>` (auth-service Go)
- **Erros:** JSON `{"error": "mensagem"}` com HTTP status adequado

### auth-service `:8001`

| Método | Path | Auth | Status | Corpo de resposta |
|--------|------|------|--------|-------------------|
| GET | `/health` | — | 200 | `{"status":"ok"}` |
| GET | `/validate` | Bearer key | 200/401 | `{"message":"Chave válida"}` |
| POST | `/admin/keys` | Bearer MASTER_KEY | 201/400/403 | `{"name","key","message"}` |

### flag-service `:8002`

| Método | Path | Auth | Status | Notas |
|--------|------|------|--------|-------|
| GET | `/health` | — | 200 | |
| POST | `/flags` | API Key | 201/400/409 | `name` obrigatório |
| GET | `/flags` | API Key | 200 | Ordenado por nome |
| GET | `/flags/<name>` | API Key | 200/404 | |
| PUT | `/flags/<name>` | API Key | 200/400/404 | `description` e/ou `is_enabled` |
| DELETE | `/flags/<name>` | API Key | 204/404 | |

### targeting-service `:8003`

| Método | Path | Auth | Status | Notas |
|--------|------|------|--------|-------|
| GET | `/health` | — | 200 | |
| POST | `/rules` | API Key | 201/400/409 | `flag_name` + `rules` obrigatórios |
| GET | `/rules/<flag_name>` | API Key | 200/404 | |
| PUT | `/rules/<flag_name>` | API Key | 200/400/404 | `rules` e/ou `is_enabled` |
| DELETE | `/rules/<flag_name>` | API Key | 204/404 | |

### evaluation-service `:8004`

| Método | Path | Auth | Status | Notas |
|--------|------|------|--------|-------|
| GET | `/health` | — | 200 | |
| GET | `/evaluate` | — | 200/400/502 | `?user_id=X&flag_name=Y` |

**Tabela de decisão do `/evaluate`:**

| flag existe? | is_enabled? | regra existe e ativa? | tipo | resultado |
|-------------|-------------|----------------------|------|-----------|
| NÃO | — | — | — | `false` |
| SIM | `false` | — | — | `false` |
| SIM | `true` | NÃO | — | `true` |
| SIM | `true` | SIM | PERCENTAGE 100 | `true` |
| SIM | `true` | SIM | PERCENTAGE 50 | `true` se bucket < 50 |
| SIM | `true` | SIM | PERCENTAGE 0 | `false` |

### analytics-service `:8005`

| Método | Path | Auth | Status |
|--------|------|------|--------|
| GET | `/health` | — | 200 |

---

## 13. Regras de Negócio

### Avaliação — Algoritmo de Bucket Determinístico

Garante que o mesmo usuário sempre caia no mesmo grupo para a mesma flag:

```
input   = userID + flagName          (concatenação — sem separador)
hash    = SHA1(input)                (20 bytes)
uint32  = BigEndian(hash[0:4])       (4 bytes → número 0 a 4.294.967.295)
bucket  = uint32 mod 100             (0 a 99)
result  = bucket < percentageValue   (ex: bucket=32, value=50 → true)
```

**Propriedades:** determinístico, estável, estatisticamente uniforme.

### Cache de Avaliação

- Chave: `flag_info:<flag_name>` (TTL 30s)
- Cacheia a **definição** (flag + regra), não o resultado por usuário
- O `user_id` só entra no cálculo do bucket — cada usuário pode ter resultado diferente com a mesma definição cacheada
- Mudanças em flags propagam em até 30s

### Segurança de API Keys

- Apenas o hash SHA-256 é armazenado — sem recuperação de texto plano
- Chave retornada **uma única vez** no POST de criação
- Chave interna pré-seedada com hash hard-coded no `init.sql`
- `is_active = false` faz soft delete sem remover o registro

### Fail-Safe

Qualquer erro nos serviços downstream resulta em `false`. O sistema nunca "falha aberto" — uma flag com serviço indisponível é tratada como desativada.

---

## 14. Infraestrutura — Docker Compose (Local)

### 9 Containers

| Container | Imagem | Porta | Init |
|-----------|--------|-------|------|
| postgres-auth | `postgres:15-alpine` | 5433 | `auth-service/db/init.sql` |
| postgres-apps | `postgres:15-alpine` | 5434 | `scripts/init-postgres-apps.sql` + `init-targeting-db.sh` |
| redis | `redis:7-alpine` | 6379 | — |
| localstack | `localstack/localstack:latest` | 4566 | `localstack/init-resources.sh` |
| auth-service | build local | 8001 | — |
| flag-service | build local | 8002 | — |
| targeting-service | build local | 8003 | — |
| evaluation-service | build local | 8004 | — |
| analytics-service | build local | 8005 | — |

### Dependências e ordem de init

```
postgres-auth (healthy) → auth-service (healthy) → flag-service, targeting-service
postgres-apps (healthy) → flag-service, targeting-service
redis (healthy)         → evaluation-service
localstack (healthy)    → evaluation-service, analytics-service
```

### Variáveis de ambiente chave

| Variável | Valor local | Serviço |
|----------|-------------|---------|
| `MASTER_KEY` | `master-key-local-dev` | auth |
| `SERVICE_API_KEY` | `tm_key_service_internal_dev` | evaluation |
| `CLOUD_PROVIDER` | não definido → `aws` | evaluation, analytics |
| `AWS_ENDPOINT_URL` | `http://localstack:4566` | evaluation, analytics |
| `REDIS_URL` | `redis://redis:6379` | evaluation |

### Scripts de inicialização

**`localstack/init-resources.sh`:**
```bash
awslocal sqs create-queue --queue-name evaluation-events
awslocal dynamodb create-table \
  --table-name EvaluationEvents \
  --attribute-definitions AttributeName=event_id,AttributeType=S \
  --key-schema AttributeName=event_id,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST
```

**`scripts/init-targeting-db.sh`:**
```bash
psql → CREATE DATABASE targeting_db
psql → CREATE TABLE targeting_rules + trigger
```

### Comandos

```bash
docker compose up -d --build   # subir
docker compose ps              # verificar
docker compose down -v         # parar e limpar volumes
```

---

## 15. Infraestrutura — Terraform / Azure

### Recursos provisionados

| Recurso | Nome | Região | SKU/Config |
|---------|------|--------|------------|
| Resource Group | `rg-togglemaster-prod` | eastus | — |
| ACR | `acrtogglemasterprod` | eastus | Basic, admin enabled |
| AKS | `aks-togglemaster-prod` | eastus | Standard_B2s, autoscale 1–4 nodes, Azure CNI + Calico |
| PostgreSQL (auth) | `pg-auth-togglemaster-prod` | **eastus2** | B_Standard_B1ms, 32GB, zone=3 |
| PostgreSQL (flags) | `pg-flags-togglemaster-prod` | **eastus2** | B_Standard_B1ms, 32GB, zone=1 |
| PostgreSQL (targeting) | `pg-targeting-togglemaster-prod` | **eastus2** | B_Standard_B1ms, 32GB, zone=1 |
| Redis Cache | `redis-togglemaster-prod` | eastus | Basic C0, non-SSL, min TLS 1.2 |
| Service Bus | `sb-togglemaster-prod` | eastus | Basic; queue `evaluation-events` (lock=30s, max_delivery=10) |
| Cosmos DB | `cosmos-togglemaster-prod` | eastus | Table API, Session consistency, 400 RU |

> **Nota:** PostgreSQL em `eastus2` — `eastus` tem restrição de quota para PostgreSQL Flexible Server.

### Estrutura de arquivos Terraform

| Arquivo | Conteúdo |
|---------|----------|
| `providers.tf` | `azurerm ~> 3.100` |
| `variables.tf` | Todas as variáveis com defaults |
| `main.tf` | `locals` (prefix, tags) + Resource Group |
| `aks.tf` | ACR + AKS + Role Assignment (AcrPull para kubelet) |
| `postgresql.tf` | 3× Flexible Server + databases + firewall `0.0.0.0/0.0.0.0` |
| `redis.tf` | Azure Cache for Redis |
| `servicebus.tf` | Namespace Basic + queue `evaluation-events` |
| `cosmosdb.tf` | Account (EnableTable) + tabela `EvaluationEvents` |
| `outputs.tf` | Connection strings (sensitive), hostnames, endpoints |

### Executar

```bash
cd terraform
az login
terraform init
terraform plan
terraform apply

# Outputs
terraform output aks_kube_config_command
terraform output acr_login_server
terraform output -json   # inclui connection strings (sensitive)
```

---

## 16. Infraestrutura — Kubernetes / AKS

### Namespaces

| Namespace | Serviço |
|-----------|---------|
| `togglemaster-auth` | auth-service |
| `togglemaster-flags` | flag-service |
| `togglemaster-targeting` | targeting-service |
| `togglemaster-evaluation` | evaluation-service |
| `togglemaster-analytics` | analytics-service |
| `togglemaster-loadtest` | k6 load test job |

### Padrão de manifests por serviço

```
k8s/<service>/
  secrets.yaml      → credenciais (REPLACE_WITH_* em dev; sobrescritos pelo CI)
  configmap.yaml    → config não-sensível + SQL de init (auth/flag/targeting)
  db-init-job.yaml  → Job psql (backoffLimit: 3, restartPolicy: Never)
  deployment.yaml   → Deployment (2 replicas) + Service (ClusterIP)
  ingress.yaml      → NGINX rewrite-target /$2, path /<svc>(/|$)(.*)
  hpa.yaml          → (só evaluation + analytics) min=2, max=10, CPU 70%
```

### Recursos por container

| Serviço | CPU request | CPU limit | MEM request | MEM limit |
|---------|-------------|-----------|-------------|-----------|
| auth, flag, targeting | 100m | 250m | 64Mi | 128Mi |
| evaluation, analytics | 100m | 500m | 64Mi | 256Mi |

### Health probes

```yaml
readinessProbe:
  httpGet: { path: /health, port: <porta> }
  initialDelaySeconds: 5
  periodSeconds: 10
livenessProbe:
  httpGet: { path: /health, port: <porta> }
  initialDelaySeconds: 10
  periodSeconds: 15
```

### HPA (evaluation + analytics)

```yaml
minReplicas: 2
maxReplicas: 10
metrics:
  - type: Resource
    resource: { name: cpu, target: { type: Utilization, averageUtilization: 70 } }
```

### DNS cross-namespace (FQDN)

```
http://auth-service.togglemaster-auth.svc.cluster.local:8001
http://flag-service.togglemaster-flags.svc.cluster.local:8002
http://targeting-service.togglemaster-targeting.svc.cluster.local:8003
```

### Ingress — roteamento

```
/auth(/|$)(.*)       → auth-service:8001
/flags(/|$)(.*)      → flag-service:8002
/targeting(/|$)(.*)  → targeting-service:8003
/evaluate(/|$)(.*)   → evaluation-service:8004
/analytics(/|$)(.*)  → analytics-service:8005
```

`rewrite-target: /$2` remove o prefixo — container recebe o path sem o prefixo de rota.

### Deploy manual

```bash
# 1. Build e push
az acr login --name acrtogglemasterprod
ACR=acrtogglemasterprod.azurecr.io
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  docker buildx build --platform linux/amd64 -t $ACR/$svc:latest ./$svc --push
done

# 2. kubectl
az aks get-credentials --resource-group rg-togglemaster-prod --name aks-togglemaster-prod

# 3. Ingress Controller (uma vez)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.9.6/deploy/static/provider/cloud/deploy.yaml

# 4. Metrics Server para HPA (uma vez)
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# 5. Namespaces + serviços
kubectl apply -f k8s/base/namespaces.yaml
for svc in auth-service flag-service targeting-service evaluation-service analytics-service; do
  kubectl apply -f k8s/$svc/
done

# 6. Aguardar Jobs de init
kubectl get jobs -n togglemaster-auth -w
kubectl get jobs -n togglemaster-flags -w
kubectl get jobs -n togglemaster-targeting -w

# 7. Obter IP externo
kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

---

## 17. CI/CD — GitHub Actions

**Arquivo:** `.github/workflows/deploy.yml`  
**Triggers:** push em `main` · `workflow_dispatch`

### Job 1: build-and-push (paralelo, matrix 5 serviços)

```
Checkout → az login → az acr login → docker build --platform linux/amd64
→ docker push :<sha> + push :latest
```

### Job 2: deploy (sequencial, após build-and-push)

```
1. az aks get-credentials
2. kubectl apply -f k8s/base/namespaces.yaml
3. kubectl apply -f - <<EOF  (Secrets inline dos GitHub Secrets)
4. kubectl apply -f k8s/<svc>/  (para cada serviço)
5. kubectl set image deployment/<svc> <svc>=<acr>/<svc>:<sha> -n <ns>
6. kubectl rollout status deployment/<svc> --timeout=120s
7. kubectl get pods/hpa/ingress (verificação)
```

### GitHub Secrets necessários

| Secret | Descrição |
|--------|-----------|
| `AZURE_CREDENTIALS` | JSON do Service Principal (`az ad sp create-for-rbac --sdk-auth`) |
| `DB_AUTH_URL` | `postgres://pgadmin:<pass>@pg-auth-....postgres.database.azure.com:5432/auth_db?sslmode=require` |
| `DB_FLAGS_URL` | Connection string PostgreSQL flags |
| `DB_TARGETING_URL` | Connection string PostgreSQL targeting |
| `REDIS_URL` | `redis://:key@redis-...redis.cache.windows.net:6379` |
| `SERVICEBUS_CONNECTION_STRING` | `Endpoint=sb://sb-togglemaster-prod...` |
| `COSMOSDB_CONNECTION_STRING` | `DefaultEndpointsProtocol=https;AccountName=cosmos-...` |
| `MASTER_KEY` | Chave mestre do auth-service |
| `SERVICE_API_KEY` | `tm_key_service_internal_dev` (deve ter hash correspondente no banco) |

```bash
# Criar Service Principal
az ad sp create-for-rbac \
  --name "github-actions-togglemaster" \
  --role contributor \
  --scopes /subscriptions/<ID>/resourceGroups/rg-togglemaster-prod \
  --sdk-auth
```

---

## 18. Testes e Validações

### Validação Local — Docker Compose

```bash
# Health check de todos os serviços
for svc in 8001 8002 8003 8004 8005; do
  echo "Porta $svc: $(curl -s http://localhost:$svc/health)"
done
# Esperado: {"status":"ok"} em todos

# Fluxo E2E completo
curl -s -X POST http://localhost:8002/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"name":"test-checkout","description":"Teste E2E","is_enabled":true}'

curl -s -X POST http://localhost:8003/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"flag_name":"test-checkout","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}'

curl -s "http://localhost:8004/evaluate?user_id=user-123&flag_name=test-checkout"
# Esperado: {"flag_name":"test-checkout","user_id":"user-123","result":true}

# Pipeline assíncrona (aguardar ~3s)
docker exec <localstack-container> awslocal dynamodb scan \
  --table-name EvaluationEvents --region us-east-1
```

### Validação Azure — AKS

```bash
INGRESS_IP=$(kubectl get svc -n ingress-nginx ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

# Health checks
for svc in auth flags targeting evaluate analytics; do
  echo "$svc: $(curl -s http://$INGRESS_IP/$svc/health)"
done

# HPA
kubectl get hpa -n togglemaster-evaluation
kubectl get hpa -n togglemaster-analytics

# Pipeline assíncrona Azure
kubectl logs -n togglemaster-analytics deployment/analytics-service | grep "salvo"
# Esperado: Evento <uuid> (Flag: test-checkout) salvo no Cosmos DB Table.
```

### Teste de Carga — k6

| Cenário | VUs | Duração | Início |
|---------|-----|---------|--------|
| Smoke | 5 | 30s | 0s |
| Ramp-up | 0→200 | 6min | 30s |
| Stress | 0→300→0 | 3min | 7min |

**Thresholds (critérios de aprovação):**

| Métrica | Threshold |
|---------|-----------|
| `http_req_duration` p95 | < 2000ms |
| `http_req_failed` | < 5% |
| `evaluate_errors` (custom) | < 10% |
| `evaluate_latency` (custom) p99 | < 3000ms |

```bash
# Execução local
k6 run -e BASE_URL=http://<INGRESS_IP> -e API_KEY=tm_key_service_internal_dev \
  load-test/k6-load-test.js

# Execução no cluster
kubectl apply -f k8s/load-test/
kubectl logs -f job/k6-load-test -n togglemaster-loadtest
kubectl get hpa -n togglemaster-evaluation -w   # observar autoscaling
kubectl delete -f k8s/load-test/
```

---

## 19. Estrutura do Projeto

```
toggle-master-microservice-kubernetes/
├── CLAUDE.md                          # Guia para Claude Code (contexto e convenções)
├── README.md                          # Documentação geral
├── docker-compose.yml                 # 9 containers (2 PG, Redis, LocalStack, 5 serviços)
│
├── docs/                              # Documentação técnica detalhada
│   ├── ARCHITECTURE.md
│   ├── API.md
│   ├── BUSINESS_RULES.md
│   ├── CICD.md
│   ├── DATA_MODEL.md
│   ├── IMPROVEMENTS.md
│   ├── INFRASTRUCTURE.md
│   ├── PROMPTS.md
│   └── SERVICES.md
│
├── auth-service/                      # Go 1.21 — autenticação
│   ├── Dockerfile                     # golang:1.21-alpine → alpine:3.19
│   ├── main.go                        # App struct, DB, rotas
│   ├── handlers.go                    # health, validate, createKey, middleware
│   ├── key.go                         # generateAPIKey, hashAPIKey (SHA-256)
│   ├── go.mod                         # pgx/v4, godotenv
│   └── db/init.sql                    # CREATE TABLE api_keys + seed interna
│
├── flag-service/                      # Python 3.11 — CRUD de flags
│   ├── Dockerfile                     # python:3.11-slim multi-stage
│   ├── app.py                         # Flask, pool DB, @require_auth, 5 endpoints
│   ├── requirements.txt               # Flask, Werkzeug, psycopg2, gunicorn
│   └── db/init.sql                    # CREATE TABLE flags + trigger updated_at
│
├── targeting-service/                 # Python 3.11 — regras de segmentação
│   ├── Dockerfile
│   ├── app.py                         # mesmo padrão flag-service, campo rules JSONB
│   ├── requirements.txt
│   └── db/init.sql                    # CREATE TABLE targeting_rules + trigger
│
├── evaluation-service/                # Go 1.21 — hot path de avaliação
│   ├── Dockerfile
│   ├── main.go                        # App struct, Redis, MessageSender, rotas
│   ├── handlers.go                    # health, evaluate (+ goroutine de evento)
│   ├── evaluator.go                   # cache Redis, fetch paralelo, runEvalLogic
│   ├── queue.go                       # interface MessageSender
│   ├── sqs.go                         # SQSSender (AWS SQS)
│   ├── servicebus.go                  # ServiceBusSender (Azure Service Bus)
│   ├── types.go                       # Flag, TargetingRule, Rule, NotFoundError
│   └── go.mod                         # aws-sdk-go, azservicebus, go-redis
│
├── analytics-service/                 # Python 3.11 — worker de eventos
│   ├── Dockerfile
│   ├── app.py                         # Flask /health + thread daemon worker
│   └── requirements.txt               # boto3, azure-servicebus, azure-data-tables
│
├── localstack/
│   └── init-resources.sh              # cria SQS evaluation-events + DynamoDB EvaluationEvents
│
├── scripts/
│   ├── init-postgres-apps.sql         # CREATE TABLE flags + trigger (flags_db)
│   └── init-targeting-db.sh           # CREATE DATABASE targeting_db + tabela + trigger
│
├── .github/workflows/
│   └── deploy.yml                     # build matrix 5 serviços → push ACR → deploy AKS
│
├── terraform/
│   ├── providers.tf                   # azurerm ~> 3.100
│   ├── variables.tf                   # subscription, location, SKUs, credenciais
│   ├── main.tf                        # locals (prefix, tags) + Resource Group
│   ├── aks.tf                         # ACR + AKS + AcrPull role assignment
│   ├── postgresql.tf                  # 3× PostgreSQL Flexible Server + firewall
│   ├── redis.tf                       # Azure Cache for Redis Basic C0
│   ├── servicebus.tf                  # Namespace Basic + queue evaluation-events
│   ├── cosmosdb.tf                    # Cosmos DB Table API + EvaluationEvents 400 RU
│   └── outputs.tf                     # connection strings (sensitive), hostnames
│
├── load-test/
│   ├── k6-load-test.js                # cenários smoke + ramp-up + stress
│   └── README.md
│
└── k8s/
    ├── base/namespaces.yaml           # 5 namespaces togglemaster-*
    ├── auth-service/                  # secrets, configmap(SQL), db-init-job, deployment, ingress
    ├── flag-service/                  # idem
    ├── targeting-service/             # idem
    ├── evaluation-service/            # secrets, configmap, deployment, ingress, hpa
    ├── analytics-service/             # idem
    └── load-test/                     # namespace, configmap(script k6), job
```

---

## 20. Estimativa de Custos

| Recurso | SKU | Custo mensal estimado (USD) |
|---------|-----|----------------------------|
| AKS (2 nodes Standard_B2s) | Standard_B2s × 2 | ~$70 |
| ACR | Basic | ~$5 |
| PostgreSQL auth | B_Standard_B1ms | ~$13 |
| PostgreSQL flags | B_Standard_B1ms | ~$13 |
| PostgreSQL targeting | B_Standard_B1ms | ~$13 |
| Redis Cache | Basic C0 | ~$16 |
| Service Bus | Basic | ~$0.10/milhão de operações |
| Cosmos DB | 400 RU provisionados | ~$24 |
| Bandwidth / Ingress | — | ~$5–10 |
| **Total estimado** | | **~$159–170/mês** |

> Valores aproximados baseados nos preços Azure (eastus/eastus2, abril 2026). Ambiente de desenvolvimento — em produção real considerar SKUs maiores para PostgreSQL e Redis Premium para TLS e alta disponibilidade.

---

## 21. Dificuldades e Lições Aprendidas

### Desafio principal: Segregação por Namespaces Kubernetes

A migração de um namespace único (`togglemaster`) para 5 namespaces independentes foi a tarefa mais complexa da Fase 2.

**Impactos em cascata:**

| Área | Problema encontrado |
|------|---------------------|
| **DNS interno** | Referências `http://auth-service:8001` quebraram — precisaram virar FQDNs `auth-service.togglemaster-auth.svc.cluster.local:8001` |
| **Secrets** | Um único `secrets.yaml` com tudo se tornou 8 arquivos distribuídos por namespace |
| **Ingress** | 1 recurso Ingress virou 5 (um por namespace) — cada um só pode referenciar Services do seu namespace |
| **K8s Jobs** | Jobs de init precisaram mover de namespace e referenciar Secrets locais |
| **Pipeline CI/CD** | `kubectl apply -f manifests/` virou loop por serviço com mapeamento svc→namespace |
| **Documentação** | ~30 arquivos YAML com referências a namespaces precisaram de atualização sincronizada |

**Lições aprendidas:**

1. **Planejar antes de mover:** mapear dependências antes de segregar evita surpresas com DNS
2. **FQDN desde o início:** usar `service.namespace.svc.cluster.local` como padrão facilita migrações futuras
3. **Princípio do menor privilégio:** cada namespace com apenas seus próprios Secrets reduz superfície de ataque
4. **Diretórios por serviço em k8s/:** torna `kubectl apply -f k8s/<service>/` um deploy atômico e legível
5. **Ordem de deploy importa:** Jobs de init → aguardar conclusão → Deployments (evita conexões ao banco antes do schema existir)

---

*Documento gerado com base na análise completa do código-fonte, manifests Kubernetes, configurações Terraform e pipeline CI/CD do projeto ToggleMaster.*  
*Última atualização: 2026-04-29*
