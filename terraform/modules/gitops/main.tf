# ============================================================
# Módulo: GitOps
# ArgoCD instalado via Helm no AKS
# Equivalente ao conceito de ArgoCD no EKS
# ============================================================

resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "6.7.18"
  namespace        = "argocd"
  create_namespace = true
  timeout          = 600

  set {
    name  = "server.service.type"
    value = "LoadBalancer"
  }

  # Desabilita TLS interno (TLS feito pelo Ingress/NGINX em frente)
  set {
    name  = "configs.params.server\\.insecure"
    value = "true"
  }

  # Configura o repositório Git monitorado automaticamente
  set {
    name  = "configs.repositories.togglemaster.url"
    value = var.github_repo_url
  }

  set {
    name  = "configs.repositories.togglemaster.type"
    value = "git"
  }
}
