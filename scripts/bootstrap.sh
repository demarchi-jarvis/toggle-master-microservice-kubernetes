#!/usr/bin/env bash
# =============================================================================
# ToggleMaster — Bootstrap Completo (Fase 3)
#
# Uso:
#   ./scripts/bootstrap.sh                   # deploy completo
#   ./scripts/bootstrap.sh --skip-backend    # pula criação do storage de estado
#   ./scripts/bootstrap.sh --skip-tf         # pula terraform (só ArgoCD + smoke)
#   ./scripts/bootstrap.sh --smoke-only      # só smoke test (infra já existe)
#
# Pré-requisitos:
#   1. Azure CLI logado:  az login
#   2. Variáveis de ambiente obrigatórias (ver seção CONFIGURAÇÃO abaixo)
#   3. terraform >= 1.7, kubectl, helm instalados
#
# Variáveis obrigatórias:
#   ARM_SUBSCRIPTION_ID, ARM_CLIENT_ID, ARM_CLIENT_SECRET, ARM_TENANT_ID
#   POSTGRES_ADMIN_PASSWORD  (senha forte para os bancos)
#   MASTER_KEY               (chave admin do auth-service)
#   SERVICE_API_KEY          (chave interna entre serviços)
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TF_DIR="$ROOT_DIR/terraform"

# ── Cores para output ────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
ok()   { echo -e "${GREEN}✔ $*${NC}"; }
info() { echo -e "${CYAN}▶ $*${NC}"; }
warn() { echo -e "${YELLOW}⚠ $*${NC}"; }
fail() { echo -e "${RED}✘ $*${NC}"; exit 1; }

# ── Flags ────────────────────────────────────────────────────────────────────
SKIP_BACKEND=false
SKIP_TF=false
SMOKE_ONLY=false

for arg in "$@"; do
  case $arg in
    --skip-backend) SKIP_BACKEND=true ;;
    --skip-tf)      SKIP_TF=true ;;
    --smoke-only)   SMOKE_ONLY=true; SKIP_BACKEND=true; SKIP_TF=true ;;
    --help|-h)
      sed -n '3,25p' "$0" | sed 's/^# //'
      exit 0
      ;;
  esac
done

# ── Configurações (sobrescreva via env) ──────────────────────────────────────
TF_BACKEND_RG="${TF_BACKEND_RG:-rg-tfstate-togglemaster}"
TF_BACKEND_SA="${TF_BACKEND_SA:-satfstatetogglemaster}"
TF_BACKEND_CONTAINER="${TF_BACKEND_CONTAINER:-tfstate}"
LOCATION="${LOCATION:-eastus}"
AKS_CLUSTER="${AKS_CLUSTER:-aks-togglemaster-prod}"
AKS_RG="${AKS_RG:-rg-togglemaster-prod}"

# ── 0. Verificação de pré-requisitos ─────────────────────────────────────────
echo ""
echo "============================================="
echo "  ToggleMaster Bootstrap — Fase 3"
echo "============================================="
echo ""

info "Verificando pré-requisitos..."

for cmd in az terraform kubectl helm; do
  command -v "$cmd" &>/dev/null || fail "Comando '$cmd' não encontrado. Instale e tente novamente."
done
ok "Ferramentas CLI encontradas."

# Verifica variáveis obrigatórias
MISSING_VARS=()
for var in ARM_SUBSCRIPTION_ID ARM_CLIENT_ID ARM_CLIENT_SECRET ARM_TENANT_ID \
           POSTGRES_ADMIN_PASSWORD MASTER_KEY SERVICE_API_KEY; do
  [ -z "${!var:-}" ] && MISSING_VARS+=("$var")
done

if [ ${#MISSING_VARS[@]} -gt 0 ]; then
  fail "Variáveis obrigatórias não definidas: ${MISSING_VARS[*]}\n\nExporte-as antes de executar:\n  export ARM_SUBSCRIPTION_ID=...\n  export POSTGRES_ADMIN_PASSWORD=...\n  etc."
fi
ok "Variáveis de ambiente verificadas."

# ── 1. Terraform Backend (Storage Account) ────────────────────────────────────
if ! $SKIP_BACKEND; then
  info "Criando backend do Terraform (Azure Storage)..."

  # Login via service principal para o CLI do az (usado no Terraform também)
  az login --service-principal \
    -u "$ARM_CLIENT_ID" \
    -p "$ARM_CLIENT_SECRET" \
    --tenant "$ARM_TENANT_ID" \
    --output none

  az account set --subscription "$ARM_SUBSCRIPTION_ID" --output none

  # Cria resource group do backend (idempotente)
  az group create \
    --name "$TF_BACKEND_RG" \
    --location "$LOCATION" \
    --output none 2>/dev/null || true

  # Cria storage account (idempotente)
  az storage account create \
    --name "$TF_BACKEND_SA" \
    --resource-group "$TF_BACKEND_RG" \
    --sku Standard_LRS \
    --encryption-services blob \
    --output none 2>/dev/null || true

  # Cria container (idempotente)
  az storage container create \
    --name "$TF_BACKEND_CONTAINER" \
    --account-name "$TF_BACKEND_SA" \
    --output none 2>/dev/null || true

  ok "Backend do Terraform pronto."
else
  warn "Pulando criação do backend (--skip-backend)."
fi

# ── 2. Terraform Init ─────────────────────────────────────────────────────────
if ! $SKIP_TF; then
  info "Inicializando Terraform..."
  cd "$TF_DIR"

  terraform init -reconfigure \
    -backend-config="resource_group_name=$TF_BACKEND_RG" \
    -backend-config="storage_account_name=$TF_BACKEND_SA" \
    -backend-config="container_name=$TF_BACKEND_CONTAINER" \
    -backend-config="key=togglemaster-prod.tfstate" \
    -input=false
  ok "Terraform inicializado."

  # Variáveis compartilhadas do Terraform
  TF_VARS=(
    -var="subscription_id=$ARM_SUBSCRIPTION_ID"
    -var="postgres_admin_password=$POSTGRES_ADMIN_PASSWORD"
    -var="master_key=$MASTER_KEY"
    -var="service_api_key=$SERVICE_API_KEY"
  )

  # ── Stage 1: Infra Azure (AKS, DBs, Redis, Service Bus, Cosmos DB, Key Vault) ─
  info "Terraform Apply — Stage 1: Infraestrutura Azure..."
  terraform apply -auto-approve \
    -target=module.networking \
    -target=module.security   \
    -target=module.monitoring \
    -target=module.registry   \
    -target=module.aks        \
    -target=module.database   \
    -target=module.messaging  \
    "${TF_VARS[@]}"
  ok "Stage 1 concluído."

  # ── Stage 1b: Recursos Kubernetes (namespaces, secrets, configmaps, NGINX) ───
  info "Terraform Apply — Stage 1b: Recursos Kubernetes base + NGINX Ingress..."
  terraform apply -auto-approve \
    -target=helm_release.nginx_ingress            \
    -target=kubernetes_namespace.togglemaster     \
    -target=kubernetes_secret.monitoring          \
    -target=kubernetes_secret.auth_kv             \
    -target=kubernetes_secret.flag_kv             \
    -target=kubernetes_secret.targeting_kv        \
    -target=kubernetes_secret.evaluation_kv       \
    -target=kubernetes_secret.analytics_kv        \
    -target=kubernetes_config_map.evaluation_app_config \
    -target=kubernetes_config_map.analytics_app_config  \
    "${TF_VARS[@]}"
  ok "Stage 1b concluído."

  # ── Stage 2: ArgoCD via Helm ─────────────────────────────────────────────────
  info "Terraform Apply — Stage 2: ArgoCD via Helm..."
  terraform apply -auto-approve "${TF_VARS[@]}"
  ok "Stage 2 concluído. Toda a infraestrutura provisionada."

  cd "$ROOT_DIR"
fi

# ── 3. Configurar kubectl ──────────────────────────────────────────────────────
info "Configurando kubectl para o AKS..."

if ! az account show &>/dev/null; then
  az login --service-principal \
    -u "$ARM_CLIENT_ID" \
    -p "$ARM_CLIENT_SECRET" \
    --tenant "$ARM_TENANT_ID" \
    --output none
  az account set --subscription "$ARM_SUBSCRIPTION_ID" --output none
fi

az aks get-credentials \
  --resource-group "$AKS_RG" \
  --name "$AKS_CLUSTER" \
  --overwrite-existing \
  --output none
ok "kubectl configurado para cluster $AKS_CLUSTER."

# ── 4. Aguardar ArgoCD estar pronto ───────────────────────────────────────────
if ! $SKIP_TF; then
  info "Aguardando ArgoCD ficar disponível (até 5 min)..."
  kubectl wait --for=condition=available deployment/argocd-server \
    -n argocd --timeout=300s
  ok "ArgoCD pronto."
fi

# ── 5. Bootstrap das Applications ArgoCD ──────────────────────────────────────
info "Aplicando ArgoCD Applications (bootstrap GitOps)..."
kubectl apply -f "$ROOT_DIR/gitops/apps/"
ok "ArgoCD Applications aplicados. O ArgoCD vai sincronizar automaticamente."

# ── 6. Aguardar NGINX Ingress obter IP externo ────────────────────────────────
info "Aguardando IP externo do NGINX Ingress (até 3 min)..."
EXTERNAL_IP=""
for i in $(seq 1 36); do
  EXTERNAL_IP=$(kubectl get svc ingress-nginx-controller -n ingress-nginx \
    -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
  [ -n "$EXTERNAL_IP" ] && break
  [ $((i % 6)) -eq 0 ] && info "Ainda aguardando IP... (${i}s / 180s)"
  sleep 5
done

if [ -z "$EXTERNAL_IP" ]; then
  warn "IP externo ainda não disponível. Tente mais tarde:"
  warn "  kubectl get svc ingress-nginx-controller -n ingress-nginx"
else
  ok "IP externo: $EXTERNAL_IP"
fi

# ── 7. Aguardar pods dos serviços ficarem Ready ───────────────────────────────
info "Aguardando sincronização dos serviços via ArgoCD (até 8 min)..."
NAMESPACES=(togglemaster-auth togglemaster-flags togglemaster-targeting togglemaster-evaluation togglemaster-analytics)
SERVICES=(auth-service flag-service targeting-service evaluation-service analytics-service)

for i in "${!NAMESPACES[@]}"; do
  NS="${NAMESPACES[$i]}"
  SVC="${SERVICES[$i]}"
  info "  Aguardando $SVC em $NS..."
  kubectl wait --for=condition=available deployment/"$SVC" \
    -n "$NS" --timeout=480s 2>/dev/null || \
    warn "  $SVC não ficou Ready no tempo esperado. Verifique: kubectl get pods -n $NS"
done

echo ""
echo "============================================="
ok "Deploy concluído!"
echo "============================================="

if [ -n "$EXTERNAL_IP" ]; then
  echo ""
  echo "Endpoints disponíveis em: http://${EXTERNAL_IP}"
  echo ""
  echo "  Auth:       http://${EXTERNAL_IP}/auth/health"
  echo "  Flags:      http://${EXTERNAL_IP}/flags/health"
  echo "  Targeting:  http://${EXTERNAL_IP}/targeting/health"
  echo "  Evaluation: http://${EXTERNAL_IP}/evaluate/health"
  echo "  Analytics:  http://${EXTERNAL_IP}/analytics/health"
  echo ""
  echo "ArgoCD UI (port-forward):"
  echo "  kubectl port-forward svc/argocd-server -n argocd 8080:80"
  echo "  Acesse: http://localhost:8080"
  echo "  Senha:  kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d"
  echo ""

  # ── 8. Smoke Test automático ────────────────────────────────────────────────
  info "Executando smoke tests integrados..."
  export EXTERNAL_IP
  export API_KEY="${SERVICE_API_KEY}"
  "$SCRIPT_DIR/smoke-test.sh" "$EXTERNAL_IP"
else
  warn "IP externo não obtido. Execute o smoke test manualmente após obter o IP:"
  warn "  EXTERNAL_IP=\$(kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
  warn "  API_KEY=\"\$SERVICE_API_KEY\" ./scripts/smoke-test.sh \$EXTERNAL_IP"
fi
