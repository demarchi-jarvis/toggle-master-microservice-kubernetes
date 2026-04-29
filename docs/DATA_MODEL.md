# Data Model — ToggleMaster

Schemas de todos os bancos de dados, estrutura das mensagens de fila e formato dos dados no NoSQL.

---

## PostgreSQL — auth_db

**Servidor:** `postgres-auth` (local) / `pg-auth-togglemaster-prod` (Azure, eastus2)
**Banco:** `auth_db`
**Usuário:** `auth_user` (local) / `pgadmin` (Azure)

### Tabela: api_keys

```sql
CREATE TABLE IF NOT EXISTS api_keys (
    id          SERIAL PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    key_hash    VARCHAR(64) NOT NULL UNIQUE,   -- SHA-256 hex (64 chars)
    is_active   BOOLEAN DEFAULT true,
    created_at  TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);
```

| Coluna | Tipo | Notas |
|--------|------|-------|
| `id` | SERIAL | PK autoincrement |
| `name` | VARCHAR(100) | Label descritivo da chave. Não único. |
| `key_hash` | VARCHAR(64) | SHA-256 em hex da chave em texto plano. Único. |
| `is_active` | BOOLEAN | Soft delete. Chaves inativas rejeitadas no `/validate`. |
| `created_at` | TIMESTAMPTZ | Imutável após criação. |

**Sem `updated_at`** — o único estado mutável é `is_active`, mas não há endpoint de atualização ainda.

### Dado pré-seedado

```sql
INSERT INTO api_keys (name, key_hash) VALUES
('internal-service-key', '89fdbf4f02459989b93fb00449bd55d7b066727a94743b40e2d94c06b80175bb')
ON CONFLICT (key_hash) DO NOTHING;
```

O hash `89fdbf4f...` corresponde à chave `tm_key_service_internal_dev`.

**Como verificar:**
```python
import hashlib
hashlib.sha256(b"tm_key_service_internal_dev").hexdigest()
# → '89fdbf4f02459989b93fb00449bd55d7b066727a94743b40e2d94c06b80175bb'
```

---

## PostgreSQL — flags_db

**Servidor:** `postgres-apps` (local) / `pg-flags-togglemaster-prod` (Azure)
**Banco:** `flags_db`
**Usuário:** `apps_user` (local) / `pgadmin` (Azure)

### Tabela: flags

```sql
CREATE TABLE IF NOT EXISTS flags (
    id          SERIAL PRIMARY KEY,
    name        VARCHAR(100) UNIQUE NOT NULL,
    description TEXT,
    is_enabled  BOOLEAN NOT NULL DEFAULT false,
    created_at  TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

-- Trigger: atualiza updated_at automaticamente em cada UPDATE
CREATE OR REPLACE FUNCTION trigger_set_timestamp()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER set_timestamp
BEFORE UPDATE ON flags
FOR EACH ROW EXECUTE PROCEDURE trigger_set_timestamp();
```

| Coluna | Tipo | Notas |
|--------|------|-------|
| `id` | SERIAL | PK. Uso interno — clients devem usar `name` como chave |
| `name` | VARCHAR(100) | Chave de negócio. Único. Imutável após criação (sem endpoint de rename). |
| `description` | TEXT | Nullable. Atualizável via PUT. |
| `is_enabled` | BOOLEAN | Kill switch global. Default `false` (flags nascem desativadas). |
| `created_at` | TIMESTAMPTZ | Definido na criação. Imutável. |
| `updated_at` | TIMESTAMPTZ | Atualizado pelo trigger PostgreSQL em cada UPDATE. |

---

## PostgreSQL — targeting_db

**Servidor:** `postgres-apps` (local — mesmo servidor que flags_db!) / `pg-targeting-togglemaster-prod` (Azure — servidor separado)
**Banco:** `targeting_db`
**Usuário:** `apps_user` (local) / `pgadmin` (Azure)

### Tabela: targeting_rules

```sql
CREATE TABLE IF NOT EXISTS targeting_rules (
    id          SERIAL PRIMARY KEY,
    flag_name   VARCHAR(100) UNIQUE NOT NULL,
    is_enabled  BOOLEAN NOT NULL DEFAULT true,
    rules       JSONB NOT NULL,
    created_at  TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

-- Mesmo trigger do flags
CREATE TRIGGER set_timestamp
BEFORE UPDATE ON targeting_rules
FOR EACH ROW EXECUTE PROCEDURE trigger_set_timestamp();
```

| Coluna | Tipo | Notas |
|--------|------|-------|
| `id` | SERIAL | PK. Uso interno. |
| `flag_name` | VARCHAR(100) | Referência lógica à flag (sem FK real). Único — 1 regra por flag. |
| `is_enabled` | BOOLEAN | Se `false`, a regra é ignorada (equivale a 100% dos usuários). Default `true`. |
| `rules` | JSONB | Objeto extensível com `type` e parâmetros. Obrigatório. |
| `created_at` | TIMESTAMPTZ | Imutável. |
| `updated_at` | TIMESTAMPTZ | Trigger automático. |

### Schemas do campo `rules` (JSONB)

```json
// PERCENTAGE — porcentagem de usuários
{
  "type": "PERCENTAGE",
  "value": 50
}

// USER_LIST — lista explícita (schema definido, avaliação não implementada)
{
  "type": "USER_LIST",
  "values": ["user-a", "user-b", "user-c"]
}
```

**Importante:** não há FK entre `targeting_rules.flag_name` e `flags.name`. A consistência é responsabilidade da aplicação. Deletar uma flag não deleta automaticamente sua regra.

---

## Redis — Cache de Avaliação

**Servidor:** `redis:7-alpine` (local) / `redis-togglemaster-prod` (Azure, Basic C0)
**Porta:** 6379

### Chave de cache

```
flag_info:<flag_name>
```

**Exemplo:** `flag_info:enable-new-checkout`

### Valor (JSON serializado)

```json
{
  "Flag": {
    "id": 1,
    "name": "enable-new-checkout",
    "description": "Novo fluxo de checkout",
    "is_enabled": true
  },
  "Rule": {
    "id": 1,
    "flag_name": "enable-new-checkout",
    "is_enabled": true,
    "rules": {
      "type": "PERCENTAGE",
      "value": 50
    }
  }
}
```

Quando não há regra para a flag, `"Rule"` é `null`.

**TTL:** 30 segundos (constante `CACHE_TTL` em `evaluation-service/evaluator.go`)

---

## Fila de Mensagens

### AWS SQS (ambiente local via LocalStack)

- **Queue name:** `evaluation-events`
- **Queue URL:** `http://localstack:4566/000000000000/evaluation-events`
- **Tipo:** Standard Queue (sem ordenação garantida)

### Azure Service Bus (produção)

- **Namespace:** `sb-togglemaster-prod`
- **Queue:** `evaluation-events`
- **Max delivery count:** 10
- **Lock duration:** 30 segundos

### Formato da mensagem (JSON)

```json
{
  "user_id": "user-123",
  "flag_name": "enable-new-checkout",
  "result": true,
  "timestamp": "2026-04-29T15:30:00.123456789Z"
}
```

| Campo | Tipo | Origem |
|-------|------|--------|
| `user_id` | string | Query param da requisição `/evaluate` |
| `flag_name` | string | Query param da requisição `/evaluate` |
| `result` | boolean | Resultado calculado pela lógica de avaliação |
| `timestamp` | RFC3339 UTC | `time.Now().UTC()` no evaluation-service (Go) |

---

## NoSQL — DynamoDB (local)

**Tabela:** `EvaluationEvents`
**Região:** `us-east-1`
**Billing:** PAY_PER_REQUEST (sem provisionamento)

### Schema

```
Partition Key: event_id (S)
```

| Atributo | Tipo DynamoDB | Notas |
|----------|--------------|-------|
| `event_id` | S (String) | UUID v4 gerado pelo analytics-service |
| `user_id` | S | Copiado da mensagem da fila |
| `flag_name` | S | Copiado da mensagem da fila |
| `result` | BOOL | Copiado da mensagem da fila |
| `timestamp` | S | ISO 8601 copiado da mensagem da fila |

---

## NoSQL — Cosmos DB (produção Azure)

**Account:** `cosmos-togglemaster-prod`
**API:** Table API (compatível com Azure Table Storage)
**Table:** `EvaluationEvents`
**Throughput:** 400 RU (provisionado)
**Consistency:** Session

### Schema

| Atributo | Tipo | Notas |
|----------|------|-------|
| `PartitionKey` | String | = `flag_name` (distribui eventos por flag) |
| `RowKey` | String | = UUID v4 gerado pelo analytics-service |
| `user_id` | String | Copiado da mensagem |
| `flag_name` | String | Redundante com PartitionKey, mas facilita queries |
| `result` | Boolean | Copiado da mensagem |
| `timestamp` | String | ISO 8601 copiado da mensagem |

**Estratégia de PartitionKey:** usar `flag_name` garante que todos os eventos de uma mesma flag ficam na mesma partição, facilitando queries de analytics por flag. Pode causar hot partition se uma flag tiver volume muito alto — considerar `flag_name + data` para partições maiores.

---

## Diagrama de relacionamento de dados

```
api_keys (auth_db)
  id | name | key_hash | is_active
         ↑
         │ validação via HTTP (sem FK)
         │
flags (flags_db)           targeting_rules (targeting_db)
  id | name (UK)  ←── flag_name (UK) ←── sem FK real
  description              is_enabled
  is_enabled               rules (JSONB)
         │
         │ lidos pelo evaluation-service
         │ resultado → Redis cache (30s)
         │             flag_info:<name>
         │
         └──→ EvaluationEvent (DynamoDB / Cosmos DB)
                event_id | user_id | flag_name | result | timestamp
```
