# Guia de Prompts — ToggleMaster

Prompts prontos e incrementais para evoluir o projeto com Claude Code. Cada prompt é autocontido — pode ser usado isoladamente ou em sequência.

---

## Como usar

Cole o prompt diretamente no Claude Code dentro do diretório do projeto. O `CLAUDE.md` garante que o contexto já estará carregado.

Para referenciar bugs ou melhorias, use os IDs de `docs/IMPROVEMENTS.md` (ex: "implemente o item B").

---

## Correção de bugs

### Corrigir todos os bugs do evaluation-service (A, B, C, D)

```
Corrija os itens A, B, C e D do docs/IMPROVEMENTS.md no evaluation-service.

Resumo:
- A: substituir io/ioutil por io em evaluator.go
- B: adicionar separador "|" no getDeterministicBucket (userID + "|" + flagName)
- C: mover SERVICE_API_KEY de os.Getenv por request para o App struct em main.go
- D: criar o azservicebus.Sender uma vez em NewServiceBusSender e reutilizá-lo

Aplique todos de uma vez, verifique que o código compila e não há imports não utilizados.
```

### Corrigir bug E (analytics Azure)

```
Corrija o item E do docs/IMPROVEMENTS.md no analytics-service.

O problema: azure_process_message captura todas as exceções internamente,
fazendo com que receiver.complete_message(message) seja sempre chamado,
mesmo quando a escrita no Cosmos DB falhou.

Solução esperada: azure_process_message deve deixar exceções propagarem.
O azure_worker_loop deve chamar complete_message apenas após sucesso,
e apenas logar (não re-raise) em caso de falha, deixando o lock expirar.
```

---

## Novos tipos de regra de targeting

### Implementar USER_LIST

```
Implemente o suporte ao tipo de regra USER_LIST no evaluation-service.

Contexto: docs/BUSINESS_RULES.md seção "Tipos de regra". O campo rules no
targeting-service já aceita {"type": "USER_LIST", "values": ["u1", "u2"]},
mas runEvaluationLogic em evaluator.go não processa esse tipo.

O valor de Rule.Value para USER_LIST é um array de strings deserializado
do JSON como []interface{}. A lógica: se userID está em values → true.

Adicione o case em runEvaluationLogic. Não altere outros arquivos.
```

### Implementar tipo EMAIL_DOMAIN

```
Adicione suporte ao tipo de regra EMAIL_DOMAIN no targeting-service e
no evaluation-service.

Schema da regra:
{"type": "EMAIL_DOMAIN", "domain": "empresa.com"}

Comportamento: se o user_id passado para /evaluate terminar com "@empresa.com"
(case-insensitive), retorna true.

Arquivos a alterar:
1. docs/BUSINESS_RULES.md — documentar o novo tipo
2. evaluation-service/evaluator.go — adicionar case em runEvaluationLogic
3. evaluation-service/types.go — verificar se Rule struct precisa de ajuste
```

---

## Melhorias de performance

### Cache local no require_auth (item F)

```
Melhore o middleware require_auth em flag-service/app.py e targeting-service/app.py
para reduzir chamadas ao auth-service.

Problema atual: cada request autenticado faz 1 HTTP call ao auth-service.

Solução: implementar um cache em memória simples com TTL de 60 segundos.
Use um dict {key_hash: expiry_timestamp}. Antes de chamar o auth-service,
verifique se a chave já está no cache e ainda é válida.

Não use bibliotecas externas. Use threading.Lock para thread-safety.
Aplique a mesma mudança em ambos os serviços.

Mantenha o comportamento existente: chave inválida retorna 401.
```

### Invalidação explícita do cache Redis (item I)

```
Implemente invalidação explícita do cache Redis quando uma flag ou regra
é atualizada.

Contexto: o cache no evaluation-service tem TTL de 30s. Mudanças em flags
levam até 30s para propagar. Para uso crítico, isso pode ser problemático.

Plano:
1. Adicionar endpoint DELETE /cache/<flag_name> no evaluation-service
   que chama RedisClient.Del(ctx, "flag_info:<flag_name>")
2. Em flag-service/app.py e targeting-service/app.py, após commit bem-sucedido
   no update_flag/update_rule, fazer requests.delete(
   f"{EVALUATION_SERVICE_URL}/cache/{flag_name}", timeout=1)
   — ignorar falha (best-effort)
3. Adicionar EVALUATION_SERVICE_URL ao docker-compose.yml e ao k8s configmap
   de flag-service e targeting-service

Não alterar o comportamento do TTL — a invalidação é best-effort.
```

---

## Novos recursos

### Endpoint de toggle rápido de flag

```
Adicione endpoint POST /flags/<name>/toggle no flag-service que inverte
o is_enabled da flag sem precisar passar o valor no body.

Deve retornar o objeto da flag atualizado (igual ao PUT).
Deve respeitar o @require_auth.
Deve fazer um único UPDATE com is_enabled = NOT is_enabled.
```

### Listagem de eventos no analytics-service

```
Adicione endpoints de consulta ao analytics-service para o ambiente local
(DynamoDB/LocalStack).

Endpoints:
- GET /events?flag_name=X — lista eventos de uma flag (máx 100)
- GET /events/summary?flag_name=X — retorna {"true_count": N, "false_count": M}

Use boto3 para fazer scan com FilterExpression quando CLOUD_PROVIDER=aws.
Para CLOUD_PROVIDER=azure, use table_client.query_entities com filter.
Documentar os dois casos.
```

### Rate limiting no evaluation-service

```
Adicione rate limiting por IP no endpoint /evaluate do evaluation-service.

Requisitos:
- Máximo 100 requests por segundo por IP
- Usar Redis para armazenar contadores (chave: "ratelimit:<ip>:<segundo>")
- Retornar HTTP 429 quando exceder o limite
- Header X-RateLimit-Remaining na response

Implementar em handlers.go ou em um middleware separado middleware.go.
Não usar bibliotecas externas além das já presentes no go.mod.
```

---

## Observabilidade

### Métricas Prometheus no evaluation-service

```
Adicione métricas Prometheus ao evaluation-service.

Métricas desejadas:
- evaluation_requests_total (counter) — total de avaliações, labels: flag_name, result
- evaluation_cache_hits_total (counter) — cache hits no Redis
- evaluation_cache_misses_total (counter) — cache misses
- evaluation_duration_seconds (histogram) — latência da avaliação

Use a biblioteca github.com/prometheus/client_golang.
Adicione endpoint GET /metrics.
Não quebrar os endpoints existentes.
Atualizar go.mod e Dockerfile se necessário.
```

### Health check detalhado

```
Melhore o endpoint /health de todos os serviços para retornar status
de dependências.

Formato esperado:
{
  "status": "ok",
  "dependencies": {
    "postgres": "ok",
    "redis": "ok",          (só evaluation-service)
    "flag_service": "ok",   (só evaluation-service)
    "targeting_service": "ok"
  }
}

Se qualquer dependência falhar, retornar status "degraded" com HTTP 200
(não 500 — o serviço está vivo mas degradado).

Implementar em cada serviço de acordo com suas dependências.
Timeout de 2s para checks de dependências.
```

---

## Infraestrutura

### Adicionar Network Policy no Kubernetes

```
Adicione NetworkPolicy em cada namespace do Kubernetes para restringir
comunicação apenas ao necessário.

Regras:
- togglemaster-auth: recebe de togglemaster-flags, togglemaster-targeting
- togglemaster-flags: recebe de ingress-nginx, envia para togglemaster-auth
- togglemaster-targeting: recebe de ingress-nginx, envia para togglemaster-auth
- togglemaster-evaluation: recebe de ingress-nginx, envia para togglemaster-flags e togglemaster-targeting
- togglemaster-analytics: recebe apenas da fila (sem HTTP de outros serviços)

Crie arquivos k8s/<service>/network-policy.yaml para cada serviço.
Use spec.podSelector e spec.ingress/egress com namespaceSelector.
```

### Migrar de Basic para Standard no Service Bus

```
O Service Bus está em SKU Basic, que não suporta topics (somente queues)
e não tem dead-letter queue configurável.

Atualize terraform/servicebus.tf para:
1. Mudar SKU para Standard
2. Adicionar dead_lettering_on_message_expiration = true na queue
3. Aumentar max_delivery_count para 5 (era 10, reduzir para evitar spam)
4. Adicionar lock_duration = "PT1M" (1 minuto)

Documentar o impacto de custo no arquivo.
```

---

## Testes

### Testes unitários do evaluation-service

```
Crie testes unitários para o evaluation-service em Go.

Arquivo: evaluation-service/evaluator_test.go

Casos a testar em runEvaluationLogic:
1. Flag nil → false
2. Flag disabled → false
3. Flag enabled, sem regra → true
4. Flag enabled, regra disabled → true
5. Flag enabled, regra PERCENTAGE 100 → true para qualquer userID
6. Flag enabled, regra PERCENTAGE 0 → false para qualquer userID
7. Flag enabled, regra PERCENTAGE 50 → testar 10 userIDs e verificar consistência

Casos a testar em getDeterministicBucket:
1. Mesmo input → mesmo output (determinístico)
2. Output sempre entre 0 e 99
3. Distribuição razoavelmente uniforme (100 inputs → desvio < 20%)

Use apenas o pacote testing padrão. Não usar mocks de Redis ou HTTP.
```

### Teste de integração com Docker Compose

```
Crie um script shell scripts/test-e2e.sh que:

1. Aguarda todos os serviços ficarem healthy (loop com timeout de 60s)
2. Executa o fluxo completo:
   a. Criar flag via POST /flags
   b. Criar regra PERCENTAGE 100 via POST /rules
   c. Avaliar a flag e verificar result=true
   d. Desabilitar a flag via PUT /flags/<name>
   e. Avaliar novamente e verificar result=false (aguardar cache expirar ou usar nova flag)
   f. Deletar flag e regra
3. Verifica se há eventos no DynamoDB local após 5s da avaliação
4. Imprime PASS ou FAIL ao final

Usar apenas curl e awslocal (já disponível no container localstack).
```
