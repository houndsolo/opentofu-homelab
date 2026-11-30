# Scrapes of the Talos cluster lylat-k8s, from mon01/02 (outside the cluster: they keep working, and alerting,
# while etcd or the API is down). Design: vault reports/monitoring-k8s-plan-2026-11-30.md.
# - Over lylat-telemetry (on-link, the nodes' 10.55.100.x): etcd (:2381 http), node-exporter (job "node", via
#   var.targets.node), kubelet + cAdvisor (:10250), API server (:6443), scheduler (:10259), controller-manager
#   (:10257), Cilium agent (:9962), Envoy (:9964), Hubble (:9965).
# - Through the lylat-obs <-> lylat-k8s leak: kube-state-metrics on its LB IP; ceph-csi and cilium-operator on the
#   node zone IPs (host network), found by pod discovery against the API server.
# The token jobs (kubelet, API, scheduler, controller-manager, discovery) need var.k8s_metrics (roots/talos-addons
# writes it); without it only etcd, node, Cilium and kube-state-metrics are scraped.
locals {
  k8s_enabled       = var.kubernetes != null
  k8s_token_enabled = local.k8s_enabled && nonsensitive(var.k8s_metrics != null)
  k8s               = local.k8s_enabled ? var.kubernetes : { cluster = "", api_server = "", kube_state_metrics = null, nodes = [] }
  k8s_cp            = [for n in local.k8s.nodes : n if n.role == "controlplane"]
  k8s_conf          = "/etc/prometheus/k8s" # in the container (backend_conf/prometheus/k8s on the VM)
  k8s_token_auth    = { credentials_file = "${local.k8s_conf}/token" }

  k8s_labels = { cluster = local.k8s.cluster }
  # Static target list per port: host = node name, role = controlplane/worker.
  k8s_static = {
    for name, port in { etcd = 2381, apiserver = 6443, scheduler = 10259, controller_manager = 10257 } :
    name => [for n in local.k8s_cp : { targets = ["${n.address}:${port}"], labels = merge(local.k8s_labels, { host = n.host, role = n.role }) }]
  }
  k8s_all = {
    for name, port in { kubelet = 10250, cilium_agent = 9962, cilium_envoy = 9964, hubble = 9965 } :
    # Cilium agent: also node + k8s_app="cilium", the labels Cilium's own dashboards (and its ServiceMonitor) use.
    name => [for n in local.k8s.nodes : { targets = ["${n.address}:${port}"], labels = merge(local.k8s_labels, { host = n.host, role = n.role }, name == "cilium_agent" ? { node = n.host, k8s_app = "cilium" } : {}) }]
  }
  k8s_tls_insecure = { insecure_skip_verify = true } # kubelet, scheduler, controller-manager: self-signed serving certs
  # API server: its cert carries the SAN "kubernetes" (always) and is signed by the cluster CA.
  k8s_tls_api = { ca_file = "${local.k8s_conf}/ca.crt", server_name = "kubernetes" }

  # Big histograms nobody charts: request/response sizes, the API server's own view of etcd (etcd's metrics cover
  # it), admission and flow-control latencies.
  k8s_apiserver_drop = [{
    source_labels = ["__name__"]
    regex         = "apiserver_(request_body_size_bytes|response_sizes|watch_events_sizes|watch_events_dispatch_duration_seconds|watch_list_duration_seconds|request_sli_duration_seconds|admission_.*_seconds|flowcontrol_.*_seconds|storage_.*_seconds)_bucket|etcd_request_duration_seconds_bucket|etcd_request_objects_count_bucket|apiserver_watch_cache_.*_bucket|informer_processing_latency_seconds_bucket|kubernetes_feature_enabled"
    action        = "drop"
  }]
  # cAdvisor: keep CPU, memory, network, OOM and throttling; drop per-device/fs/tasks detail.
  k8s_cadvisor_drop = [{
    source_labels = ["__name__"]
    regex         = "container_(tasks_state|memory_failures_total|blkio_.*|fs_.*|file_descriptors|sockets|threads|threads_max|ulimits_soft|last_seen|start_time_seconds|spec_cpu_period|spec_cpu_shares|spec_memory_swap_limit_bytes|spec_memory_reservation_limit_bytes|memory_mapped_file|memory_kernel_usage|pressure_.*)"
    action        = "drop"
  }]

  # Every component: one series per feature gate (~750 each).
  k8s_common_drop = [{ source_labels = ["__name__"], regex = "kubernetes_feature_enabled", action = "drop" }]
  # Envoy (Gateway): connection-level histograms per upstream cluster; request time and counters stay.
  k8s_envoy_drop = [{
    source_labels = ["__name__"]
    regex         = "envoy_cluster_(upstream_cx_length_ms|upstream_cx_connect_ms|upstream_rq_per_cx|update_duration)_bucket|envoy_http_downstream_cx_length_ms_bucket"
    action        = "drop"
  }]

  # Pod discovery (host-network pods: their pod IP is the node's zone IP, reached through the leak).
  k8s_sd = {
    api_server    = local.k8s.api_server
    role          = "pod"
    authorization = local.k8s_token_auth
    tls_config    = { ca_file = "${local.k8s_conf}/ca.crt" }
  }
  k8s_sd_relabel = [
    { source_labels = ["__meta_kubernetes_pod_node_name"], target_label = "host" },
    { source_labels = ["__meta_kubernetes_namespace"], target_label = "namespace" },
    { source_labels = ["__meta_kubernetes_pod_name"], target_label = "pod" },
    { target_label = "cluster", replacement = local.k8s.cluster },
  ]

  # [for ... if cond] rather than cond ? [] : [...]: the jobs differ in shape, and a conditional needs one type.
  k8s_scrape_configs = [for job in concat(
    [
      { job_name = "k8s-etcd", static_configs = local.k8s_static.etcd },
      { job_name = "cilium-agent", static_configs = local.k8s_all.cilium_agent },
      { job_name = "cilium-envoy", static_configs = local.k8s_all.cilium_envoy, metric_relabel_configs = local.k8s_envoy_drop },
      { job_name = "hubble", static_configs = local.k8s_all.hubble },
    ],
    [for job in [{
      # Its series carry namespace/pod/node of the objects; honor_labels keeps those over the target's.
      job_name       = "kube-state-metrics"
      honor_labels   = true
      static_configs = [{ targets = [coalesce(local.k8s.kube_state_metrics, "-")], labels = merge(local.k8s_labels, { host = local.k8s.cluster }) }]
    }] : job if local.k8s.kube_state_metrics != null],
    [for job in [
      {
        job_name               = "kube-apiserver"
        scheme                 = "https"
        authorization          = local.k8s_token_auth
        tls_config             = local.k8s_tls_api
        static_configs         = local.k8s_static.apiserver
        metric_relabel_configs = local.k8s_apiserver_drop
      },
      { job_name = "kube-scheduler", scheme = "https", authorization = local.k8s_token_auth, tls_config = local.k8s_tls_insecure, static_configs = local.k8s_static.scheduler, metric_relabel_configs = local.k8s_common_drop },
      { job_name = "kube-controller-manager", scheme = "https", authorization = local.k8s_token_auth, tls_config = local.k8s_tls_insecure, static_configs = local.k8s_static.controller_manager, metric_relabel_configs = local.k8s_common_drop },
      { job_name = "kubelet", scheme = "https", authorization = local.k8s_token_auth, tls_config = local.k8s_tls_insecure, static_configs = local.k8s_all.kubelet, metric_relabel_configs = local.k8s_common_drop },
      {
        job_name               = "cadvisor"
        scheme                 = "https"
        metrics_path           = "/metrics/cadvisor"
        authorization          = local.k8s_token_auth
        tls_config             = local.k8s_tls_insecure
        static_configs         = local.k8s_all.kubelet
        metric_relabel_configs = local.k8s_cadvisor_drop
      },
      {
        # ceph-csi: the liveness-prometheus sidecars (container port "metrics"), node plugins and provisioners.
        job_name              = "ceph-csi"
        kubernetes_sd_configs = [merge(local.k8s_sd, { namespaces = { names = ["ceph-csi-rbd", "ceph-csi-cephfs"] } })]
        relabel_configs = concat([
          { source_labels = ["__meta_kubernetes_pod_container_port_name"], regex = "metrics", action = "keep" },
        ], local.k8s_sd_relabel)
      },
      {
        job_name              = "cilium-operator"
        kubernetes_sd_configs = [merge(local.k8s_sd, { namespaces = { names = ["kube-system"] } })]
        relabel_configs = concat([
          { source_labels = ["__meta_kubernetes_pod_label_io_cilium_app", "__meta_kubernetes_pod_container_port_name"], regex = "operator;prometheus", action = "keep" },
        ], local.k8s_sd_relabel)
      },
    ] : job if local.k8s_token_enabled],
  ) : job if local.k8s_enabled]

  # Token and CA for the Prometheus container (runs as nobody: the token is group-readable for 65534 only).
  k8s_files = [for f in [
    { path = "${local.backend_conf}/prometheus/k8s/token", mode = "0640", owner = "0:65534", content = local.k8s_token_enabled ? var.k8s_metrics.token : "", units = ["prometheus"] },
    { path = "${local.backend_conf}/prometheus/k8s/ca.crt", mode = "0644", owner = "0:0", content = local.k8s_token_enabled ? var.k8s_metrics.ca : "", units = ["prometheus"] },
  ] : f if local.k8s_token_enabled]
}
