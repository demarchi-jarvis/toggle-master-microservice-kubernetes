# Guia de Serviços — ToggleMaster

Mapa detalhado de cada microsserviço: estrutura de arquivos, lógica interna, convenções e como estender.

---

## auth-service (Go 1.21)

### Estrutura de arquivos

```
auth-service/
├── main.go       — App struct, conexão DB, registro de rotas
├── handlers.go   — healthHandler, validateKeyHandler, createKeyHandler, masterKeyAuthMiddleware
├── key.go        — generateAPIKey(), hashAPIKey()
├── go.mod        — dependências: pgx/v4, godotenv
├── Dockerfile    — multi-stage: golang:1.21-alpine → alpine:3.19
├── .dockerignore
└── db/
    └── init.sql  — CREATE TABLE api_keys + INSERT seed da service key
```

### App struct

```go
type App struct {
    DB        *sql.DB
    MasterKey string
}
```

Toda dependência é injetada via `App` — sem globals mutáveis.

### Lógica de autenticação

**Criar chave** (`key.go`):
```go
func generateAPIKey() (string, error) {
    bytes := make([]byte, 32)          // 256 bits de entropia
    rand.Read(bytes)
    return "tm_key_" + hex.EncodeToString(bytes), nil
}

func hashAPIKey(key string) string {
    hash := sha256.Sum256([]byte(key))
    return hex.EncodeToString(hash[:])  // 64 chars hex
}
```

**Validar chave** (`handlers.go`):
```go
keyHash := hashAPIKey(keyString)
err := a.DB.QueryRow(
    "SELECT id FROM api_keys WHERE key_hash = $1 AND is_active = true",
    keyHash,
).Scan(&id)
```

**Middleware de master key** (`handlers.go`):
```go
func (a *App) masterKeyAuthMiddleware(next http.Handler) http.Handler {
    return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
        keyString := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
        if keyString != a.MasterKey {
            http.Error(w, "Acesso não autorizado", http.StatusForbidden)
            return
        }
        next.ServeHTTP(w, r)
    })
}
```

### Como adicionar novo endpoint

1. Criar método em `handlers.go` com assinatura `func (a *App) nomeHandler(w http.ResponseWriter, r *http.Request)`
2. Registrar em `main.go`:
   ```go
   mux.HandleFunc("/novo-endpoint", app.nomeHandler)
   // ou com middleware:
   mux.Handle("/admin/novo", app.masterKeyAuthMiddleware(http.HandlerFunc(app.nomeHandler)))
   ```

---

## flag-service (Python 3.11 / Flask)

### Estrutura de arquivos

```
flag-service/
├── app.py          — Flask app, pool DB, middleware, 5 endpoints CRUD
├── requirements.txt — Flask, Werkzeug, psycopg2, gunicorn, requests
├── Dockerfile      — multi-stage Python
├── .dockerignore
└── db/
    └── init.sql    — CREATE TABLE flags + trigger updated_at
```

### Padrão de endpoint

```python
@app.route('/flags/<string:name>', methods=['PUT'])
@require_auth
def update_flag(name):
    data = request.get_json()
    # ... validação ...
    conn = None
    cur = None
    try:
        conn = pool.getconn()
        cur = conn.cursor(cursor_factory=RealDictCursor)
        cur.execute("UPDATE flags SET ... WHERE name = %s RETURNING *", (name,))
        result = cur.fetchone()
        conn.commit()
        return jsonify(result), 200
    except psycopg2.IntegrityError:
        if conn: conn.rollback()
        return jsonify({"error": "..."}), 409
    except Exception as e:
        if conn: conn.rollback()
        return jsonify({"error": "Erro interno", "details": str(e)}), 500
    finally:
        if cur: cur.close()
        if conn: pool.putconn(conn)
```

**Regras obrigatórias:**
- Sempre `pool.getconn()` / `pool.putconn()` em `finally`
- Sempre `conn.rollback()` antes de `pool.putconn()` em caso de erro
- `psycopg2.IntegrityError` tratado separadamente para retornar 409 (não 500)
- Queries parametrizadas com `%s` — nunca f-string ou concatenação

### Como adicionar novo endpoint

```python
@app.route('/flags/<string:name>/toggle', methods=['POST'])
@require_auth
def toggle_flag(name):
    conn = None
    cur = None
    try:
        conn = pool.getconn()
        cur = conn.cursor(cursor_factory=RealDictCursor)
        cur.execute(
            "UPDATE flags SET is_enabled = NOT is_enabled WHERE name = %s RETURNING *",
            (name,)
        )
        if cur.rowcount == 0:
            return jsonify({"error": "Flag não encontrada"}), 404
        result = cur.fetchone()
        conn.commit()
        return jsonify(result), 200
    except Exception as e:
        if conn: conn.rollback()
        log.error(f"Erro ao toggle flag '{name}': {e}")
        return jsonify({"error": "Erro interno"}), 500
    finally:
        if cur: cur.close()
        if conn: pool.putconn(conn)
```

---

## targeting-service (Python 3.11 / Flask)

### Estrutura de arquivos

```
targeting-service/
├── app.py          — idêntico ao flag-service em estrutura
├── requirements.txt
├── Dockerfile
├── .dockerignore
└── db/
    └── init.sql    — CREATE TABLE targeting_rules + trigger updated_at
```

### Diferença chave: campo `rules` é JSONB

```python
from psycopg2.extras import Json

cur.execute(
    "INSERT INTO targeting_rules (flag_name, is_enabled, rules, ...) "
    "VALUES (%s, %s, %s, ...) RETURNING *",
    (flag_name, is_enabled, Json(rules_obj))  # Json() serializa para JSONB
)
```

Ao ler, o `RealDictCursor` desserializa o JSONB automaticamente como dict Python.

---

## evaluation-service (Go 1.21)

### Estrutura de arquivos

```
evaluation-service/
├── main.go        — App struct, Redis, MessageSender, HTTP client, rotas
├── handlers.go    — healthHandler, evaluationHandler
├── evaluator.go   — getDecision, getCombinedFlagInfo, fetchFromServices, runEvaluationLogic, getDeterministicBucket
├── queue.go       — interface MessageSender
├── sqs.go         — SQSSender (AWS)
├── servicebus.go  — ServiceBusSender (Azure)
├── types.go       — Flag, TargetingRule, Rule, CombinedFlagInfo, NotFoundError
├── go.mod
├── go.sum
└── Dockerfile
```

### App struct (main.go)

```go
type App struct {
    RedisClient         *redis.Client
    MsgSender           MessageSender
    HttpClient          *http.Client
    FlagServiceURL      string
    TargetingServiceURL string
}
```

### Interface MessageSender (queue.go)

```go
type MessageSender interface {
    SendEvent(userID, flagName string, result bool) error
}
```

Para adicionar um novo provider de fila:
1. Criar `<provider>.go` com struct implementando `MessageSender`
2. Adicionar case no `switch cloudProvider` em `main.go`

### Como adicionar novo tipo de regra de targeting

Em `evaluator.go`, função `runEvaluationLogic`:

```go
func (a *App) runEvaluationLogic(info *CombinedFlagInfo, userID string) bool {
    if info.Flag == nil || !info.Flag.IsEnabled { return false }
    if info.Rule == nil || !info.Rule.IsEnabled { return true }

    rule := info.Rule.Rules
    switch rule.Type {
    case "PERCENTAGE":
        percentage, ok := rule.Value.(float64)
        if !ok { return false }
        return float64(getDeterministicBucket(userID+"|"+info.Flag.Name)) < percentage

    case "USER_LIST":  // ← adicionar aqui
        values, ok := rule.Value.([]interface{})
        if !ok { return false }
        for _, v := range values {
            if v.(string) == userID { return true }
        }
        return false
    }

    return false
}
```

### Fluxo completo de uma avaliação

```
evaluationHandler (handlers.go)
    │
    ├─ valida user_id e flag_name (query params)
    │
    ├─ getDecision(userID, flagName) → evaluator.go
    │      │
    │      ├─ getCombinedFlagInfo(flagName)
    │      │      │
    │      │      ├─ Redis GET "flag_info:<flagName>"
    │      │      │      ├─ HIT → unmarshal → return
    │      │      │      └─ MISS ↓
    │      │      │
    │      │      ├─ fetchFromServices(flagName)
    │      │      │      ├─ goroutine: fetchFlag → GET flag-service/flags/<name>
    │      │      │      └─ goroutine: fetchRule → GET targeting-service/rules/<name>
    │      │      │      └─ wg.Wait()
    │      │      │
    │      │      └─ Redis SET "flag_info:<flagName>" TTL=30s
    │      │
    │      └─ runEvaluationLogic(info, userID)
    │             └─ PERCENTAGE: getDeterministicBucket(userID+flagName) < value?
    │
    ├─ go SendEvent(userID, flagName, result) — não bloqueia
    │
    └─ json.Encode(EvaluationResponse{...})
```

---

## analytics-service (Python 3.11)

### Estrutura de arquivos

```
analytics-service/
├── app.py          — Flask /health + start_worker() + init_aws() / init_azure()
├── requirements.txt — boto3, azure-servicebus, azure-data-tables
└── Dockerfile
```

### Arquitetura interna

```python
# Startup
start_worker()          # ← chama init_aws() ou init_azure()
                        #   cria threading.Thread(daemon=True)
                        #   daemon=True garante que o processo encerra com o main

app.run(...)            # Flask serve /health na thread principal
```

**Por que thread e não processo separado?** Simplicidade — um único container, um único processo Python, duas threads. Para escalar o consumo, o K8s aumenta os pods (via HPA).

### Como adicionar novo provider

1. Criar funções `init_<provider>()` e `<provider>_worker_loop()`
2. Adicionar `elif CLOUD_PROVIDER == "<provider>"` em `start_worker()`

### Estrutura do worker AWS

```python
def aws_worker_loop(sqs, dynamo, queue_url, table_name):
    while True:
        response = sqs.receive_message(QueueUrl=queue_url, MaxNumberOfMessages=10, WaitTimeSeconds=20)
        for msg in response.get('Messages', []):
            body = json.loads(msg['Body'])
            dynamo.put_item(TableName=table_name, Item={...})
            sqs.delete_message(QueueUrl=queue_url, ReceiptHandle=msg['ReceiptHandle'])
```

**Garantia:** `delete_message` só é chamado após `put_item` bem-sucedido. Falha no DynamoDB = mensagem re-entregue pelo SQS.

---

## Dockerfiles — padrão

### Go (auth-service, evaluation-service)

```dockerfile
FROM golang:1.21-alpine AS builder
WORKDIR /app
COPY go.mod go.sum ./
COPY *.go ./
RUN go mod tidy && go mod download
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /binary-name .

FROM alpine:3.19
RUN apk --no-cache add ca-certificates   # necessário para HTTPS
COPY --from=builder /binary-name .
CMD ["./binary-name"]
```

**Por que `CGO_ENABLED=0`?** Gera binário estático, sem dependência de libc. Permite usar `alpine` mínima como runtime.

**Por que `ca-certificates`?** As chamadas HTTPS (AWS SDK, Azure SDK) precisam verificar certificados TLS.

### Python (flag, targeting, analytics)

```dockerfile
FROM python:3.11-slim AS builder
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.11-slim
WORKDIR /app
COPY --from=builder /install /usr/local
COPY . .
CMD ["gunicorn", "--bind", "0.0.0.0:<port>", "app:app"]
```

**Por que multi-stage no Python?** A imagem de build contém compiladores para pacotes com extensões C (psycopg2-binary). A imagem final fica menor sem essas ferramentas.
