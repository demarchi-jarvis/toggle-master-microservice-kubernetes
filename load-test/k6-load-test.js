import http from 'k6/http';
import { check, sleep, group } from 'k6';
import { Rate, Trend } from 'k6/metrics';

// ──────────────────────────────────────────────
// Configuração — ajuste INGRESS_URL para o IP/DNS
// do seu Ingress Controller no AKS
// ──────────────────────────────────────────────
const BASE_URL = __ENV.BASE_URL || 'http://localhost';
const API_KEY  = __ENV.API_KEY  || 'tm_key_service_internal_dev';

// Métricas customizadas
const evaluateErrors = new Rate('evaluate_errors');
const evaluateLatency = new Trend('evaluate_latency', true);

// ──────────────────────────────────────────────
// Cenários de carga para testar escalabilidade
// ──────────────────────────────────────────────
export const options = {
  scenarios: {
    // 1) Smoke test — validação básica
    smoke: {
      executor: 'constant-vus',
      vus: 5,
      duration: '30s',
      startTime: '0s',
      tags: { test_type: 'smoke' },
    },
    // 2) Ramp-up — carga crescente para observar HPA
    ramp_up: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '1m', target: 50 },
        { duration: '2m', target: 100 },
        { duration: '2m', target: 200 },
        { duration: '1m', target: 0 },
      ],
      startTime: '30s',
      tags: { test_type: 'ramp_up' },
    },
    // 3) Stress test — pico de carga
    stress: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '30s', target: 300 },
        { duration: '2m',  target: 300 },
        { duration: '30s', target: 0 },
      ],
      startTime: '7m',
      tags: { test_type: 'stress' },
    },
  },
  thresholds: {
    http_req_duration: ['p(95)<2000'],    // 95% das requests < 2s
    http_req_failed:   ['rate<0.05'],     // < 5% de falhas
    evaluate_errors:   ['rate<0.10'],     // < 10% de erros no /evaluate
    evaluate_latency:  ['p(99)<3000'],    // 99% do /evaluate < 3s
  },
};

// ──────────────────────────────────────────────
// Setup — cria dados de teste (flag + regra)
// ──────────────────────────────────────────────
export function setup() {
  const headers = {
    'Content-Type': 'application/json',
    'Authorization': `Bearer ${API_KEY}`,
  };

  // Criar flag de teste
  const flagPayload = JSON.stringify({
    name: 'load-test-flag',
    description: 'Flag criada pelo teste de carga k6',
    is_enabled: true,
  });
  const flagRes = http.post(`${BASE_URL}/flags/flags`, flagPayload, { headers });
  console.log(`Setup flag: status=${flagRes.status}`);

  // Criar regra de targeting
  const rulePayload = JSON.stringify({
    flag_name: 'load-test-flag',
    is_enabled: true,
    rules: {
      percentage: 100,
      conditions: [],
    },
  });
  const ruleRes = http.post(`${BASE_URL}/targeting/rules`, rulePayload, { headers });
  console.log(`Setup rule: status=${ruleRes.status}`);

  return { headers };
}

// ──────────────────────────────────────────────
// Cenário principal executado por cada VU
// ──────────────────────────────────────────────
export default function (data) {
  const headers = data.headers;
  const userId = `user-${__VU}-${__ITER}`;

  group('Health Checks', () => {
    const services = ['auth', 'flags', 'targeting', 'evaluate', 'analytics'];
    for (const svc of services) {
      const res = http.get(`${BASE_URL}/${svc}/health`);
      check(res, { [`${svc} health 200`]: (r) => r.status === 200 });
    }
  });

  group('Flag CRUD', () => {
    // Listar flags
    const listRes = http.get(`${BASE_URL}/flags/flags`, { headers });
    check(listRes, { 'list flags 200': (r) => r.status === 200 });

    // Buscar flag específica
    const getRes = http.get(`${BASE_URL}/flags/flags/load-test-flag`, { headers });
    check(getRes, { 'get flag 200': (r) => r.status === 200 });
  });

  group('Evaluate — endpoint crítico (HPA)', () => {
    const start = Date.now();
    const res = http.get(
      `${BASE_URL}/evaluate/evaluate?flag_name=load-test-flag&user_id=${userId}`
    );
    const latency = Date.now() - start;

    evaluateLatency.add(latency);
    const ok = check(res, { 'evaluate 200': (r) => r.status === 200 });
    evaluateErrors.add(!ok);
  });

  sleep(0.5);
}

// ──────────────────────────────────────────────
// Teardown — limpa dados de teste
// ──────────────────────────────────────────────
export function teardown(data) {
  const headers = data.headers;

  http.del(`${BASE_URL}/targeting/rules/load-test-flag`, null, { headers });
  http.del(`${BASE_URL}/flags/flags/load-test-flag`, null, { headers });
  console.log('Teardown: dados de teste removidos');
}
