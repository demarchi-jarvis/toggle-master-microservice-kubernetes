# Backlog de Melhorias — ToggleMaster

Registro de bugs conhecidos, débitos técnicos e melhorias planejadas. Cada item tem ID único para rastreamento nos prompts.

---

## Como usar este documento

Ao pedir uma melhoria, referencie o ID: **"implemente o item B"** ou **"resolva os bugs A, C e D do evaluation-service"**.

Ao completar um item, mover para a seção "Concluídos" com data e descrição da solução.

---

## Bugs — Alta Severidade

### [E] analytics-service: mensagem Azure completada mesmo com falha de escrita

**Arquivo:** `analytics-service/app.py`
**Função:** `azure_process_message` + `azure_worker_loop`

**Problema:**
```python
def azure_worker_loop(sb_client, queue_name, table_client):
    with sb_client.get_queue_receiver(...) as receiver:
        for message in receiver:
            azure_process_message(table_client, message)  # captura TODAS as exceções internamente
            receiver.complete_message(message)             # chamado SEMPRE, mesmo com falha
```

`azure_process_message` tem `except Exception as e: log.error(...)` que engole qualquer exceção sem re-raise. Resultado: se o Cosmos DB falhar, o evento é perdido silenciosamente — a mensagem é completada e removida da fila.

**Comportamento correto:** `complete_message` só deve ser chamado após escrita bem-sucedida. Em caso de falha, deixar a mensagem expirar o lock para que o Service Bus a re-entregue.

**Solução:**
```python
def azure_process_message(table_client, message):
    body = json.loads(str(message))
    event_id = str(uuid.uuid4())
    entity = { ... }
    table_client.create_entity(entity=entity)  # deixar exceção propagar
    log.info(f"Evento {event_id} salvo no Cosmos DB Table.")

def azure_worker_loop(sb_client, queue_name, table_client):
    while True:
        try:
            with sb_client.get_queue_receiver(...) as receiver:
                for message in receiver:
                    try:
                        azure_process_message(table_client, message)
                        receiver.complete_message(message)
                    except Exception as e:
                        log.error(f"Falha ao processar mensagem: {e}")
                        # Não chama complete_message → lock expira → re-entrega
        except Exception as e:
            log.error(f"Erro no loop Service Bus: {e}")
            time.sleep(10)
```

---

## Bugs — Média Severidade

### [B] evaluation-service: risco de hash collision no bucket de usuário

**Arquivo:** `evaluation-service/evaluator.go:179`
**Função:** `getDeterministicBucket`

**Problema:**
```go
userBucket := getDeterministicBucket(userID + flagName)
```

Sem separador, `userID="ab"` + `flagName="c"` produz o mesmo hash que `userID="a"` + `flagName="bc"`. Na prática improvável, mas matematicamente incorreto.

**Solução:**
```go
userBucket := getDeterministicBucket(userID + "|" + flagName)
```

**Impacto ao aplicar:** usuários que estavam no bucket X podem passar para outro bucket. Se a flag já estava em produção com usuários, ~0.1% pode mudar de grupo. Aplicar apenas quando não houver usuários em rollout gradual ativo.

---

### [C] evaluation-service: `SERVICE_API_KEY` lida por request via `os.Getenv`

**Arquivo:** `evaluation-service/evaluator.go:107,133`
**Funções:** `fetchFlag`, `fetchRule`

**Problema:**
```go
func (a *App) fetchFlag(flagName string) (*Flag, error) {
    apiKey := os.Getenv("SERVICE_API_KEY")  // chamado a cada request
    ...
}
```

`os.Getenv` é uma syscall. Lida em todo request é um overhead desnecessário. Além disso, vai contra a convenção do projeto de ler configs uma vez no `main()`.

**Solução:**
1. Adicionar campo `ServiceAPIKey string` ao `App struct` em `main.go`
2. Ler via `os.Getenv("SERVICE_API_KEY")` no `main()` e passar para `App`
3. Substituir `os.Getenv("SERVICE_API_KEY")` por `a.ServiceAPIKey` nos dois locais

---

### [D] evaluation-service: novo `sender` criado a cada `SendEvent` no Service Bus

**Arquivo:** `evaluation-service/servicebus.go`
**Função:** `SendEvent`

**Problema:**
```go
func (s *ServiceBusSender) SendEvent(...) error {
    sender, err := s.client.NewSender(s.queueName, nil)  // nova conexão por evento
    defer sender.Close(context.Background())
    ...
}
```

Criar e destruir um sender por evento tem overhead de handshake AMQP. Para alto volume de avaliações, isso degrada performance.

**Solução:** criar o sender uma vez no `NewServiceBusSender` e reutilizá-lo:
```go
type ServiceBusSender struct {
    sender *azservicebus.Sender
}

func NewServiceBusSender(connStr, queueName string) (*ServiceBusSender, error) {
    client, _ := azservicebus.NewClientFromConnectionString(connStr, nil)
    sender, _ := client.NewSender(queueName, nil)
    return &ServiceBusSender{sender: sender}, nil
}
```

---

### [F] flag-service + targeting-service: `require_auth` faz HTTP ao auth-service em todo request

**Arquivo:** `flag-service/app.py`, `targeting-service/app.py`
**Função:** decorator `require_auth`

**Problema:**
```python
def require_auth(f):
    def decorated(*args, **kwargs):
        response = requests.get(f"{AUTH_SERVICE_URL}/validate", headers=..., timeout=3)
        ...
```

Cada request autenticado gera 1 chamada HTTP adicional ao auth-service. Problemas:
1. **Latência:** adiciona ~5-15ms por request
2. **SPOF:** se o auth-service cair, flag-service e targeting-service ficam inacessíveis
3. **Amplificação de carga:** N requests → N calls ao auth-service

**Solução — validação local com cache:**
Implementar o mesmo algoritmo SHA-256 do auth-service localmente, com cache TTL de 60s dos hashes válidos. O banco de hashes pode ser mantido em memória ou consultado diretamente no PostgreSQL.

**Alternativa mais simples:** compartilhar a lógica de hash e verificar contra o banco de auth diretamente (elimina round-trip HTTP, mas acoplamento de banco).

---

## Débitos Técnicos — Baixa Severidade

### [A] evaluation-service: `ioutil.ReadAll` depreciado

**Arquivo:** `evaluation-service/evaluator.go:8`

**Problema:**
```go
import "io/ioutil"
...
body, _ := ioutil.ReadAll(resp.Body)
```

`io/ioutil` foi depreciado no Go 1.16. O substituto direto é `io.ReadAll`.

**Solução:**
```go
import "io"
...
body, _ := io.ReadAll(resp.Body)
```

Mudança puramente cosmética — sem impacto funcional.

---

### [G] docker-compose.yml: LocalStack usa tag `latest`

**Arquivo:** `docker-compose.yml:61`

**Problema:**
```yaml
localstack:
  image: localstack/localstack:latest
```

Tag `latest` não é reproduzível — builds em datas diferentes podem usar versões diferentes do LocalStack, causando comportamento inconsistente.

**Solução:** fixar em uma versão específica:
```yaml
localstack:
  image: localstack/localstack:3.4
```

---

## Melhorias Futuras (não bugs)

### [H] Implementar tipo de regra USER_LIST

**Prioridade:** Média
**Arquivo:** `evaluation-service/evaluator.go` — função `runEvaluationLogic`

O schema JSONB já suporta `{"type": "USER_LIST", "values": [...]}` mas a avaliação não implementa esse caso:

```go
case "USER_LIST":
    values, ok := rule.Value.([]interface{})
    if !ok { return false }
    for _, v := range values {
        if v.(string) == userID { return true }
    }
    return false
```

---

### [I] Invalidação explícita do cache Redis

**Prioridade:** Baixa
**Arquivo:** `flag-service/app.py`, `targeting-service/app.py`

Quando uma flag ou regra é atualizada via `PUT`, o cache Redis associado continua válido por até 30 segundos. Para casos onde a propagação imediata é necessária, os serviços poderiam chamar o evaluation-service para invalidar o cache:

```python
# No PUT de flag/targeting, após commit:
import requests
requests.delete(f"{EVALUATION_SERVICE_URL}/cache/{flag_name}")
```

Requer adicionar endpoint `DELETE /cache/<flag_name>` no evaluation-service.

---

### [J] Endpoint de listagem de eventos no analytics-service

**Prioridade:** Baixa
**Arquivo:** `analytics-service/app.py`

O analytics-service não expõe consultas. Para análise de dados de avaliação, adicionar endpoints:
- `GET /events?flag_name=X` — eventos de uma flag
- `GET /events/stats?flag_name=X` — contagem de true/false por flag

---

### [K] Testes unitários e de integração

**Prioridade:** Alta (faltante)

Nenhum serviço tem testes automatizados. Prioridade sugerida:
1. `evaluation-service` — testar `runEvaluationLogic` e `getDeterministicBucket`
2. `flag-service` — testar endpoints com banco em memória
3. `auth-service` — testar `generateAPIKey` e `hashAPIKey`

---

### [L] Observabilidade: métricas e tracing

**Prioridade:** Média

O sistema não tem métricas de aplicação (apenas logs). Melhorias:
- Prometheus metrics no evaluation-service: latência de avaliação, cache hit rate, erros por serviço
- Distributed tracing (OpenTelemetry) para rastrear requests E2E
- Dashboard Grafana com cache hit rate, throughput, latência p95/p99

---

## Concluídos

Nenhum item concluído ainda. Este espaço será preenchido conforme as melhorias forem implementadas.

---

## Template para novo item

```markdown
### [ID] Título curto e descritivo

**Arquivo:** `caminho/do/arquivo.ext:linha`
**Função/Handler:** nome da função

**Problema:**
Descrição técnica do problema com código de exemplo.

**Solução:**
Código ou abordagem para corrigir.

**Impacto ao aplicar:** (opcional) efeitos colaterais ou cuidados.
```
