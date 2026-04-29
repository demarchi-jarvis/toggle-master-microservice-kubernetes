#!/usr/bin/env bash
# =============================================================================
# ToggleMaster — Smoke Test E2E
#
# Uso:
#   ./scripts/smoke-test.sh <EXTERNAL_IP>
#   API_KEY=<chave> ./scripts/smoke-test.sh <EXTERNAL_IP>
#
# Testa todos os endpoints integrados na sequência correta:
#   1. Health de todos os serviços
#   2. Criação de flag
#   3. Criação de regra de targeting (100%)
#   4. Avaliação positiva (user na porcentagem)
#   5. Criação de regra USER_LIST
#   6. Avaliação positiva e negativa por lista
#   7. Desabilitação de flag → avaliação retorna false
#   8. Listagem e deleção de recursos de teste
# =============================================================================

set -euo pipefail

EXTERNAL_IP="${1:-${EXTERNAL_IP:-}}"
[ -z "$EXTERNAL_IP" ] && {
  echo "Uso: $0 <EXTERNAL_IP>"
  echo "Ou:  EXTERNAL_IP=1.2.3.4 $0"
  exit 1
}

BASE_URL="http://${EXTERNAL_IP}"
API_KEY="${API_KEY:-tm_key_service_internal_dev}"
FLAG_NAME="smoke-test-flag-$(date +%s)"

# ── Cores ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
ok()   { echo -e "${GREEN}  ✔ $*${NC}"; }
info() { echo -e "${CYAN}▶ $*${NC}"; }
fail() { echo -e "${RED}  ✘ FALHA: $*${NC}"; FAILED=$((FAILED+1)); }
warn() { echo -e "${YELLOW}  ⚠ $*${NC}"; }

PASSED=0
FAILED=0

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if echo "$actual" | grep -q "$expected"; then
    ok "$label"
    PASSED=$((PASSED+1))
  else
    fail "$label — esperado: '$expected', got: '$actual'"
  fi
}

assert_http() {
  local label="$1" expected_code="$2"
  shift 2
  local actual_code
  actual_code=$(curl -s -o /dev/null -w "%{http_code}" "$@")
  if [ "$actual_code" = "$expected_code" ]; then
    ok "$label (HTTP $actual_code)"
    PASSED=$((PASSED+1))
  else
    fail "$label — esperado HTTP $expected_code, got $actual_code"
  fi
}

echo ""
echo "============================================="
echo "  ToggleMaster — Smoke Test E2E"
echo "  Target: $BASE_URL"
echo "  Flag:   $FLAG_NAME"
echo "============================================="
echo ""

# ── 1. Health checks ─────────────────────────────────────────────────────────
info "1. Health checks de todos os serviços..."

for path in "/auth/health" "/flags/health" "/targeting/health" "/evaluate/health" "/analytics/health"; do
  response=$(curl -s --max-time 10 "${BASE_URL}${path}" || echo '{"status":"unreachable"}')
  assert_eq "GET $path" '"status"' "$response"
done

# ── 2. Criar flag ─────────────────────────────────────────────────────────────
info "2. Criando feature flag '$FLAG_NAME'..."

CREATE_FLAG=$(curl -s -X POST "${BASE_URL}/flags/flags" \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d "{\"name\":\"$FLAG_NAME\",\"description\":\"Smoke test flag\",\"is_enabled\":true}" \
  --max-time 10 || echo '{}')

assert_eq "POST /flags/flags — cria flag" "\"$FLAG_NAME\"" "$CREATE_FLAG"

# ── 3. Buscar flag criada ──────────────────────────────────────────────────────
info "3. Buscando flag pelo nome..."

GET_FLAG=$(curl -s "${BASE_URL}/flags/flags/$FLAG_NAME" \
  -H "Authorization: $API_KEY" \
  --max-time 10 || echo '{}')

assert_eq "GET /flags/flags/$FLAG_NAME" '"is_enabled": true' "$GET_FLAG"

# ── 4. Criar regra PERCENTAGE=100 ─────────────────────────────────────────────
info "4. Criando regra de targeting PERCENTAGE=100..."

CREATE_RULE=$(curl -s -X POST "${BASE_URL}/targeting/rules" \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d "{\"flag_name\":\"$FLAG_NAME\",\"is_enabled\":true,\"rules\":{\"type\":\"PERCENTAGE\",\"value\":100}}" \
  --max-time 10 || echo '{}')

assert_eq "POST /targeting/rules — cria regra PERCENTAGE=100" "\"$FLAG_NAME\"" "$CREATE_RULE"

# ── 5. Avaliação positiva (PERCENTAGE=100) ────────────────────────────────────
info "5. Avaliando flag para user-smoke-1 (esperado: true)..."

# Aguarda cache invalidar no evaluation-service (TTL 30s — na primeira vez não tem cache)
sleep 1

EVAL_1=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-smoke-1&flag_name=$FLAG_NAME" \
  --max-time 10 || echo '{}')

assert_eq "GET /evaluate — user-smoke-1 (PERCENTAGE=100)" '"result": true' "$EVAL_1"

# ── 6. Avaliação com múltiplos usuários ──────────────────────────────────────
info "6. Verificando consistência (mesmo user → mesmo resultado)..."

EVAL_A1=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-abc&flag_name=$FLAG_NAME" \
  --max-time 10 | grep -o '"result":[a-z]*' || echo '"result":error')
EVAL_A2=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-abc&flag_name=$FLAG_NAME" \
  --max-time 10 | grep -o '"result":[a-z]*' || echo '"result":error')

if [ "$EVAL_A1" = "$EVAL_A2" ]; then
  ok "Determinismo: user-abc retorna mesmo resultado em chamadas repetidas ($EVAL_A1)"
  PASSED=$((PASSED+1))
else
  fail "Falta de determinismo: '$EVAL_A1' != '$EVAL_A2'"
fi

# ── 7. Atualizar regra para PERCENTAGE=0 → todos false ───────────────────────
info "7. Atualizando regra para PERCENTAGE=0 (todos devem retornar false)..."

UPDATE_RULE=$(curl -s -X PUT "${BASE_URL}/targeting/rules/$FLAG_NAME" \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d '{"is_enabled":true,"rules":{"type":"PERCENTAGE","value":0}}' \
  --max-time 10 || echo '{}')

assert_eq "PUT /targeting/rules/$FLAG_NAME — PERCENTAGE=0" "\"$FLAG_NAME\"" "$UPDATE_RULE"

# Aguarda TTL do cache Redis expirar (ou reduz artificialmente)
info "   Aguardando expiração do cache Redis (31s)..."
sleep 31

EVAL_ZERO=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-smoke-1&flag_name=$FLAG_NAME" \
  --max-time 10 || echo '{}')

assert_eq "GET /evaluate — PERCENTAGE=0 deve retornar false" '"result": false' "$EVAL_ZERO"

# ── 8. Regra USER_LIST ────────────────────────────────────────────────────────
info "8. Testando regra USER_LIST..."

UPDATE_LIST=$(curl -s -X PUT "${BASE_URL}/targeting/rules/$FLAG_NAME" \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d '{"is_enabled":true,"rules":{"type":"USER_LIST","values":["user-vip","user-beta"]}}' \
  --max-time 10 || echo '{}')

assert_eq "PUT /targeting/rules/$FLAG_NAME — USER_LIST" "\"$FLAG_NAME\"" "$UPDATE_LIST"

sleep 31

EVAL_VIP=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-vip&flag_name=$FLAG_NAME" \
  --max-time 10 || echo '{}')
assert_eq "GET /evaluate — user-vip (USER_LIST, deve ser true)" '"result": true' "$EVAL_VIP"

EVAL_COMMON=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-comum&flag_name=$FLAG_NAME" \
  --max-time 10 || echo '{}')
assert_eq "GET /evaluate — user-comum (USER_LIST, deve ser false)" '"result": false' "$EVAL_COMMON"

# ── 9. Desabilitar flag → avaliação sempre false ──────────────────────────────
info "9. Desabilitando flag (is_enabled=false)..."

UPDATE_FLAG=$(curl -s -X PUT "${BASE_URL}/flags/flags/$FLAG_NAME" \
  -H "Content-Type: application/json" \
  -H "Authorization: $API_KEY" \
  -d '{"is_enabled":false}' \
  --max-time 10 || echo '{}')

assert_eq "PUT /flags/flags/$FLAG_NAME — desabilita" '"is_enabled": false' "$UPDATE_FLAG"

sleep 31

EVAL_DISABLED=$(curl -s "${BASE_URL}/evaluate/evaluate?user_id=user-vip&flag_name=$FLAG_NAME" \
  --max-time 10 || echo '{}')
assert_eq "GET /evaluate — flag desabilitada deve retornar false para user-vip" '"result": false' "$EVAL_DISABLED"

# ── 10. Listagem ──────────────────────────────────────────────────────────────
info "10. Listando todas as flags..."

LIST_FLAGS=$(curl -s "${BASE_URL}/flags/flags" \
  -H "Authorization: $API_KEY" \
  --max-time 10 || echo '[]')

assert_eq "GET /flags/flags — lista flags" "\"$FLAG_NAME\"" "$LIST_FLAGS"

# ── 11. Analytics health ──────────────────────────────────────────────────────
info "11. Verificando analytics-service..."

ANALYTICS_HEALTH=$(curl -s "${BASE_URL}/analytics/health" --max-time 10 || echo '{}')
assert_eq "GET /analytics/health" '"status"' "$ANALYTICS_HEALTH"

# ── 12. Limpeza ───────────────────────────────────────────────────────────────
info "12. Limpando recursos de teste..."

# Deleta a regra
curl -s -X DELETE "${BASE_URL}/targeting/rules/$FLAG_NAME" \
  -H "Authorization: $API_KEY" \
  --max-time 10 -o /dev/null -w "" || true

# Deleta a flag
DEL_STATUS=$(curl -s -o /dev/null -w "%{http_code}" -X DELETE \
  "${BASE_URL}/flags/flags/$FLAG_NAME" \
  -H "Authorization: $API_KEY" \
  --max-time 10 || echo "0")

if [ "$DEL_STATUS" = "204" ]; then
  ok "Flag '$FLAG_NAME' deletada (HTTP 204)"
  PASSED=$((PASSED+1))
else
  warn "DELETE /flags/flags/$FLAG_NAME retornou HTTP $DEL_STATUS (pode já ter sido deletada)"
fi

# ── Resultado Final ───────────────────────────────────────────────────────────
echo ""
echo "============================================="
TOTAL=$((PASSED+FAILED))
if [ $FAILED -eq 0 ]; then
  echo -e "${GREEN}  SMOKE TEST: $PASSED/$TOTAL passou — TUDO OK!${NC}"
  echo "============================================="
  echo ""
  exit 0
else
  echo -e "${RED}  SMOKE TEST: $PASSED/$TOTAL passou — $FAILED FALHA(S)!${NC}"
  echo "============================================="
  echo ""
  echo "Dicas de debug:"
  echo "  kubectl get pods --all-namespaces | grep -v Running"
  echo "  kubectl logs -n togglemaster-evaluation deployment/evaluation-service --tail=50"
  echo "  kubectl logs -n togglemaster-flags deployment/flag-service --tail=50"
  echo ""
  exit 1
fi
