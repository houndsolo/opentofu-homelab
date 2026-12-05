# roots/talos-addons with mocked providers: the manifests parse into the objects it applies, their lab values
# match talos.auto.tfvars, and the optional parts follow their secrets. Run: tofu -chdir=roots/talos-addons test
mock_provider "kubernetes" {}
mock_provider "helm" {}

variables {
  state_passphrase = "mock-passphrase-for-tests-only-0123456789"
  k8s_ceph_key     = "mock"
  k8s_s3           = { access_key = "mock", secret_key = "mock" }
  cloudflare       = { "lylat.space" = { account_id = "mock", api_token = "mock" } }
  # CNPG + the apps moved off the VMs (2026-11-29)
  app_db_passwords     = { forgejo = "mock", grafana = "mock", netbox = "mock", nextcloud = "mock", triage = "mock", triage_grafana = "mock", radius = "mock" }
  cnpg_s3              = { access_key = "mock", secret_key = "mock" }
  k8s_cephfs_key       = null
  netbox_cephfs_key    = "mock"
  forgejo_cephfs_key   = null
  nextcloud_cephfs_key = null
  k8s_app_secrets      = { netbox_secret_key = "mock", netbox_token_pepper = "mock", forgejo_secret_key = "mock", forgejo_internal_token = "mock", forgejo_lfs_jwt_secret = "mock", forgejo_oauth2_jwt_secret = "mock" }
  apps_live            = []
}

run "objects" {
  command = plan
  assert {
    condition = (
      contains(keys(local.objects), "CiliumLoadBalancerIPPool/_/default") &&
      contains(keys(local.objects), "CiliumBGPClusterConfig/_/lylat-leaves") &&
      contains(keys(local.objects), "Service/hello/hello") &&
      contains(keys(local.objects), "EndpointSlice/s3-example/rgw-1") &&
      contains(keys(local.objects), "PersistentVolumeClaim/storage-example/data") &&
      contains(keys(local.objects), "Service/hello/whoami-local") &&
      !contains(keys(local.objects), "Service/kube-system/hubble-ui-lb") &&
      keys(local.namespaces) == ["Namespace/_/cfgbk", "Namespace/_/dark-triage", "Namespace/_/drawio", "Namespace/_/forgejo", "Namespace/_/hello", "Namespace/_/homepage", "Namespace/_/matrix", "Namespace/_/n8n", "Namespace/_/netbox", "Namespace/_/nextcloud", "Namespace/_/s3-example", "Namespace/_/searxng", "Namespace/_/storage-example", "Namespace/_/valkey"]
    )
    error_message = "Every manifest file becomes kind/namespace/name objects; namespaces are applied first."
  }
  assert {
    condition     = local.objects["Service/hello/hello"].metadata.annotations["lbipam.cilium.io/ips"] == "10.101.0.10"
    error_message = "The sample app pins 10.101.0.10 from the LB pool."
  }
  assert {
    condition = (
      local.objects["Service/hello/whoami-local"].metadata.annotations["lbipam.cilium.io/ips"] == "10.101.0.12" &&
      local.objects["Service/hello/whoami-local"].spec.externalTrafficPolicy == "Local"
    )
    error_message = "whoami-local pins 10.101.0.12 with externalTrafficPolicy Local."
  }
  assert {
    condition = (
      try(local.objects["Service/homepage/homepage"].spec.type, "ClusterIP") == "ClusterIP" &&
      local.namespaces["Namespace/_/homepage"].metadata.labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      strcontains(kubernetes_config_map_v1.homepage_site.data["index.html"], "<title>") &&
      length(kubernetes_config_map_v1.homepage_site.binary_data["atkinson-hyperlegible-mono.woff2"]) > 0 &&
      local.objects["Deployment/homepage/homepage"].spec.template.metadata.annotations["lylat.space/site-sha256"] == sha256("${file("../talos/manifests/homepage/site/index.html")}${filebase64("../talos/manifests/homepage/site/atkinson-hyperlegible-mono.woff2")}") &&
      local.objects["Deployment/homepage/homepage"].spec.template.metadata.labels.app == "homepage"
    )
    error_message = "homepage: ClusterIP behind the Gateway, restricted namespace, site ConfigMap = site/index.html, pods stamped with its sha256."
  }
  assert {
    condition     = local.objects["PersistentVolumeClaim/storage-example/data"].spec.resources.requests.storage == "2Gi"
    error_message = "The example PVC was grown to 2Gi (expansion test); it can never shrink back."
  }
  assert {
    condition     = length(helm_release.ceph_csi_rbd) == 1 && length(kubernetes_secret_v1.s3_credentials) == 1 && length(helm_release.snapshot_controller) == 1
    error_message = "RBD and the S3 example follow their secrets."
  }
  assert {
    condition = (
      length(helm_release.ceph_csi_cephfs) == 1 && local.cephfs_static == toset(["netbox"]) &&
      yamldecode(helm_release.ceph_csi_cephfs[0].values[1]).storageClass.create == false &&
      length(helm_release.ceph_csi_cephfs[0].set_sensitive) == 0
    )
    error_message = "One app CephFS key installs ceph-csi-cephfs for static volumes only: no StorageClass, no client.k8s-cephfs."
  }
  assert {
    condition = (
      length(helm_release.cnpg) == 1 && length(helm_release.barman_cloud) == 1 && length(helm_release.db) == 1 &&
      length(kubernetes_secret_v1.pg_role) == 7 && alltrue([for r in ["forgejo", "grafana", "n8n", "netbox", "nextcloud", "triage", "triage_grafana"] : contains(keys(kubernetes_secret_v1.pg_role), r)]) &&
      kubernetes_secret_v1.pg_role["grafana"].metadata[0].name == "pg-role-grafana" &&
      kubernetes_secret_v1.pg_role["triage_grafana"].metadata[0].name == "pg-role-triage-grafana" &&
      kubernetes_namespace_v1.db[0].metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted"
    )
    error_message = "With app passwords + the S3 user: CNPG operator, Barman plugin, the db chart, one role Secret per role (grafana too: Grafana on the VMs uses CNPG), restricted namespace."
  }
  assert {
    condition = (
      local.namespaces["Namespace/_/n8n"].metadata.labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      local.objects["Deployment/n8n/n8n"].spec.replicas == 1 &&
      local.objects["Deployment/n8n/n8n"].spec.strategy.type == "Recreate" &&
      local.objects["Deployment/n8n/n8n"].spec.template.spec.enableServiceLinks == false &&
      local.objects["Deployment/n8n/n8n"].spec.template.spec.containers[0].image == replace(local.objects["Deployment/n8n/n8n"].spec.template.spec.containers[1].image, "runners", "n8n") &&
      try(local.objects["Service/n8n/n8n"].spec.type, "ClusterIP") == "ClusterIP" &&
      length(kubernetes_secret_v1.n8n) == 1 && kubernetes_secret_v1.n8n[0].metadata[0].name == "n8n-secrets"
    )
    error_message = "n8n: one main (Recreate), no Service links (N8N_PORT), n8n and runners on the same tag, behind the Gateway, its Secret with the DB cluster."
  }
  assert {
    condition = (
      local.namespaces["Namespace/_/searxng"].metadata.labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      local.objects["Deployment/searxng/searxng"].spec.replicas == 2 &&
      try(local.objects["Service/searxng/searxng"].spec.type, "ClusterIP") == "ClusterIP" &&
      strcontains(kubernetes_config_map_v1.searxng.data["settings.yml"], "formats: [html, json]") &&
      strcontains(kubernetes_config_map_v1.searxng.data["settings.yml"], "limiter: false") &&
      local.objects["Deployment/searxng/searxng"].spec.template.metadata.annotations["lylat.space/config-sha256"] == sha256(join("", [file("../talos/manifests/searxng/files/limiter.toml"), file("../talos/manifests/searxng/files/settings.yml")])) &&
      kubernetes_secret_v1.searxng.metadata[0].name == "searxng-secrets"
    )
    error_message = "searxng: 2 replicas behind the Gateway, restricted namespace, JSON on and limiter off, config ConfigMap from files/ with its sha256 on the pods, its Secret."
  }
  assert {
    condition = (
      local.namespaces["Namespace/_/cfgbk"].metadata.labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      local.objects["Deployment/cfgbk/cfgbk-web"].spec.replicas == 2 &&
      local.objects["Deployment/cfgbk/cfgbk-web"].spec.template.spec.containers[0].securityContext.readOnlyRootFilesystem &&
      local.objects["Deployment/cfgbk/cfgbk-web"].spec.template.spec.containers[0].readinessProbe.httpGet.path == "/healthz" &&
      contains([for e in local.objects["Deployment/cfgbk/cfgbk-web"].spec.template.spec.containers[0].env : e.value if e.name == "CFGBK_REPO_URL"], "https://git.lylat.space/houndsolo/lylat-configs.git") &&
      try(local.objects["Service/cfgbk/cfgbk-web"].spec.type, "ClusterIP") == "ClusterIP"
    )
    error_message = "cfgbk: 2 read-only-root replicas behind the Gateway, restricted namespace, /healthz probes, syncing the public data repo."
  }
  assert {
    condition = (
      local.objects["ClusterRoleBinding/_/hermes-mcp-view"].roleRef.name == "view" &&
      kubernetes_secret_v1.hermes_mcp_token.type == "kubernetes.io/service-account-token" &&
      alltrue([for r in local.objects["ClusterRole/_/hermes-mcp-cluster-read"].rules : r.verbs == ["get", "list", "watch"] && !contains(r.resources, "secrets")])
    )
    error_message = "hermes-mcp: view + a read-only cluster role (get/list/watch, never secrets) for the Hermes kubernetes MCP."
  }
  assert {
    condition = (
      helm_release.eck_operator.namespace == "elastic-system" && length(helm_release.search) == 1 && length(helm_release.es_exporter) == 1 &&
      kubernetes_namespace_v1.search[0].metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      kubernetes_namespace_v1.elastic_system.metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted" &&
      join(",", sort(keys(kubernetes_secret_v1.es_user))) == "cfgbk,exporter,forgejo" &&
      kubernetes_secret_v1.es_user["forgejo"].type == "kubernetes.io/basic-auth" &&
      kubernetes_secret_v1.cfgbk_es[0].metadata[0].namespace == "cfgbk" && nonsensitive(kubernetes_secret_v1.cfgbk_es[0].data["url"]) == "https://lylat-es-es-http.search.svc:9200" &&
      kubernetes_secret_v1.forgejo_es[0].metadata[0].namespace == "forgejo" &&
      join(",", yamldecode(helm_release.search[0].values[0]).userSecrets) == "es-user-cfgbk,es-user-exporter,es-user-forgejo"
    )
    error_message = "search: ECK operator (elastic-system) + the lylat-es chart + exporter in restricted namespaces, one basic-auth user Secret per client, cfgbk-es and forgejo-es client Secrets."
  }
  assert {
    condition = (
      local.objects["Deployment/forgejo/forgejo"].spec.template.spec.initContainers[1].name == "es-proxy" &&
      local.objects["Deployment/forgejo/forgejo"].spec.template.spec.initContainers[1].restartPolicy == "Always" &&
      contains(keys(kubernetes_config_map_v1.app), "forgejo/forgejo-es-proxy") &&
      strcontains(kubernetes_config_map_v1.app["forgejo/forgejo-config"].data["app.ini"], "REPO_INDEXER_CONN_STR   = http://127.0.0.1:9200") &&
      !strcontains(kubernetes_config_map_v1.app["forgejo/forgejo-config"].data["app.ini"], "@")
    )
    error_message = "Forgejo searches through its es-proxy sidecar (native sidecar, loopback, no credentials in app.ini)."
  }
  assert {
    condition = (
      length(helm_release.cert_manager) == 1 && length(kubernetes_secret_v1.cloudflare) == 1 && length(helm_release.edge) == 1 &&
      var.acme_issuer == "letsencrypt" && helm_release.edge[0].namespace == "gateway"
    )
    error_message = "With the Cloudflare token: cert-manager, its token secret and the edge chart (production issuer)."
  }
}

run "no_secrets_no_storage" {
  command = plan
  variables {
    k8s_ceph_key      = null
    k8s_s3            = null
    storage_example   = false
    cloudflare        = null
    app_db_passwords  = null
    cnpg_s3           = null
    netbox_cephfs_key = null
  }
  assert {
    condition     = length(helm_release.search) == 0 && length(kubernetes_secret_v1.es_user) == 0 && length(helm_release.ceph_csi_rbd) == 0 && length(helm_release.snapshot_controller) == 0 && length(helm_release.edge) == 0 && length(helm_release.cert_manager) == 0 && !contains(keys(local.objects), "EndpointSlice/s3-example/rgw-1")
    error_message = "Without the Ceph key and S3 user, ceph-csi, snapshots and the S3 example are skipped."
  }
  assert {
    condition     = length(helm_release.ceph_csi_cephfs) == 0 && length(helm_release.cnpg) == 0 && length(helm_release.db) == 0 && length(kubernetes_secret_v1.pg_role) == 0 && length(kubernetes_secret_v1.n8n) == 0
    error_message = "Without the CephFS keys and the DB secrets, ceph-csi-cephfs and CNPG are skipped."
  }
}

run "pool_mismatch_is_caught" {
  command = plan
  variables {
    talos = {
      cluster_name       = "lylat-k8s"
      talos_version      = "v1.14.7"
      config_contract    = "v1.14"
      kubernetes_version = "v1.37.1"
      extensions         = ["siderolabs/qemu-guest-agent"]
      endpoint_vip       = "10.20.100.10"
      node_subnet        = "10.100.0.0/16"
      nameservers        = ["10.8.53.53"]
      time_servers       = ["10.20.10.255"]
      cilium = {
        version  = "1.20.5"
        lb_pools = { default = "10.104.0.0/16" }
        bgp      = { local_asn = 65057, peer_asn = 65000, peer_address = "10.100.0.1" }
      }
    }
  }
  expect_failures = [check.manifests_match_inventory]
}

run "apps_off_until_cutover" {
  command = plan
  assert {
    condition = (
      local.objects["Deployment/dark-triage/dark-triage"].spec.replicas == 0 &&
      local.objects["StatefulSet/netbox/netbox"].spec.replicas == 0 &&
      local.objects["Deployment/forgejo/forgejo"].spec.replicas == 0 &&
      local.objects["StatefulSet/matrix/continuwuity"].spec.replicas == 0 &&
      local.objects["Deployment/nextcloud/nextcloud"].spec.replicas == 0 &&
      local.objects["CronJob/nextcloud/nextcloud-cron"].spec.suspend == true &&
      length(kubernetes_secret_v1.app) == 5 && length(kubernetes_config_map_v1.app) == 8 &&
      contains(keys(kubernetes_secret_v1.valkey_auth), "nextcloud")
    )
    error_message = "With apps_live empty every moved app is at replicas 0 (cron suspended); its Secrets and ConfigMaps exist."
  }
}

run "app_goes_live" {
  command = plan
  variables {
    apps_live = ["nextcloud", "dark-triage"]
  }
  assert {
    condition = (
      local.objects["Deployment/dark-triage/dark-triage"].spec.replicas == 2 &&
      local.objects["Deployment/nextcloud/nextcloud"].spec.replicas == 2 &&
      local.objects["CronJob/nextcloud/nextcloud-cron"].spec.suspend == false &&
      local.objects["StatefulSet/netbox/netbox"].spec.replicas == 0 &&
      local.objects["Deployment/nextcloud/nextcloud"].spec.template.metadata.annotations["lylat.space/config-sha256"] == local.app_files_sha256["nextcloud"]
    )
    error_message = "A live app gets its manifest's replicas (and its cron back); the others stay at 0."
  }
}
