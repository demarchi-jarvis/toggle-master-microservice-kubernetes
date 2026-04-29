# Regras de Negócio — ToggleMaster

Este documento descreve toda a lógica de negócio do sistema: como flags são avaliadas, como autenticação funciona, como regras de targeting são processadas e quais são as garantias do sistema.

---

## 1. Feature Flags

### O que é uma Feature Flag

Uma feature flag é uma chave que permite **ligar ou desligar funcionalidades** sem fazer deploy. Cada flag tem:

| Campo | Tipo | Regra |
|-------|------|-------|
| `name` | `VARCHAR(100)` | Chave de negócio única. Imutável após criação. Formato recomendado: kebab-case (ex: `enable-new-checkout`) |
| `description` | `TEXT` | Descrição livre. Atualizável. |
| `is_enabled` | `BOOLEAN` | Kill switch global. `false` desativa para **todos**. Default: `false`. |
| `created_at` | `TIMESTAMPTZ` | Definido na criação. Imutável. |
| `updated_at` | `TIMESTAMPTZ` | Atualizado automaticamente por trigger do PostgreSQL a cada `UPDATE`. |

### Kill Switch Global

`is_enabled = false` **sempre** resulta em `false` na avaliação, independentemente de qualquer regra de targeting. É o controle de emergência para desligar uma funcionalidade instantaneamente (após o TTL do cache Redis de 30 segundos expirar).

---

## 2. Regras de Targeting

### O que é uma regra de targeting

Uma regra de targeting define **qual subconjunto de usuários** vê a flag quando ela está habilitada. Relação com flags: **1 flag → no máximo 1 regra**.

| Campo | Tipo | Regra |
|-------|------|-------|
| `flag_name` | `VARCHAR(100)` | FK lógica para a flag (não há FK real). Chave única da tabela. |
| `is_enabled` | `BOOLEAN` | Se a regra está ativa. `false` = flag libera para **100% dos usuários**. |
| `rules` | `JSONB` | Objeto com `type` e parâmetros da regra. Extensível. |

### Tipos de regra

#### PERCENTAGE — Porcentagem de usuários

```json
{ "type": "PERCENTAGE", "value": 50 }
```

Libera a flag para `value`% dos usuários. A atribuição de bucket é **determinística**: o mesmo usuário sempre recebe o mesmo resultado para a mesma flag.

**Algoritmo de bucket:**
1. Concatena `userID + flagName` (sem separador — ver `docs/IMPROVEMENTS.md` item B)
2. Calcula SHA-1 do resultado
3. Lê os primeiros 4 bytes como `uint32` big-endian
4. Aplica `mod 100` → bucket entre 0 e 99
5. Se `bucket < value` → `true`

**Exemplo:** `value=50` → usuários com bucket 0–49 recebem `true`, 50–99 recebem `false`.

**Propriedades garantidas:**
- Determinístico: mesma entrada → mesmo resultado, sempre
- Estável: adicionar novos usuários não muda a distribuição dos existentes
- Uniforme: distribuição estatisticamente equilibrada sobre SHA-1

#### USER_LIST — Lista explícita de usuários (não implementado)

```json
{ "type": "USER_LIST", "values": ["user-a", "user-b", "user-c"] }
```

Schema definido, avaliação não implementada no `runEvaluationLogic` de `evaluator.go`.

---

## 3. Lógica de Avaliação Completa

A avaliação de `GET /evaluate?user_id=X&flag_name=Y` segue este fluxograma:

```
flag_name → busca flag
               │
               ▼
        flag existe?
        ├─ NÃO → result = false (NotFoundError → safe default)
        └─ SIM ↓
               │
        flag.is_enabled?
        ├─ NÃO → result = false (kill switch)
        └─ SIM ↓
               │
        busca regra de targeting
               │
        regra existe E is_enabled?
        ├─ NÃO → result = true (sem targeting = 100% dos usuários)
        └─ SIM ↓
               │
        regra.rules.type?
        └─ "PERCENTAGE" ↓
               │
        bucket(userID + flagName) < value?
        ├─ SIM → result = true
        └─ NÃO → result = false
```

**Princípio de fail-safe:** qualquer erro nos serviços downstream (flag não encontrada, timeout) resulta em `false`. O sistema nunca "falha aberto".

---

## 4. Cache de Avaliação

O evaluation-service cacheia a combinação `(flag + regra de targeting)` no Redis para evitar chamadas repetidas.

| Propriedade | Valor |
|-------------|-------|
| Chave Redis | `flag_info:<flagName>` |
| TTL | 30 segundos |
| Conteúdo | JSON com `Flag` + `TargetingRule` combinados |
| Estratégia | Cache-aside: lê → miss → busca → escreve |

**Consequência:** mudanças em flags ou regras levam até 30 segundos para propagar para todos os usuários.

**Cache MISS:** as duas chamadas (flag-service + targeting-service) são feitas **em paralelo** via goroutines com `sync.WaitGroup`. Timeout do HTTP client: 5 segundos.

---

## 5. Autenticação e API Keys

### Modelo de segurança

- Nunca o texto plano de uma API key é armazenado
- O banco guarda apenas o hash SHA-256 da chave
- A chave em texto plano é retornada **uma única vez** na criação — se perdida, uma nova deve ser criada
- A chave interna entre serviços é pré-seedada no banco com hash conhecido

### Hierarquia de chaves

| Tipo | Variável | Quem usa | Onde é armazenado |
|------|----------|----------|-------------------|
| Master Key | `MASTER_KEY` | Administrador do sistema | Env var / K8s Secret |
| API Key | gerada via `/admin/keys` | Clientes externos e serviços | Hash no PostgreSQL |
| Service Key | `SERVICE_API_KEY` | evaluation-service → flag/targeting | Env var / K8s Secret + hash no DB |

### Fluxo de validação

```
Requisição com "Authorization: Bearer <key>"
    │
    ▼
auth-service.validateKeyHandler
    │
    ├── hashAPIKey(key) → SHA-256 hex string
    │
    └── SELECT id FROM api_keys WHERE key_hash = $1 AND is_active = true
            │
            ├── Encontrado → HTTP 200
            └── Não encontrado → HTTP 401
```

### Criação de API Key

```
POST /auth/admin/keys  Authorization: Bearer <MASTER_KEY>
{
  "name": "meu-servico"
}
→ {
  "name": "meu-servico",
  "key": "tm_key_<64 chars hex>",  ← retornada UMA VEZ
  "message": "Guarde esta chave com segurança!"
}
```

---

## 6. Eventos de Analytics

Cada avaliação gera um evento que é persistido para análise posterior.

### Schema do evento

| Campo | Tipo | Origem |
|-------|------|--------|
| `event_id` | UUID | Gerado pelo analytics-service no consumo |
| `user_id` | String | Parâmetro da requisição de avaliação |
| `flag_name` | String | Parâmetro da requisição de avaliação |
| `result` | Boolean | Resultado da avaliação |
| `timestamp` | ISO 8601 UTC | Gerado pelo evaluation-service no envio |

### Formato da mensagem na fila (JSON)

```json
{
  "user_id": "user-123",
  "flag_name": "enable-new-checkout",
  "result": true,
  "timestamp": "2026-04-29T15:30:00.123Z"
}
```

### Garantias de entrega

**AWS SQS (local):** mensagem deletada da fila somente após escrita bem-sucedida no DynamoDB. Em caso de falha, o SQS re-entrega após o visibility timeout.

**Azure Service Bus (produção):** `complete_message` chamado após `create_entity`. **Bug conhecido (E):** exceções dentro de `azure_process_message` são capturadas internamente, fazendo com que `complete_message` seja chamado mesmo com falha. Ver `docs/IMPROVEMENTS.md`.

---

## 7. Contratos entre serviços

### evaluation-service → flag-service

```
GET /flags/<flag_name>
Authorization: Bearer <SERVICE_API_KEY>

Resposta 200:
{
  "id": 1,
  "name": "enable-checkout",
  "description": "...",
  "is_enabled": true,
  "created_at": "...",
  "updated_at": "..."
}

Resposta 404: flag não existe → evaluation retorna false (safe default)
```

### evaluation-service → targeting-service

```
GET /rules/<flag_name>
Authorization: Bearer <SERVICE_API_KEY>

Resposta 200:
{
  "id": 1,
  "flag_name": "enable-checkout",
  "is_enabled": true,
  "rules": {"type": "PERCENTAGE", "value": 50},
  "created_at": "...",
  "updated_at": "..."
}

Resposta 404: sem regra → evaluation retorna true (100% dos usuários)
```

### flag-service / targeting-service → auth-service

```
GET /validate
Authorization: Bearer <qualquer api-key>

Resposta 200: {"message": "Chave válida"}
Resposta 401: chave inválida ou inativa
```

---

## 8. Limites e configurações

| Configuração | Valor | Onde mudar |
|-------------|-------|-----------|
| TTL do cache Redis | 30 segundos | `evaluator.go` constante `CACHE_TTL` |
| Timeout HTTP entre serviços | 5 segundos | `main.go` do evaluation-service `http.Client{Timeout}` |
| Pool de conexões PostgreSQL | min=1, max=5 | `app.py` de flag e targeting service |
| Long-poll SQS | 20 segundos | `analytics/app.py` `WaitTimeSeconds` |
| Long-poll Service Bus | 20 segundos | `analytics/app.py` `max_wait_time` |
| Bucket de usuário | 0–99 | `getDeterministicBucket` em `evaluator.go` |
