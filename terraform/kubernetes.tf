# ============================================================
# Kubernetes Resources — gerenciados pelo Terraform
#
# Estratégia: Terraform cria os recursos K8s com valores
# dinâmicos (connection strings, API keys). O ArgoCD gerencia
# apenas os objetos de aplicação (Deployment, Service, HPA).
#
# Ordem de dependência:
#   module.aks → namespaces → secrets/configmaps
#   module.gitops → ArgoCD Applications (bootstrap separado)
# ============================================================

locals {
  ns = {
    auth      = "togglemaster-auth"
    flags     = "togglemaster-flags"
    targeting = "togglemaster-targeting"
    evaluation = "togglemaster-evaluation"
    analytics = "togglemaster-analytics"
  }
}

# ---- Namespaces ----

resource "kubernetes_namespace" "togglemaster" {
  for_each = local.ns

  metadata {
    name = each.value
    labels = {
      "managed-by" = "terraform"
    }
  }

  depends_on = [module.aks]
}

# ---- monitoring-secrets: Application Insights (todas as namespaces) ----

resource "kubernetes_secret" "monitoring" {
  for_each = local.ns

  metadata {
    name      = "monitoring-secrets"
    namespace = each.value
  }

  data = {
    "appinsights-connection-string" = module.monitoring.connection_string
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- auth-kv-secrets ----

resource "kubernetes_secret" "auth_kv" {
  metadata {
    name      = "auth-kv-secrets"
    namespace = local.ns["auth"]
  }

  data = {
    DATABASE_URL = module.database.auth_connection_string
    MASTER_KEY   = var.master_key
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- flag-kv-secrets ----

resource "kubernetes_secret" "flag_kv" {
  metadata {
    name      = "flag-kv-secrets"
    namespace = local.ns["flags"]
  }

  data = {
    DATABASE_URL = module.database.flags_connection_string
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- targeting-kv-secrets ----

resource "kubernetes_secret" "targeting_kv" {
  metadata {
    name      = "targeting-kv-secrets"
    namespace = local.ns["targeting"]
  }

  data = {
    DATABASE_URL = module.database.targeting_connection_string
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- evaluation-kv-secrets ----

resource "kubernetes_secret" "evaluation_kv" {
  metadata {
    name      = "evaluation-kv-secrets"
    namespace = local.ns["evaluation"]
  }

  data = {
    REDIS_URL                          = module.messaging.redis_connection_string
    AZURE_SERVICEBUS_CONNECTION_STRING = module.messaging.servicebus_connection_string
    SERVICE_API_KEY                    = var.service_api_key
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- analytics-kv-secrets ----

resource "kubernetes_secret" "analytics_kv" {
  metadata {
    name      = "analytics-kv-secrets"
    namespace = local.ns["analytics"]
  }

  data = {
    AZURE_SERVICEBUS_CONNECTION_STRING = module.messaging.servicebus_connection_string
    AZURE_COSMOSDB_CONNECTION_STRING   = module.messaging.cosmosdb_connection_string
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- ConfigMap: evaluation-service ----

resource "kubernetes_config_map" "evaluation_app_config" {
  metadata {
    name      = "app-config"
    namespace = local.ns["evaluation"]
  }

  data = {
    "cloud-provider"        = "azure"
    "servicebus-queue-name" = module.messaging.servicebus_queue_name
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- ConfigMap: analytics-service ----

resource "kubernetes_config_map" "analytics_app_config" {
  metadata {
    name      = "app-config"
    namespace = local.ns["analytics"]
  }

  data = {
    "cloud-provider"        = "azure"
    "servicebus-queue-name" = module.messaging.servicebus_queue_name
    "cosmosdb-table-name"   = module.messaging.cosmosdb_table_name
  }

  depends_on = [kubernetes_namespace.togglemaster]
}

# ---- NGINX Ingress Controller ----
# Cria um Azure LoadBalancer com IP público que recebe requisições HTTP externas.
# Os Ingress resources nos gitops/manifests/ usam ingressClassName: nginx.

resource "helm_release" "nginx_ingress" {
  name             = "ingress-nginx"
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  version          = "4.10.1"
  namespace        = "ingress-nginx"
  create_namespace = true
  timeout          = 300

  set {
    name  = "controller.service.type"
    value = "LoadBalancer"
  }

  set {
    name  = "controller.service.annotations.service\\.beta\\.kubernetes\\.io/azure-load-balancer-health-probe-request-path"
    value = "/healthz"
  }

  depends_on = [module.aks]
}
