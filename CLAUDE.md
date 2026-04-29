# ToggleMaster — Guia para Claude Code

Este arquivo é lido automaticamente pelo Claude Code ao abrir o projeto. Ele contém as regras de trabalho, convenções e contexto necessário para operar neste repositório de forma eficaz e consistente.

---

## O que é este projeto

**ToggleMaster** é um sistema de **Feature Flags** (gerenciamento de funcionalidades) composto por 5 microsserviços independentes. Foi desenvolvido como FIAP Tech Challenge Fase 2.

O sistema permite:
- Criar e gerenciar feature flags (flags de funcionalidade)
- Definir regras de targeting (ex: liberar para 50% dos usuários)
- Avaliar em tempo real se uma flag está ativa para um usuário específico
- Registrar eventos de avaliação para analytics

**Documentação completa:** veja `docs/` para arquitetura, API, regras de negócio e infraestrutura.

---

## Stack e linguagens

| Serviço | Linguagem | Runtime | Porta |
|---------|-----------|---------|-------|
| auth-service | Go 1.21 | `net/http` nativo | 8001 |
| flag-service | Python 3.11 | Flask 2.2 + Gunicorn | 8002 |
| targeting-service | Python 3.11 | Flask 2.2 + Gunicorn | 8003 |
| evaluation-service | Go 1.21 | `net/http` nativo | 8004 |
| analytics-service | Python 3.11 | Flask 2.2 + thread daemon | 8005 |

**Infraestrutura:** Docker Compose (local), Terraform (Azure), Kubernetes AKS (produção), GitHub Actions (CI/CD), k6 (load test).

---

## Convenções obrigatórias

### Go (auth-service, evaluation-service)

- Usar injeção de dependência via `App struct` — nunca variáveis globais mutáveis (exceto `var ctx = context.Background()` no evaluation-service que já existe)
- Erros devem ser tratados explicitamente — nunca `_` descartando um erro que pode indicar falha real
- Usar `io.ReadAll` (não `ioutil.ReadAll`, depreciado desde Go 1.16)
- Novos campos de configuração lidos de env vars devem ser lidos **uma vez** no `main()` e passados para o `App struct` — nunca `os.Getenv()` dentro de handlers ou lógica de negócio
- Testes unitários para lógica de avaliação em `evaluator_test.go`

### Python (flag-service, targeting-service, analytics-service)

- Connection pool `SimpleConnectionPool` já inicializado — sempre usar `pool.getconn()` / `pool.putconn()` em `finally`
- Nunca concatenar strings diretamente em queries SQL — sempre usar parâmetros `%s`
- O decorator `@require_auth` deve ser aplicado em todos os endpoints que modificam estado
- Logging via `log = logging.getLogger(__name__)` — não usar `print()`
- Erros de banco: tratar `psycopg2.IntegrityError` separado de `Exception` genérico

### Kubernetes

- Cada serviço tem seu próprio namespace `togglemaster-<service>`
- Secrets nunca devem conter valores reais nos arquivos commitados — usar `REPLACE_WITH_*`
- ConfigMaps para dados não-sensíveis, Secrets para credenciais
- Novos serviços seguem o padrão: `secrets.yaml`, `configmap.yaml`, `deployment.yaml`, `ingress.yaml`

### Terraform

- Todos os recursos usam o prefixo `${local.prefix}` = `togglemaster-prod`
- Tags obrigatórias: `local.tags` (project, environment, managed_by=terraform)
- PostgreSQL vai em `var.postgres_location` (eastus2) — não em `var.location` (eastus)

---

## Como rodar localmente

```bash
cd /home/ubuntu/toggle-master-microservice-kubernetes
docker compose up -d --build

# Verificar saúde de todos os serviços
for p in 8001 8002 8003 8004 8005; do
  echo "Porta $p: $(curl -s http://localhost:$p/health)"
done
```

## Teste E2E mínimo

```bash
# 1. Criar flag
curl -s -X POST http://localhost:8002/flags \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"name":"minha-flag","description":"Teste","is_enabled":true}'

# 2. Criar regra (100% dos usuários)
curl -s -X POST http://localhost:8003/rules \
  -H "Content-Type: application/json" \
  -H "Authorization: tm_key_service_internal_dev" \
  -d '{"flag_name":"minha-flag","is_enabled":true,"rules":{"type":"PERCENTAGE","value":100}}'

# 3. Avaliar
curl -s "http://localhost:8004/evaluate?user_id=user-123&flag_name=minha-flag"
# Esperado: {"flag_name":"minha-flag","user_id":"user-123","result":true}
```

---

## Variáveis de ambiente (local)

| Var | Serviço | Valor local |
|-----|---------|-------------|
| `DATABASE_URL` | auth, flag, targeting | ver docker-compose.yml |
| `MASTER_KEY` | auth | `master-key-local-dev` |
| `SERVICE_API_KEY` | evaluation | `tm_key_service_internal_dev` |
| `REDIS_URL` | evaluation | `redis://redis:6379` |
| `CLOUD_PROVIDER` | evaluation, analytics | não definido → usa `aws` (LocalStack) |
| `AWS_ENDPOINT_URL` | evaluation, analytics | `http://localstack:4566` |

---

## Backlog de melhorias conhecidas

Detalhes completos em `docs/IMPROVEMENTS.md`. Resumo:

| ID | Severidade | Arquivo | Descrição |
|----|-----------|---------|-----------|
| A | Baixa | `evaluator.go` | `ioutil.ReadAll` depreciado |
| B | Média | `evaluator.go` | Risco de hash collision no bucket de usuário |
| C | Média | `evaluator.go` | `os.Getenv` dentro de handler (deve ir para App struct) |
| D | Média | `servicebus.go` | Novo sender criado a cada evento |
| E | Alta | `analytics/app.py` | Mensagem Azure completada mesmo com falha de escrita |
| F | Média | `flag/targeting app.py` | 1 HTTP call ao auth-service por request |
| G | Baixa | `docker-compose.yml` | LocalStack `latest` não reproduzível |

---

## Onde encontrar o quê

| Necessidade | Arquivo(s) |
|-------------|-----------|
| Arquitetura e fluxos | `docs/ARCHITECTURE.md` |
| Regras de negócio e avaliação | `docs/BUSINESS_RULES.md` |
| Todos os endpoints da API | `docs/API.md` |
| Schemas de banco de dados | `docs/DATA_MODEL.md` |
| Docker Compose + Terraform + K8s | `docs/INFRASTRUCTURE.md` |
| Pipeline CI/CD | `docs/CICD.md` |
| Backlog e bugs | `docs/IMPROVEMENTS.md` |
