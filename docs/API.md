# API Reference — ToggleMaster

Todos os endpoints, parâmetros, exemplos de request/response e códigos de erro.

---

## Convenções

- **Base URL local:** `http://localhost:<porta>`
- **Base URL AKS:** `http://<INGRESS_IP>/<prefixo>`
- **Autenticação:** header `Authorization: <api-key>` (sem prefixo `Bearer` nos serviços Python; com `Bearer ` no auth-service Go)
- **Content-Type:** `application/json` em todos os POSTs e PUTs
- **Timestamps:** ISO 8601 com timezone (`2026-04-29T15:30:00.000000Z`)

### Diferença local vs AKS

| Ambiente | URL de exemplo |
|----------|---------------|
| Docker Compose | `http://localhost:8002/flags` |
| AKS via Ingress | `http://<IP>/flags/flags` |

No AKS, o Ingress NGINX faz rewrite: `/flags/(.*)` → `/$1` no flag-service. Por isso o prefixo `/flags/` aparece no path externo mas não dentro do container.

---

## auth-service (porta 8001 / `/auth`)

### GET /health

Verifica saúde do serviço.

**Autenticação:** não requer

```
GET http://localhost:8001/health
```

**Response 200:**
```json
{"status": "ok"}
```

---

### GET /validate

Valida se uma API key é válida e está ativa. Chamado internamente por flag-service e targeting-service.

**Autenticação:** `Authorization: Bearer <api-key>`

```
GET http://localhost:8001/validate
Authorization: Bearer tm_key_service_internal_dev
```

**Response 200:**
```json
{"message": "Chave válida"}
```

**Response 401:**
```
Chave de API inválida ou inativa
```

---

### POST /admin/keys

Cria uma nova API key. A chave em texto plano é retornada apenas nesta resposta.

**Autenticação:** `Authorization: Bearer <MASTER_KEY>`

**Request:**
```json
{
  "name": "meu-servico-externo"
}
```

**Response 201:**
```json
{
  "name": "meu-servico-externo",
  "key": "tm_key_a1b2c3d4e5f6...",
  "message": "Guarde esta chave com segurança! Você não poderá vê-la novamente."
}
```

**Response 400:** campo `name` ausente
**Response 403:** MASTER_KEY incorreta
**Response 500:** erro interno ao gerar ou salvar a chave

---

## flag-service (porta 8002 / `/flags`)

Todos os endpoints abaixo requerem `Authorization: <api-key>`.

### GET /health

```
GET http://localhost:8002/health
```

**Response 200:**
```json
{"status": "ok"}
```

---

### POST /flags

Cria uma nova feature flag.

**Request:**
```json
{
  "name": "enable-new-checkout",
  "description": "Novo fluxo de checkout com upsell",
  "is_enabled": false
}
```

| Campo | Obrigatório | Tipo | Regra |
|-------|-------------|------|-------|
| `name` | sim | string | Único, max 100 chars, kebab-case recomendado |
| `description` | não | string | Padrão: `""` |
| `is_enabled` | não | boolean | Padrão: `false` |

**Response 201:**
```json
{
  "id": 1,
  "name": "enable-new-checkout",
  "description": "Novo fluxo de checkout com upsell",
  "is_enabled": false,
  "created_at": "2026-04-29T15:30:00.000000+00:00",
  "updated_at": "2026-04-29T15:30:00.000000+00:00"
}
```

**Response 400:** `name` ausente
**Response 401:** API key inválida
**Response 409:** flag com esse `name` já existe
**Response 500:** erro interno

---

### GET /flags

Lista todas as feature flags, ordenadas por nome.

```
GET http://localhost:8002/flags
Authorization: tm_key_service_internal_dev
```

**Response 200:**
```json
[
  {
    "id": 1,
    "name": "enable-new-checkout",
    "description": "...",
    "is_enabled": true,
    "created_at": "...",
    "updated_at": "..."
  }
]
```

---

### GET /flags/:name

Busca uma flag específica pelo nome.

```
GET http://localhost:8002/flags/enable-new-checkout
```

**Response 200:** objeto da flag (mesmo schema do POST 201)
**Response 404:** `{"error": "Flag não encontrada"}`

---

### PUT /flags/:name

Atualiza `description` e/ou `is_enabled` de uma flag. O campo `updated_at` é atualizado automaticamente pelo trigger do PostgreSQL.

**Request (mínimo 1 campo):**
```json
{
  "is_enabled": true
}
```

```json
{
  "description": "Nova descrição",
  "is_enabled": false
}
```

**Response 200:** objeto da flag atualizado
**Response 400:** nenhum campo válido enviado
**Response 404:** flag não encontrada

---

### DELETE /flags/:name

Remove uma feature flag permanentemente.

```
DELETE http://localhost:8002/flags/enable-new-checkout
```

**Response 204:** sem corpo
**Response 404:** flag não encontrada

---

## targeting-service (porta 8003 / `/targeting`)

Todos os endpoints requerem `Authorization: <api-key>`.

### GET /health

```
GET http://localhost:8003/health
```

**Response 200:** `{"status": "ok"}`

---

### POST /rules

Cria uma regra de targeting para uma flag. Cada flag pode ter no máximo uma regra.

**Request:**
```json
{
  "flag_name": "enable-new-checkout",
  "is_enabled": true,
  "rules": {
    "type": "PERCENTAGE",
    "value": 50
  }
}
```

| Campo | Obrigatório | Tipo | Regra |
|-------|-------------|------|-------|
| `flag_name` | sim | string | Deve corresponder a uma flag existente (sem FK real) |
| `rules` | sim | object | Objeto JSONB com `type` e parâmetros |
| `is_enabled` | não | boolean | Padrão: `true` |

**Tipos de regra válidos:**

| `type` | Campos adicionais | Descrição |
|--------|------------------|-----------|
| `PERCENTAGE` | `value` (number 0-100) | Porcentagem de usuários |
| `USER_LIST` | `values` (array de strings) | Lista explícita (não implementado na avaliação) |

**Response 201:**
```json
{
  "id": 1,
  "flag_name": "enable-new-checkout",
  "is_enabled": true,
  "rules": {"type": "PERCENTAGE", "value": 50},
  "created_at": "2026-04-29T15:30:00.000000+00:00",
  "updated_at": "2026-04-29T15:30:00.000000+00:00"
}
```

**Response 400:** campos obrigatórios ausentes
**Response 409:** já existe uma regra para esta flag

---

### GET /rules/:flag_name

Busca a regra de targeting de uma flag.

```
GET http://localhost:8003/rules/enable-new-checkout
```

**Response 200:** objeto da regra (mesmo schema do POST 201)
**Response 404:** `{"error": "Regra não encontrada"}`

---

### PUT /rules/:flag_name

Atualiza `rules` e/ou `is_enabled` da regra.

**Request (mínimo 1 campo):**
```json
{
  "rules": {"type": "PERCENTAGE", "value": 100},
  "is_enabled": true
}
```

**Response 200:** objeto da regra atualizado
**Response 400:** nenhum campo válido
**Response 404:** regra não encontrada

---

### DELETE /rules/:flag_name

Remove a regra de targeting de uma flag.

```
DELETE http://localhost:8003/rules/enable-new-checkout
```

**Response 204:** sem corpo
**Response 404:** regra não encontrada

---

## evaluation-service (porta 8004 / `/evaluate`)

### GET /health

**Autenticação:** não requer

**Response 200:** `{"status": "ok"}`

---

### GET /evaluate

Avalia se uma feature flag está ativa para um usuário específico. **Endpoint principal do sistema.**

**Autenticação:** não requer (público por design — avaliação de flags é uma operação de leitura de alta frequência)

```
GET http://localhost:8004/evaluate?user_id=user-123&flag_name=enable-new-checkout
```

| Parâmetro | Obrigatório | Tipo | Descrição |
|-----------|-------------|------|-----------|
| `user_id` | sim | string | Identificador do usuário. Pode ser UUID, email, ID numérico, etc. |
| `flag_name` | sim | string | Nome exato da flag (case-sensitive) |

**Response 200:**
```json
{
  "flag_name": "enable-new-checkout",
  "user_id": "user-123",
  "result": true
}
```

**Response 400:** parâmetros ausentes
```json
{"error": "user_id e flag_name são obrigatórios"}
```

**Response 502:** erro ao consultar serviços dependentes
```json
{"error": "Erro interno ao avaliar a flag"}
```

**Comportamento por cenário:**

| Situação | Resultado |
|----------|-----------|
| Flag não existe | `false` (fail-safe) |
| Flag existe, `is_enabled=false` | `false` (kill switch) |
| Flag existe, `is_enabled=true`, sem regra de targeting | `true` (100% dos usuários) |
| Flag existe, `is_enabled=true`, regra `is_enabled=false` | `true` (regra desativada = sem targeting) |
| Flag existe, regra `PERCENTAGE=50`, usuário no bucket 0-49 | `true` |
| Flag existe, regra `PERCENTAGE=50`, usuário no bucket 50-99 | `false` |

**Cache:** resultado cacheado por 30s no Redis (chave `flag_info:<flagName>`). O `user_id` influencia apenas o cálculo do bucket, não o cache — o cache guarda a definição da flag+regra, não o resultado por usuário.

---

## analytics-service (porta 8005 / `/analytics`)

### GET /health

**Autenticação:** não requer

**Response 200:** `{"status": "ok"}`

Único endpoint HTTP. O serviço não expõe consultas aos eventos — a análise é feita diretamente no DynamoDB/Cosmos DB.

---

## Códigos de erro comuns

| Código | Significado | Ação recomendada |
|--------|-------------|------------------|
| 400 | Payload inválido ou parâmetro ausente | Verificar campos obrigatórios |
| 401 | API key inválida ou ausente | Verificar header Authorization |
| 403 | MASTER_KEY incorreta (somente auth-service) | Verificar configuração |
| 404 | Recurso não encontrado | Verificar se o nome está correto |
| 409 | Conflito — recurso já existe (ex: nome de flag duplicado) | Usar PUT para atualizar |
| 500 | Erro interno do servidor | Verificar logs do serviço |
| 502 | evaluation-service não conseguiu consultar dependências | Verificar saúde dos serviços |
| 503 | auth-service indisponível (timeout de conexão) | Verificar saúde do auth-service |
| 504 | Timeout na chamada ao auth-service | Verificar latência de rede entre serviços |

---

## Exemplos de fluxo completo

### Liberar flag para 25% dos usuários

```bash
# 1. Criar flag (desabilitada por padrão)
curl -s -X POST http://localhost:8002/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"name":"new-dashboard","description":"Novo dashboard experimental"}'

# 2. Criar regra de targeting — 25%
curl -s -X POST http://localhost:8003/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"flag_name":"new-dashboard","is_enabled":true,"rules":{"type":"PERCENTAGE","value":25}}'

# 3. Habilitar a flag
curl -s -X PUT http://localhost:8002/flags/new-dashboard \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"is_enabled":true}'

# 4. Avaliar para diferentes usuários
curl -s "http://localhost:8004/evaluate?user_id=alice&flag_name=new-dashboard"
curl -s "http://localhost:8004/evaluate?user_id=bob&flag_name=new-dashboard"

# 5. Desligar emergencialmente (kill switch)
curl -s -X PUT http://localhost:8002/flags/new-dashboard \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"is_enabled":false}'
```

### Criar nova API key para cliente externo

```bash
curl -s -X POST http://localhost:8001/admin/keys \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer master-key-local-dev" \
  -d '{"name":"cliente-app-mobile"}'

# Salvar a chave retornada — não poderá ser recuperada depois
```
