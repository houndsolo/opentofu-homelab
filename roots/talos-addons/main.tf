# Add-ons on the running Talos cluster (roots/talos builds it): Cilium LB-IPAM pool + BGP peering, ceph-csi (RBD;
# CephFS optional), an RGW/S3 example, a sample LoadBalancer app, metrics-server.
#
# A separate root on purpose: the helm/kubernetes providers need a reachable API server at plan time
# (kubernetes_manifest reads the OpenAPI schema and the CRDs), which doesn't exist until roots/talos has been
# applied. In one root the first plan can't work, and a later cluster replacement would plan against a provider
# configured from values that are unknown (README.md#why-two-roots).
#
# The manifests are plain YAML under roots/talos/manifests (kubeconform/kustomize-checkable); the checks below
# keep their lab values (pool, ASNs) in step with talos.auto.tfvars.
provider "kubernetes" {
  config_path = pathexpand(var.kubeconfig_path)
}

provider "helm" {
  kubernetes = {
    config_path = pathexpand(var.kubeconfig_path)
  }
}

locals {
  manifests = "${path.module}/../talos/manifests"

  # Whether each optional part is on. Only whether a secret is set, never its value, so not sensitive.
  rbd_enabled    = nonsensitive(var.k8s_ceph_key != null)
  cephfs_enabled = nonsensitive(var.k8s_cephfs_key != null) # dynamic RWX volumes (StorageClass cephfs)
  # Static volumes: existing CephFS paths of the apps moved off the VMs, each with the app's own Ceph client.
  cephfs_static = nonsensitive(toset([for app, key in { netbox = var.netbox_cephfs_key, forgejo = var.forgejo_cephfs_key, nextcloud = var.nextcloud_cephfs_key } : app if key != null]))
  cephfs_csi    = local.cephfs_enabled || length(local.cephfs_static) > 0
  db_enabled    = nonsensitive(var.app_db_passwords != null && var.cnpg_s3 != null) # CNPG cluster pg (manifests/db)
  s3_enabled    = nonsensitive(var.k8s_s3 != null)
  edge_enabled  = nonsensitive(var.cloudflare != null) # cert-manager + Gateway (HTTPS) need the DNS-01 token

  # Multi-document YAML file -> { "<kind>/<namespace>/<name>" = object }.
  docs = {
    for f in compact([
      "cilium/lb-ipam.yaml",
      "cilium/bgp.yaml",
      "hello/hello.yaml",
      "hello/whoami-local.yaml",
      "homepage/homepage.yaml",
      "drawio/drawio.yaml",
      "valkey/valkey.yaml",
      "dark-triage/dark-triage.yaml",
      "netbox/netbox.yaml",
      "forgejo/forgejo.yaml",
      "matrix/matrix.yaml",
      "nextcloud/nextcloud.yaml",
      "n8n/n8n.yaml",
      "searxng/searxng.yaml",
      "cfgbk/cfgbk.yaml",
      "hermes-mcp/rbac.yaml",
      var.storage_example ? "ceph-csi/example-pvc.yaml" : "",
      local.s3_enabled ? "rgw-example/rgw-example.yaml" : "",
      ]) : f => {
      for doc in [for d in split("\n---\n", file("${local.manifests}/${f}")) : yamldecode(d) if can(yamldecode(d).kind)] :
      "${doc.kind}/${try(doc.metadata.namespace, "_")}/${doc.metadata.name}" => doc
    }
  }
  namespaces  = merge([for f, docs in local.docs : { for k, d in docs : k => d if d.kind == "Namespace" }]...)
  objects_raw = merge([for f, docs in local.docs : { for k, d in docs : k => d if d.kind != "Namespace" }]...)

  # homepage: the page's hash on the pod template, so a changed site/index.html rolls the pods (the ConfigMap
  # alone would only reach the pods' mount after the kubelet's sync delay, and nothing would show in the plan).
  homepage_html = file("${local.manifests}/homepage/site/index.html")
  # The page's self-hosted font (binary, so binary_data in the ConfigMap; its hash rolls the pods too).
  homepage_font = filebase64("${local.manifests}/homepage/site/atkinson-hyperlegible-mono.woff2")
  # merge() rather than a for-expression with a conditional: a conditional forces every manifest to one common
  # type and breaks kubernetes_manifest ("Failed to transform Object element").
  homepage_deploy = local.objects_raw["Deployment/homepage/homepage"]
  # searxng: same idea for its settings (files/settings.yml + limiter.toml).
  searxng_files  = { for f in ["settings.yml", "limiter.toml"] : f => file("${local.manifests}/searxng/files/${f}") }
  searxng_deploy = local.objects_raw["Deployment/searxng/searxng"]
  objects = merge(local.objects_raw, local.app_overrides, {
    "Deployment/searxng/searxng" = merge(local.searxng_deploy, {
      spec = merge(local.searxng_deploy.spec, {
        template = merge(local.searxng_deploy.spec.template, {
          metadata = merge(local.searxng_deploy.spec.template.metadata, { annotations = { "lylat.space/config-sha256" = sha256(join("", values(local.searxng_files))) } })
        })
      })
    })
    "Deployment/homepage/homepage" = merge(local.homepage_deploy, {
      spec = merge(local.homepage_deploy.spec, {
        template = merge(local.homepage_deploy.spec.template, {
          metadata = merge(local.homepage_deploy.spec.template.metadata, { annotations = { "lylat.space/site-sha256" = sha256("${local.homepage_html}${local.homepage_font}") } })
        })
      })
    })
  })


  lb_pool = local.docs["cilium/lb-ipam.yaml"]["CiliumLoadBalancerIPPool/_/default"]
  bgp     = local.docs["cilium/bgp.yaml"]["CiliumBGPClusterConfig/_/lylat-leaves"].spec.bgpInstances[0]
}

check "manifests_match_inventory" {
  assert {
    condition = (
      sort([for b in local.lb_pool.spec.blocks : b.cidr]) == sort(values(var.talos.cilium.lb_pools)) &&
      local.bgp.localASN == var.talos.cilium.bgp.local_asn &&
      local.bgp.peers[0].peerASN == var.talos.cilium.bgp.peer_asn &&
      local.bgp.peers[0].peerAddress == var.talos.cilium.bgp.peer_address
    )
    error_message = "manifests/cilium/lb-ipam.yaml or bgp.yaml disagree with talos.cilium in talos.auto.tfvars (pool CIDRs, localASN, peerASN, peerAddress)."
  }
}

# Namespaces first (their own resources, so objects can depend on them).
resource "kubernetes_manifest" "namespace" {
  for_each = local.namespaces
  manifest = each.value
}

resource "kubernetes_manifest" "object" {
  for_each = local.objects
  manifest = each.value

  depends_on = [kubernetes_manifest.namespace, helm_release.ceph_csi_rbd, helm_release.ceph_csi_cephfs, kubernetes_secret_v1.s3_credentials, kubernetes_config_map_v1.homepage_site, kubernetes_secret_v1.valkey_auth, kubernetes_secret_v1.app, kubernetes_secret_v1.cephfs_static, kubernetes_config_map_v1.app, kubernetes_secret_v1.n8n, kubernetes_config_map_v1.searxng, kubernetes_secret_v1.searxng, kubernetes_secret_v1.forgejo_es, kubernetes_secret_v1.cfgbk_es]
}

# --- homepage ------------------------------------------------------------------------------------------------
# The site itself (manifests/homepage mounts it read-only). A ConfigMap built here rather than YAML, so the HTML
# stays a plain file you can diff and open in a browser.
resource "kubernetes_config_map_v1" "homepage_site" {
  metadata {
    name      = "homepage-site"
    namespace = "homepage"
  }
  data = {
    "index.html" = local.homepage_html
  }
  binary_data = {
    "atkinson-hyperlegible-mono.woff2" = local.homepage_font
  }

  depends_on = [kubernetes_manifest.namespace]
}

# --- ceph-csi (external Ceph) -------------------------------------------------------------------------------
# Pod Security: Talos enforces "baseline" by default; the node plugins are privileged (they map RBD devices).
resource "kubernetes_namespace_v1" "ceph_csi" {
  for_each = toset(concat(local.rbd_enabled ? ["ceph-csi-rbd"] : [], local.cephfs_csi ? ["ceph-csi-cephfs"] : []))
  metadata {
    name = each.key
    labels = {
      "pod-security.kubernetes.io/enforce" = "privileged"
    }
  }
}

resource "helm_release" "ceph_csi_rbd" {
  count      = local.rbd_enabled ? 1 : 0
  name       = "ceph-csi-rbd"
  namespace  = kubernetes_namespace_v1.ceph_csi["ceph-csi-rbd"].metadata[0].name
  repository = "https://ceph.github.io/csi-charts"
  chart      = "ceph-csi-rbd"
  version    = var.versions.ceph_csi
  values     = [file("${local.manifests}/ceph-csi/values-rbd.yaml")]
  set_sensitive = [{
    name  = "secret.userKey"
    value = var.k8s_ceph_key
  }]

  depends_on = [helm_release.snapshot_controller] # its CRDs must exist for values-rbd.yaml's VolumeSnapshotClass
}

resource "helm_release" "ceph_csi_cephfs" {
  count      = local.cephfs_csi ? 1 : 0
  name       = "ceph-csi-cephfs"
  namespace  = kubernetes_namespace_v1.ceph_csi["ceph-csi-cephfs"].metadata[0].name
  repository = "https://ceph.github.io/csi-charts"
  chart      = "ceph-csi-cephfs"
  version    = var.versions.ceph_csi
  # Without client.k8s-cephfs only the static volumes work: no StorageClass and no provisioner secret then.
  values = [file("${local.manifests}/ceph-csi/values-cephfs.yaml"), yamlencode({
    storageClass = { create = local.cephfs_enabled }
    secret       = { create = local.cephfs_enabled }
  })]
  set_sensitive = local.cephfs_enabled ? [{
    name  = "secret.userKey"
    value = var.k8s_cephfs_key
  }] : []
}

# --- Volume snapshots ------------------------------------------------------------------------------------------
# snapshot-controller + the snapshot.storage.k8s.io CRDs; installed BEFORE ceph-csi-rbd, whose release creates the
# ceph-rbd-snapclass VolumeSnapshotClass. Both are helm objects, so nothing needs the CRDs at plan time.
# Test: roots/talos-addons/smoke/batch1.sh snapshot.
resource "helm_release" "snapshot_controller" {
  count      = local.rbd_enabled ? 1 : 0
  name       = "snapshot-controller"
  namespace  = "kube-system"
  repository = "https://piraeus.io/helm-charts/"
  chart      = "snapshot-controller"
  version    = var.versions.snapshot_controller
  values     = [file("${local.manifests}/snapshot-controller/values.yaml")]
}

# --- RGW / S3 example -----------------------------------------------------------------------------------------
resource "kubernetes_secret_v1" "s3_credentials" {
  count = local.s3_enabled ? 1 : 0
  metadata {
    name      = "s3-credentials"
    namespace = "s3-example"
  }
  data = {
    AWS_ACCESS_KEY_ID     = var.k8s_s3.access_key
    AWS_SECRET_ACCESS_KEY = var.k8s_s3.secret_key
  }

  depends_on = [kubernetes_manifest.namespace]
}

# --- HTTPS for the sites: cert-manager + the Cilium Gateway (manifests/edge) -----------------------------------
resource "helm_release" "cert_manager" {
  count            = local.edge_enabled ? 1 : 0
  name             = "cert-manager"
  namespace        = "cert-manager"
  create_namespace = true
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = var.versions.cert_manager
  values           = [file("${local.manifests}/cert-manager/values.yaml")]
}

# The Cloudflare API token roots/certs uses (Zone:DNS:Edit on lylat.space), for the DNS-01 challenges.
resource "kubernetes_secret_v1" "cloudflare" {
  count = local.edge_enabled ? 1 : 0
  metadata {
    name      = "cloudflare-api-token"
    namespace = "cert-manager"
  }
  data = {
    api-token = var.cloudflare["lylat.space"].api_token
  }

  depends_on = [helm_release.cert_manager]
}

locals {
  edge_chart_sha256 = sha256(join("", [for f in sort(fileset("${local.manifests}/edge", "**")) : filesha256("${local.manifests}/edge/${f}")]))
}

# Issuers, wildcard certificate, Gateway (10.101.0.20) and one HTTPRoute per site. A local chart: its objects
# are cert-manager / Gateway API CRDs, which kubernetes_manifest would need at plan time.
resource "helm_release" "edge" {
  count            = local.edge_enabled ? 1 : 0
  name             = "edge"
  namespace        = "gateway"
  create_namespace = true
  chart            = "${local.manifests}/edge"
  # chartFiles: a hash of every file in the local chart. The helm provider only notices a local chart change when
  # its version changes, so an edit to edge/values.yaml (a new site in routes) or a template would plan nothing.
  # The chart ignores this value; changing it makes the release upgrade.
  values = [yamlencode({ issuer = var.acme_issuer, chartFiles = local.edge_chart_sha256 })]

  depends_on = [helm_release.cert_manager, kubernetes_secret_v1.cloudflare, kubernetes_manifest.object]
}

# --- metrics-server -------------------------------------------------------------------------------------------
resource "helm_release" "metrics_server" {
  name       = "metrics-server"
  namespace  = "kube-system"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = var.versions.metrics_server
  values     = [file("${local.manifests}/metrics-server/values.yaml")]
}

# --- Valkey (manifests/valkey) ---------------------------------------------------------------------------------------
# A NEW password (the VMs' one dies with valkey01-03). One Secret per namespace that talks to Valkey.
resource "random_password" "valkey" {
  length  = 40
  special = false # used in a redis:// URL by some clients
}

resource "kubernetes_secret_v1" "valkey_auth" {
  for_each = toset(["valkey", "netbox", "forgejo", "nextcloud"])
  metadata {
    name      = "valkey-auth"
    namespace = each.key
  }
  data = {
    password = random_password.valkey.result
  }

  depends_on = [kubernetes_manifest.namespace]
}

# --- CloudNativePG: operator, Barman Cloud plugin, cluster pg (manifests/db) ---------------------------------------
resource "helm_release" "cnpg" {
  count            = local.db_enabled ? 1 : 0
  name             = "cnpg"
  namespace        = "cnpg-system"
  create_namespace = true
  repository       = "https://cloudnative-pg.github.io/charts"
  chart            = "cloudnative-pg"
  version          = var.versions.cnpg
}

# Backups through the CNPG-I plugin (the in-tree barmanObjectStore is deprecated since 1.26, removed in 1.32). Its
# webhook/TLS uses cert-manager.
resource "helm_release" "barman_cloud" {
  count      = local.db_enabled ? 1 : 0
  name       = "barman-cloud"
  namespace  = "cnpg-system"
  repository = "https://cloudnative-pg.github.io/charts"
  chart      = "plugin-barman-cloud"
  version    = var.versions.barman_cloud

  depends_on = [helm_release.cnpg, helm_release.cert_manager]
}

resource "kubernetes_namespace_v1" "db" {
  count = local.db_enabled ? 1 : 0
  metadata {
    name = "db"
    labels = {
      "pod-security.kubernetes.io/enforce" = "restricted"
    }
  }
}

locals {
  db_values = yamldecode(file("${local.manifests}/db/values.yaml"))
  # Roles whose password CNPG manages from a Secret (all but grafana, see manifests/db/values.yaml).
  pg_secret_roles = [for r in local.db_values.roles : r.name if try(r.managed, true)]
  # Role passwords: app_db_passwords (shared with services-config / monitoring-config) plus the ones generated here
  # for apps that never lived on a VM (n8n).
  pg_passwords    = local.db_enabled ? merge(var.app_db_passwords, { n8n = random_password.n8n["db"].result }) : {}
  db_chart_sha256 = sha256(join("", [for f in sort(fileset("${local.manifests}/db", "**")) : filesha256("${local.manifests}/db/${f}")]))
}

check "pg_roles_have_passwords" {
  assert {
    condition     = !local.db_enabled || alltrue([for r in local.pg_secret_roles : contains(keys(nonsensitive(local.pg_passwords)), r)])
    error_message = "Every role in manifests/db/values.yaml (managed) needs a password in app_db_passwords (or local.pg_passwords)."
  }
}

resource "kubernetes_secret_v1" "pg_role" {
  for_each = local.db_enabled ? toset(local.pg_secret_roles) : toset([])
  metadata {
    name      = "pg-role-${replace(each.key, "_", "-")}"
    namespace = kubernetes_namespace_v1.db[0].metadata[0].name
    labels = {
      "cnpg.io/reload" = "true" # CNPG re-applies the password when the Secret changes
    }
  }
  type = "kubernetes.io/basic-auth"
  data = {
    username = each.key
    password = local.pg_passwords[each.key]
  }
}

resource "kubernetes_secret_v1" "cnpg_s3" {
  count = local.db_enabled ? 1 : 0
  metadata {
    name      = "cnpg-s3"
    namespace = kubernetes_namespace_v1.db[0].metadata[0].name
  }
  data = {
    ACCESS_KEY_ID     = var.cnpg_s3.access_key
    ACCESS_SECRET_KEY = var.cnpg_s3.secret_key
  }
}

resource "helm_release" "db" {
  count     = local.db_enabled ? 1 : 0
  name      = "db"
  namespace = kubernetes_namespace_v1.db[0].metadata[0].name
  chart     = "${local.manifests}/db"
  # chartFiles: see helm_release.edge (local charts only upgrade on a version change otherwise).
  values = [yamlencode({ chartFiles = local.db_chart_sha256 })]

  depends_on = [helm_release.barman_cloud, kubernetes_secret_v1.pg_role, kubernetes_secret_v1.cnpg_s3]
}

# --- Apps moved off the VMs (2026-11-29): dark-triage, netbox, forgejo, matrix, nextcloud ---------------------------
locals {
  apps_moved = ["dark-triage", "netbox", "forgejo", "matrix", "nextcloud"]
  # A hash of each app's config files, stamped on its pod templates: a changed file rolls the pods (ConfigMap mounts
  # would otherwise only change at the next restart, and nothing would show in the plan).
  app_files_sha256 = { for a in local.apps_moved : a => sha256(join("", [for f in sort(fileset("${local.manifests}/${a}", "files/**")) : filesha256("${local.manifests}/${a}/${f}")])) }
  # Not live (var.apps_live): replicas 0 and CronJobs suspended. A braces for-expression builds an object, so each
  # manifest keeps its own type (a conditional between o and merge(o, ...) would force one type; see homepage above).
  app_overrides = merge(
    { for k, o in local.objects_raw : k => merge(o, { spec = merge(o.spec, {
      replicas = contains(var.apps_live, o.metadata.namespace) ? o.spec.replicas : 0
      template = merge(o.spec.template, { metadata = merge(o.spec.template.metadata, {
        annotations = merge(try(o.spec.template.metadata.annotations, {}), { "lylat.space/config-sha256" = local.app_files_sha256[o.metadata.namespace] })
      }) })
    }) }) if contains(["Deployment", "StatefulSet"], o.kind) && contains(local.apps_moved, try(o.metadata.namespace, "")) },
    { for k, o in local.objects_raw : k => merge(o, { spec = merge(o.spec, {
      suspend = !contains(var.apps_live, o.metadata.namespace)
    }) }) if o.kind == "CronJob" && contains(local.apps_moved, try(o.metadata.namespace, "")) },
  )

  app_secrets_enabled = local.db_enabled && nonsensitive(var.k8s_app_secrets != null)
  # namespace/name => data. Names and keys are what the manifests reference (secretKeyRef).
  app_secret_names = local.app_secrets_enabled ? toset(["dark-triage/dark-triage-db", "netbox/netbox-secrets", "forgejo/forgejo-db", "forgejo/forgejo-secrets", "nextcloud/nextcloud-db"]) : toset([])
  app_secret_data = local.app_secrets_enabled ? {
    "dark-triage/dark-triage-db" = { password = var.app_db_passwords["triage"] }
    "netbox/netbox-secrets" = {
      db-password        = var.app_db_passwords["netbox"]
      secret-key         = var.k8s_app_secrets["netbox_secret_key"]
      api-token-pepper-1 = var.k8s_app_secrets["netbox_token_pepper"]
    }
    "forgejo/forgejo-db" = { password = var.app_db_passwords["forgejo"] }
    "forgejo/forgejo-secrets" = {
      secret-key        = var.k8s_app_secrets["forgejo_secret_key"]
      internal-token    = var.k8s_app_secrets["forgejo_internal_token"]
      lfs-jwt-secret    = var.k8s_app_secrets["forgejo_lfs_jwt_secret"]
      oauth2-jwt-secret = var.k8s_app_secrets["forgejo_oauth2_jwt_secret"]
    }
    "nextcloud/nextcloud-db" = { password = var.app_db_passwords["nextcloud"] }
  } : {}

  cephfs_static_keys = { netbox = var.netbox_cephfs_key, forgejo = var.forgejo_cephfs_key, nextcloud = var.nextcloud_cephfs_key }

  # namespace/name => { key = file under manifests/ }
  app_config_maps = {
    "forgejo/forgejo-config"     = { "app.ini" = "forgejo/files/app.ini" }
    "forgejo/forgejo-es-proxy"   = { "nginx.conf" = "forgejo/files/es-proxy.conf" }
    "matrix/continuwuity-config" = { "continuwuity.toml" = "matrix/files/continuwuity.toml" }
    "matrix/ntfy-config"         = { "server.yml" = "matrix/files/ntfy-server.yml" }
    "nextcloud/nextcloud-config" = { "lylat.config.php" = "nextcloud/files/lylat.config.php" }
    "nextcloud/nextcloud-php"    = { "php.ini" = "nextcloud/files/php.ini", "fpm.conf" = "nextcloud/files/fpm.conf" }
    "nextcloud/nextcloud-nginx"  = { "nginx.conf" = "nextcloud/files/nginx.conf" }
    "nextcloud/nextcloud-hooks"  = { "upgrade.sh" = "nextcloud/files/upgrade.sh" }
  }
}

resource "kubernetes_secret_v1" "app" {
  for_each = local.app_secret_names
  metadata {
    namespace = split("/", each.key)[0]
    name      = split("/", each.key)[1]
  }
  data = local.app_secret_data[each.key]

  depends_on = [kubernetes_manifest.namespace]
}

# The apps' own Ceph clients for their static CephFS volumes (PV nodeStageSecretRef <app>-cephfs-key).
resource "kubernetes_secret_v1" "cephfs_static" {
  for_each = local.cephfs_static
  metadata {
    namespace = each.key
    name      = "${each.key}-cephfs-key"
  }
  data = {
    userID  = each.key # client.<app>
    userKey = local.cephfs_static_keys[each.key]
  }

  depends_on = [kubernetes_manifest.namespace]
}

resource "kubernetes_config_map_v1" "app" {
  for_each = local.app_config_maps
  metadata {
    namespace = split("/", each.key)[0]
    name      = split("/", each.key)[1]
  }
  data = { for k, f in each.value : k => file("${local.manifests}/${f}") }

  depends_on = [kubernetes_manifest.namespace]
}

# --- n8n (manifests/n8n): a new app, so its secrets are generated here (nothing to carry over from a VM) -------------
# encryption-key encrypts every credential stored in n8n: replacing it makes them unreadable. Keep a copy in Bao.
# owner = the env-managed owner account (N8N_INSTANCE_OWNER_*): the pod gets only the bcrypt hash.
resource "random_password" "n8n" {
  for_each = toset(["db", "encryption-key", "runners-auth-token", "owner"])
  length   = 40
  special  = false # env values and connection settings: no quoting surprises
}

resource "kubernetes_secret_v1" "n8n" {
  count = local.db_enabled ? 1 : 0 # n8n needs the CNPG cluster (its role and database)
  metadata {
    name      = "n8n-secrets"
    namespace = "n8n"
  }
  data = {
    db-password         = random_password.n8n["db"].result
    encryption-key      = random_password.n8n["encryption-key"].result
    runners-auth-token  = random_password.n8n["runners-auth-token"].result
    owner-password-hash = random_password.n8n["owner"].bcrypt_hash
  }

  depends_on = [kubernetes_manifest.namespace]
}

output "n8n_owner_password" {
  description = "Login of https://n8n.lylat.space (houndsolo@lylat.space): tofu -chdir=roots/talos-addons output -raw n8n_owner_password"
  value       = random_password.n8n["owner"].result
  sensitive   = true
}

# --- searxng (manifests/searxng): settings from the repo, secret_key generated here ---------------------------------
resource "kubernetes_config_map_v1" "searxng" {
  metadata {
    name      = "searxng-config"
    namespace = "searxng"
  }
  data = local.searxng_files

  depends_on = [kubernetes_manifest.namespace]
}

# server.secret_key: signs image-proxy URLs and preference cookies; both replicas need the same one. Replacing it
# only resets users' saved preferences.
resource "random_password" "searxng" {
  length  = 40
  special = false
}

resource "kubernetes_secret_v1" "searxng" {
  metadata {
    name      = "searxng-secrets"
    namespace = "searxng"
  }
  data = {
    secret-key = random_password.searxng.result
  }

  depends_on = [kubernetes_manifest.namespace]
}

# --- hermes-mcp (manifests/hermes-mcp): the ServiceAccount's long-lived token -------------------------------------
# Its own resource, after the ServiceAccount: created in the same apply as the SA (kubernetes_manifest has no order
# inside one for_each), the token controller deleted it as belonging to no ServiceAccount.
resource "kubernetes_secret_v1" "hermes_mcp_token" {
  metadata {
    name        = "hermes-mcp-token"
    namespace   = "kube-system"
    annotations = { "kubernetes.io/service-account.name" = "hermes-mcp" }
  }
  type                           = "kubernetes.io/service-account-token"
  wait_for_service_account_token = true

  depends_on = [kubernetes_manifest.object]
}
