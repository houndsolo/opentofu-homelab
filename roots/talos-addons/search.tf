# --- Elasticsearch (ECK) for Forgejo code/issue search and cfgbk -----------------------------------------------
# Operator: chart eck-operator (namespace elastic-system, watches only namespace search). Cluster: local chart
# manifests/search (Elasticsearch lylat-es, 3 nodes, roles, index-template setup Job). Exporter: chart
# prometheus-elasticsearch-exporter (manifests/eck/values-exporter.yaml), scraped by the in-cluster Alloy.
# Made here: the HTTP certificate (own CA, stable; ECK's self-signed CA rotates yearly), the file-realm users'
# passwords and the clients' Secrets (cfgbk/cfgbk-es, forgejo/forgejo-es). In-cluster only: no route, no DNS name.

resource "kubernetes_namespace_v1" "elastic_system" {
  metadata {
    name   = "elastic-system"
    labels = { "pod-security.kubernetes.io/enforce" = "restricted" }
  }
}

resource "kubernetes_namespace_v1" "search" {
  count = local.rbd_enabled ? 1 : 0 # the ES nodes' volumes are ceph-rbd PVCs
  metadata {
    name   = "search"
    labels = { "pod-security.kubernetes.io/enforce" = "restricted" }
  }
}

resource "helm_release" "eck_operator" {
  name       = "elastic-operator"
  namespace  = kubernetes_namespace_v1.elastic_system.metadata[0].name
  repository = "https://helm.elastic.co"
  chart      = "eck-operator"
  version    = var.versions.eck_operator
  values     = [file("${local.manifests}/eck/values-operator.yaml")]
}

# HTTP layer certificate of lylat-es (ECK: spec.http.tls.certificate). CA 10 years, server cert 5 years; tofu plans
# a new server cert 30 days before it expires (ECK reloads it without a restart). The CA's public cert is what the
# clients trust (cfgbk-es, forgejo-es, the exporter).
locals {
  es_service = "lylat-es-es-http" # ECK: <cluster>-es-http
  es_url     = "https://${local.es_service}.search.svc:9200"
  es_users   = toset(["forgejo", "cfgbk", "exporter"])
  es_roles   = { forgejo = "forgejo_indexer", cfgbk = "cfgbk_indexer", exporter = "metrics_reader" } # manifests/search/files/roles.yml
}

resource "tls_private_key" "es_ca" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "es_ca" {
  private_key_pem       = tls_private_key.es_ca.private_key_pem
  is_ca_certificate     = true
  validity_period_hours = 87600
  allowed_uses          = ["cert_signing", "crl_signing"]
  subject {
    common_name  = "lylat-es CA"
    organization = "lylat.space"
  }
}

resource "tls_private_key" "es_http" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "es_http" {
  private_key_pem = tls_private_key.es_http.private_key_pem
  dns_names       = [local.es_service, "${local.es_service}.search", "${local.es_service}.search.svc", "${local.es_service}.search.svc.cluster.local", "localhost"]
  ip_addresses    = ["127.0.0.1"]
  subject {
    common_name = "${local.es_service}.search.svc"
  }
}

resource "tls_locally_signed_cert" "es_http" {
  cert_request_pem      = tls_cert_request.es_http.cert_request_pem
  ca_private_key_pem    = tls_private_key.es_ca.private_key_pem
  ca_cert_pem           = tls_self_signed_cert.es_ca.cert_pem
  validity_period_hours = 43800
  early_renewal_hours   = 720
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]
}

resource "kubernetes_secret_v1" "es_http_tls" {
  count = local.rbd_enabled ? 1 : 0
  metadata {
    name      = "lylat-es-http-tls"
    namespace = kubernetes_namespace_v1.search[0].metadata[0].name
  }
  data = {
    "tls.crt" = tls_locally_signed_cert.es_http.cert_pem
    "tls.key" = tls_private_key.es_http.private_key_pem
    "ca.crt"  = tls_self_signed_cert.es_ca.cert_pem
  }
}

# File-realm users (ECK: spec.auth.fileRealm). Replacing a password: taint/replace the random_password, apply, then
# restart the client (Forgejo's es-proxy reads its header at start; cfgbk-web reads the env at start).
resource "random_password" "es" {
  for_each = local.es_users
  length   = 40
  special  = false # basic auth header / env values: no quoting surprises
}

resource "kubernetes_secret_v1" "es_user" {
  for_each = local.rbd_enabled ? local.es_users : toset([])
  metadata {
    name      = "es-user-${each.key}"
    namespace = kubernetes_namespace_v1.search[0].metadata[0].name
  }
  type = "kubernetes.io/basic-auth"
  data = {
    username = each.key
    password = random_password.es[each.key].result
    roles    = local.es_roles[each.key]
  }
}

locals {
  search_chart_sha256 = sha256(join("", [for f in sort(fileset("${local.manifests}/search", "**")) : filesha256("${local.manifests}/search/${f}")]))
}

resource "helm_release" "search" {
  count     = local.rbd_enabled ? 1 : 0
  name      = "search"
  namespace = kubernetes_namespace_v1.search[0].metadata[0].name
  chart     = "${local.manifests}/search"
  # chartFiles: see helm_release.edge (local charts only upgrade on a version change otherwise).
  values = [yamlencode({ chartFiles = local.search_chart_sha256, userSecrets = [for u in sort(local.es_users) : "es-user-${u}"] })]

  depends_on = [helm_release.eck_operator, helm_release.ceph_csi_rbd, kubernetes_secret_v1.es_http_tls, kubernetes_secret_v1.es_user]
}

resource "helm_release" "es_exporter" {
  count      = local.rbd_enabled ? 1 : 0
  name       = "es-exporter"
  namespace  = kubernetes_namespace_v1.search[0].metadata[0].name
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-elasticsearch-exporter"
  version    = var.versions.es_exporter
  values     = [file("${local.manifests}/eck/values-exporter.yaml")]

  depends_on = [kubernetes_secret_v1.es_http_tls, kubernetes_secret_v1.es_user]
}

# For cfgbk-web (CONTRACT.md "Search (Elasticsearch)"): CFGBK_ES_URL / _USER / _PASSWORD from these keys, ca.crt
# mounted as the file CFGBK_ES_CA points at. The parent wires it into manifests/cfgbk.
resource "kubernetes_secret_v1" "cfgbk_es" {
  count = local.rbd_enabled ? 1 : 0
  metadata {
    name      = "cfgbk-es"
    namespace = "cfgbk"
  }
  data = {
    url      = local.es_url
    user     = "cfgbk"
    password = random_password.es["cfgbk"].result
    "ca.crt" = tls_self_signed_cert.es_ca.cert_pem
  }

  depends_on = [kubernetes_manifest.namespace]
}

# For Forgejo's es-proxy sidecar (manifests/forgejo): Forgejo's ES client logs every request URL at info level,
# user:password included, so Forgejo gets NO credentials: it talks plain HTTP to 127.0.0.1:9200 in its own pod,
# and the sidecar adds the Authorization header and does TLS (verifying our CA) to the cluster.
resource "kubernetes_secret_v1" "forgejo_es" {
  count = local.rbd_enabled ? 1 : 0
  metadata {
    name      = "forgejo-es"
    namespace = "forgejo"
  }
  data = {
    "auth.conf" = "proxy_set_header Authorization \"Basic ${base64encode("forgejo:${random_password.es["forgejo"].result}")}\";\n"
    "ca.crt"    = tls_self_signed_cert.es_ca.cert_pem
  }

  depends_on = [kubernetes_manifest.namespace]
}

output "es_ca_cert" {
  description = "CA of lylat-es's HTTPS (public): tofu -chdir=roots/talos-addons output -raw es_ca_cert > es-ca.crt"
  value       = tls_self_signed_cert.es_ca.cert_pem
}
