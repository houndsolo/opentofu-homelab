# --- Monitoring sources for the VM stack (mon01/02 scrape from outside the cluster) ------------------------------
# Design: vault reports/monitoring-k8s-plan-2026-11-30.md. Prometheus, Mimir, Loki and Grafana stay on VMs so they
# keep working while the cluster doesn't; the cluster only runs the exporters that must live on it.
# - node-exporter (DaemonSet, host network :9100) -> job "node" over lylat-telemetry
# - kube-state-metrics (+ CNPG / cert-manager custom resources) on LB IP 10.101.0.30:8080, mon01/02 only
# - ServiceAccount prometheus-external: a read-only token for the kubelets (:10250), the API server, scheduler and
#   controller-manager /metrics and pod discovery (ceph-csi, cilium-operator). Token + cluster CA go to
#   inventory/auto.tfvars.secret/k8s-metrics.secret.auto.tfvars.json, which roots/monitoring-config links.

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = "monitoring"
    labels = {
      # node-exporter needs the host network, host PID and hostPath mounts.
      "pod-security.kubernetes.io/enforce" = "privileged"
    }
  }
}

resource "helm_release" "node_exporter" {
  name       = "node-exporter"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-node-exporter"
  version    = var.versions.node_exporter
  values     = [file("${local.manifests}/monitoring/values-node-exporter.yaml")]
}

resource "helm_release" "kube_state_metrics" {
  name       = "kube-state-metrics"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-state-metrics"
  version    = var.versions.kube_state_metrics
  values     = [file("${local.manifests}/monitoring/values-kube-state-metrics.yaml")]
}

resource "kubernetes_service_account_v1" "prometheus_external" {
  metadata {
    name      = "prometheus-external"
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }
}

resource "kubernetes_cluster_role_v1" "prometheus_external" {
  metadata {
    name = "prometheus-external"
  }
  # kubelet /metrics, /metrics/cadvisor, /metrics/probes (webhook authz: nodes/metrics).
  rule {
    api_groups = [""]
    resources  = ["nodes/metrics"]
    verbs      = ["get"]
  }
  # Pod discovery for the host-network exporters without a fixed node set (ceph-csi, cilium-operator).
  rule {
    api_groups = [""]
    resources  = ["pods", "nodes"]
    verbs      = ["get", "list", "watch"]
  }
  # API server, scheduler and controller-manager /metrics (the latter two delegate authorization to the API).
  rule {
    non_resource_urls = ["/metrics", "/metrics/slis"]
    verbs             = ["get"]
  }
}

resource "kubernetes_cluster_role_binding_v1" "prometheus_external" {
  metadata {
    name = "prometheus-external"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role_v1.prometheus_external.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.prometheus_external.metadata[0].name
    namespace = kubernetes_service_account_v1.prometheus_external.metadata[0].namespace
  }
}

# Long-lived token (the Secret type; a TokenRequest token would expire and break the VM-side scrape).
resource "kubernetes_secret_v1" "prometheus_external_token" {
  metadata {
    name        = "prometheus-external-token"
    namespace   = kubernetes_namespace_v1.monitoring.metadata[0].name
    annotations = { "kubernetes.io/service-account.name" = kubernetes_service_account_v1.prometheus_external.metadata[0].name }
  }
  type                           = "kubernetes.io/service-account-token"
  wait_for_service_account_token = true
}

# For roots/monitoring-config (secrets shared between roots: local_sensitive_file, never remote state).
resource "local_sensitive_file" "k8s_metrics" {
  filename        = "${path.module}/../../inventory/auto.tfvars.secret/k8s-metrics.secret.auto.tfvars.json"
  file_permission = "0600"
  content = jsonencode({
    k8s_metrics = {
      # lookup: the mocked provider in tests/ returns no data; a real empty token shows as 401s on the scrapes.
      token = lookup(kubernetes_secret_v1.prometheus_external_token.data, "token", "")
      ca    = lookup(kubernetes_secret_v1.prometheus_external_token.data, "ca.crt", "")
    }
  })
}

# In-cluster Alloy (only what can't be collected from outside): pod logs per node, Kubernetes events and pod-IP
# metrics. Pushes to Loki / Mimir behind their lylat-telemetry VIPs (10.55.18.101, 10.55.17.103). The configs live in
# our own ConfigMaps: the chart's configMap.content goes through Helm's tpl, which would eat the Alloy configs' Go
# templates ({{ ... }} in stage.template). The config's hash goes on the pod template, so a change shows in the
# plan and rolls the pods (the chart's config-reloader would also pick it up).
locals {
  alloy_configs = {
    alloy-logs    = file("${local.manifests}/monitoring/alloy-logs.alloy")
    alloy-cluster = file("${local.manifests}/monitoring/alloy-cluster.alloy")
  }
}

resource "kubernetes_config_map_v1" "alloy" {
  for_each = local.alloy_configs
  metadata {
    name      = "${each.key}-config"
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }
  data = { "config.alloy" = each.value }
}

resource "helm_release" "alloy" {
  for_each   = local.alloy_configs
  name       = each.key
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = var.versions.alloy
  values = [
    file("${local.manifests}/monitoring/values-${each.key}.yaml"),
    yamlencode({
      alloy      = { configMap = { create = false, name = kubernetes_config_map_v1.alloy[each.key].metadata[0].name, key = "config.alloy" } }
      controller = { podAnnotations = { "lylat.space/config-sha256" = sha256(each.value) } }
    }),
  ]
}

moved {
  from = helm_release.alloy_cluster
  to   = helm_release.alloy["alloy-cluster"]
}
