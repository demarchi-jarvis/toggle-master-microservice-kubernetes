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

  # ArgoCD exposto apenas internamente; acesso via: kubectl port-forward svc/argocd-server -n argocd 8080:80
  set {
    name  = "server.service.type"
    value = "ClusterIP"
  }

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
