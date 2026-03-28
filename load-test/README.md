# Teste de Carga — k6 (Grafana)

## Sobre

Utilizamos o [k6](https://k6.io/) para validar a escalabilidade da plataforma ToggleMaster.  
O teste foca no endpoint `/evaluate` (evaluation-service), que é o mais crítico e possui HPA configurado.

## Cenários

| Cenário   | Descrição                                             | VUs Máx | Duração |
|-----------|-------------------------------------------------------|---------|---------|
| **Smoke** | Validação básica com carga mínima                     | 5       | 30s     |
| **Ramp**  | Carga crescente para observar autoscaling (HPA)       | 200     | 6min    |
| **Stress**| Pico de 300 VUs simultâneos                           | 300     | 3min    |

## Thresholds (critérios de sucesso)

- **p(95) latência < 2s** para todas as requests
- **< 5% de falhas** HTTP
- **p(99) latência do /evaluate < 3s**
- **< 10% de erros** no endpoint /evaluate

## Execução Local

```bash
# Instalar k6 (macOS)
brew install k6

# Executar contra o Ingress (substituir IP)
k6 run \
  -e BASE_URL=http://<INGRESS_EXTERNAL_IP> \
  -e API_KEY=tm_key_service_internal_dev \
  load-test/k6-load-test.js
```

## Execução no Cluster (K8s Job)

```bash
# Aplicar o Job do k6 no cluster
kubectl apply -f k8s/11-load-test.yaml

# Acompanhar os logs do teste
kubectl logs -f job/k6-load-test -n togglemaster-loadtest

# Limpar após o teste
kubectl delete -f k8s/11-load-test.yaml
```

## Observando o HPA durante o teste

```bash
# Monitorar o HPA do evaluation-service em tempo real
kubectl get hpa -n togglemaster-evaluation -w

# Monitorar pods escalando
kubectl get pods -n togglemaster-evaluation -w
```

## Fluxo do Teste

1. **Setup**: cria uma flag (`load-test-flag`) e regra de targeting via API
2. **Iterações**: cada VU executa:
   - Health check em todos os serviços
   - CRUD de flags (listagem + busca)
   - Chamada ao `/evaluate` (endpoint crítico)
3. **Teardown**: remove flag e regra de teste

## Resultados Esperados

Ao executar o cenário **Ramp Up**, o HPA do evaluation-service deve:
- Detectar aumento de CPU acima de 70%
- Escalar de 2 para até 10 réplicas
- Após o teste, gradualmente reduzir de volta para 2 réplicas
